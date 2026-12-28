import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';
import '../../core/storage/local_json_cache.dart';
import '../app_preferences.dart';
import '../platform/app_platform.dart';

class AuthProfile {
  const AuthProfile({
    required this.id,
    required this.email,
    required this.name,
    required this.isPremium,
    required this.plan,
    this.premiumSource,
    this.currentPeriodEnd,
  });

  final String id;
  final String email;
  final String name;
  final bool isPremium;
  final String plan;
  final String? premiumSource;
  final DateTime? currentPeriodEnd;

  factory AuthProfile.fromJson(Map<String, dynamic> json) {
    final periodEnd = json['current_period_end'] as String?;
    return AuthProfile(
      id: json['id'].toString(),
      email: json['email'].toString(),
      name: json['name'].toString(),
      isPremium: json['is_premium'] == true,
      plan: json['plan'].toString(),
      premiumSource: json['premium_source'] as String?,
      currentPeriodEnd: periodEnd == null ? null : DateTime.parse(periodEnd),
    );
  }
}

class AuthSessionController extends ChangeNotifier {
  AuthSessionController._();

  static final instance = AuthSessionController._();

  StreamSubscription<AuthState>? _authSubscription;
  GoTrueClient? _auth;
  late http.Client _httpClient;
  AuthProfile? _profile;
  bool _initialized = false;
  bool _loadingProfile = false;
  String? _profileError;
  String? _sessionUser;
  String? _sessionToken;
  int _generation = 0;

  String? get userId => isSignedIn ? _auth!.currentUser?.id : null;

  bool get isConfigured => _auth != null || AppConfig.supabaseAuthEnabled;
  bool get initialized => _initialized;
  bool get loadingProfile => _loadingProfile;
  String? get profileError => _profileError;
  AuthProfile? get profile => _profile;

  bool get isSignedIn {
    if (!isConfigured || !_initialized) return false;
    return _auth!.currentSession != null;
  }

  String? get accessToken {
    if (!isConfigured || !_initialized) return null;
    return _auth!.currentSession?.accessToken;
  }

  String? get userEmail {
    if (!isConfigured || !_initialized) return null;
    return _auth!.currentUser?.email;
  }

  Future<void> initialize({GoTrueClient? auth, http.Client? httpClient}) async {
    if (_initialized) return;
    if (auth == null) {
      if (!isConfigured) return;
      await Supabase.initialize(
        url: AppConfig.normalizedSupabaseUrl,
        publishableKey: AppConfig.normalizedSupabaseAnonKey,
      );
    }
    _auth = auth ?? Supabase.instance.client.auth;
    _httpClient = httpClient ?? http.Client();
    _initialized = true;
    _sessionUser = userId;
    _sessionToken = accessToken;
    _authSubscription = _auth!.onAuthStateChange.listen(
      (_) => _sessionChanged(),
      onError: (Object error) {
        if (_profile == null && isSignedIn) {
          _profileError = formatAuthError(error);
          notifyListeners();
        }
      },
    );
    if (isAndroidApp && isSignedIn && AppPreferences.instance.hasLocalUser) {
      await _linkAndroidAccount();
    }
    notifyListeners();
  }

  void _sessionChanged() {
    final changedUser = _sessionUser != userId;
    final changedToken = _sessionToken != accessToken;
    if (!changedUser && !changedToken) return;
    _sessionUser = userId;
    _sessionToken = accessToken;
    _generation++;
    _loadingProfile = false;
    if (changedUser) _profile = null;
    _profileError = null;
    notifyListeners();
  }

  Future<void> sendOtp(String email, {bool existingOnly = false}) async {
    _requireConfigured();
    await _auth!
        .signInWithOtp(
          email: email.trim().toLowerCase(),
          shouldCreateUser: !existingOnly,
        )
        .timeout(const Duration(seconds: 20));
  }

  Future<void> verifyOtp(String email, String token) async {
    _requireConfigured();
    final result = await _auth!.verifyOTP(
      type: OtpType.email,
      email: email.trim().toLowerCase(),
      token: token.trim(),
    );
    if (result.session == null ||
        result.user?.email?.toLowerCase() != email.trim().toLowerCase()) {
      await signOut();
      throw Exception('No se pudo validar el correo registrado.');
    }
    _sessionChanged();
    if (isAndroidApp) {
      await _linkAndroidAccount();
      if (!isSignedIn) {
        throw Exception('El código no corresponde a la cuenta vinculada.');
      }
    }
  }

  Future<void> _linkAndroidAccount() async {
    final prefs = AppPreferences.instance;
    if (prefs.linkedUserId != null && prefs.linkedUserId != userId) {
      await signOut();
      return;
    }
    if (userId != null && userEmail != null) {
      await prefs.linkVerifiedAccount(userId!, userEmail!);
    }
  }

  Future<void> signOut() async {
    try {
      if (isConfigured && _initialized) {
        await _auth!.signOut().timeout(const Duration(seconds: 12));
      }
    } catch (_) {
      // Supabase removes the device session before revoking it remotely.
      if (isSignedIn) rethrow;
    } finally {
      _sessionChanged();
      await LocalJsonCache.instance.clear();
    }
  }

  Future<void> deleteAccount() async {
    final token = accessToken;
    if (token == null) throw Exception('Inicia sesión para borrar tu cuenta.');
    final response = await _httpClient
        .delete(
          Uri.parse('${AppConfig.apiBaseUrl}/auth/me'),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 25));
    if (response.statusCode != 204) {
      final body = jsonDecode(response.body);
      throw Exception(body['detail'] ?? 'No se pudo borrar el usuario.');
    }
    await signOut();
  }

  Future<void> loadProfile({bool force = false}) async {
    if (!isSignedIn) return;
    if (_profile != null && !force) return;
    if (_loadingProfile) return;

    final token = accessToken;
    if (token == null || token.isEmpty) {
      _profileError = 'La sesión expiró. Vuelve a iniciar sesión.';
      notifyListeners();
      return;
    }
    final generation = _generation;

    _loadingProfile = true;
    _profileError = null;
    notifyListeners();

    try {
      final response = await _httpClient
          .get(
            Uri.parse('${AppConfig.apiBaseUrl}/auth/me'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 15));
      if (generation != _generation) return;
      final body = response.body.isEmpty ? null : jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = body is Map<String, dynamic> ? body['detail'] : null;
        throw Exception(
          detail?.toString() ?? 'No se pudo verificar el acceso.',
        );
      }
      final profile = AuthProfile.fromJson(body as Map<String, dynamic>);
      if (profile.id != userId) {
        throw Exception('La sesión cambió. Vuelve a iniciar sesión.');
      }
      _profile = profile;
    } catch (error) {
      if (generation == _generation) {
        _profileError =
            error is TimeoutException || error is http.ClientException
            ? 'No se pudo conectar para validar el plan. Revisa tu conexión e intenta de nuevo.'
            : formatAuthError(error);
      }
    } finally {
      if (generation == _generation) {
        _loadingProfile = false;
        notifyListeners();
      }
    }
  }

  Future<void> disposeController() async {
    await _authSubscription?.cancel();
    if (_initialized) _httpClient.close();
    _initialized = false;
    _auth = null;
    _sessionChanged();
  }

  void _requireConfigured() {
    if (!isConfigured || !_initialized) {
      throw StateError('Supabase Auth no esta configurado.');
    }
  }
}

String formatAuthError(Object error) {
  final message = error.toString();
  if (message.contains('Error sending magic link email')) {
    return 'Supabase no pudo enviar el correo OTP. Revisa la plantilla "Magic link or OTP" y la configuracion SMTP/correo del proyecto.';
  }
  if (message.contains('not a valid link-local address') ||
      message.contains('%20')) {
    return 'La URL de Supabase parece tener espacios o caracteres invalidos. Reconstruye la app con SUPABASE_URL sin espacios.';
  }
  if (message.contains('Email rate limit exceeded') ||
      message.contains('over_email_send_rate_limit')) {
    return 'Supabase limito el envio de correos. Espera un minuto e intenta de nuevo.';
  }
  return message
      .replaceFirst('AuthRetryableFetchException(message: ', '')
      .replaceFirst('AuthApiException(message: ', '')
      .replaceFirst('Exception: ', '');
}
