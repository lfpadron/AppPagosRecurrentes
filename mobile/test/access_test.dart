import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:pagos_recurrentes_mobile/core/network/api_client.dart';
import 'package:pagos_recurrentes_mobile/core/storage/local_app_database.dart';
import 'package:pagos_recurrentes_mobile/features/calendar/data/calendar_api.dart';
import 'package:pagos_recurrentes_mobile/features/payments/data/payments_api.dart';
import 'package:pagos_recurrentes_mobile/features/reports/data/reports_api.dart';
import 'package:pagos_recurrentes_mobile/features/services/data/services_api.dart';
import 'package:pagos_recurrentes_mobile/features/settings/presentation/settings_page.dart';
import 'package:pagos_recurrentes_mobile/features/sync/data/sync_api.dart';
import 'package:pagos_recurrentes_mobile/shared/dependencies.dart';
import 'package:pagos_recurrentes_mobile/shared/app_access_gate.dart';
import 'package:pagos_recurrentes_mobile/shared/app_preferences.dart';
import 'package:pagos_recurrentes_mobile/shared/auth/auth_session_controller.dart';
import 'package:pagos_recurrentes_mobile/shared/widgets/delete_account_button.dart';

const email = 'owner@example.test';
const profile = {
  'id': 'owner',
  'email': email,
  'name': 'Owner',
  'is_premium': true,
  'plan': 'premium',
};

void main() {
  final session = AuthSessionController.instance;
  final prefs = AppPreferences.instance;
  late GoTrueClient auth;
  late Future<http.Response> Function(http.Request request) backend;
  late List<http.Request> requests;

  Future<void> setup() async {
    SharedPreferences.setMockInitialValues({});
    await prefs.load();
    requests = [];
    backend = (request) async => http.Response(jsonEncode(profile), 200);
    auth = GoTrueClient(
      url: 'https://test.invalid',
      autoRefreshToken: false,
      flowType: AuthFlowType.implicit,
      httpClient: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/verify') {
          final data = jsonDecode(request.body);
          if (data['token'] != '123456') {
            return http.Response('{"message":"Código inválido"}', 400);
          }
          return http.Response(
            jsonEncode({
              'access_token': 'example-${requests.length}',
              'token_type': 'bearer',
              'user': {
                'id': 'owner',
                'email': email,
                'aud': 'authenticated',
                'created_at': '2026-01-01',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    await session.initialize(
      auth: auth,
      httpClient: MockClient((req) => backend(req)),
    );
    addTearDown(() async {
      await session.disposeController();
      auth.dispose();
    });
  }

  testWidgets(
    'web finishes premium validation after a token change and ignores the stale request',
    (tester) async {
      await setup();
      await session.verifyOtp(email, '123456');
      final first = Completer<http.Response>();
      var calls = 0;
      backend = (request) async {
        calls++;
        if (calls == 1) return first.future;
        return http.Response(jsonEncode(profile), 200);
      };
      await tester.pumpWidget(
        const MaterialApp(home: RemotePremiumGate(child: Text('Dentro'))),
      );
      await tester.pump();
      expect(find.text('Revisando plan Premium...'), findsOneWidget);
      await session.verifyOtp(email, '123456');
      await tester.pumpAndSettle();
      expect(find.text('Dentro'), findsOneWidget);
      first.complete(http.Response('{"detail":"Caducó"}', 401));
      await tester.pumpAndSettle();
      expect(session.profileError, isNull);
      expect(calls, 2);
      await session.signOut();
      await tester.pumpAndSettle();
      expect(find.text('Validar acceso'), findsOneWidget);
    },
  );

  testWidgets('web timeout offers retry without reloading the page', (
    tester,
  ) async {
    await setup();
    await session.verifyOtp(email, '123456');
    backend = (_) => Completer<http.Response>().future;
    await tester.pumpWidget(
      const MaterialApp(home: RemotePremiumGate(child: Text('Dentro'))),
    );
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    backend = (_) async => http.Response(jsonEncode(profile), 200);
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('Dentro'), findsOneWidget);
  });

  testWidgets(
    'Android recovery requires a valid code for the linked email and replaces the PIN',
    (tester) async {
      await setup();
      await prefs.setLocalUser(name: 'Usuario', email: email);
      await prefs.linkVerifiedAccount('owner', email);
      await prefs.setPin('0000');
      await prefs.load();
      await tester.pumpWidget(
        const MaterialApp(home: AppAccessGate(child: Text('Dentro'))),
      );
      await tester.tap(find.text('Olvidé mi PIN o contraseña'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      expect(tester.widget<TextField>(fields.first).readOnly, isTrue);
      await tester.tap(find.text('Enviar código'));
      await tester.pumpAndSettle();
      final data = jsonDecode(requests.single.body);
      expect(data['email'], email);
      expect(data['create_user'], false);
      await tester.enterText(fields.at(1), '999999');
      await tester.enterText(fields.last, '2345');
      await tester.ensureVisible(find.text('Restablecer PIN'));
      await tester.tap(find.text('Restablecer PIN'));
      await tester.pumpAndSettle();
      expect(prefs.requiresPinUnlock, isTrue);
      await tester.enterText(fields.at(1), '123456');
      await tester.ensureVisible(find.text('Restablecer PIN'));
      await tester.tap(find.text('Restablecer PIN'));
      await tester.pumpAndSettle();
      expect(find.text('Dentro'), findsOneWidget);
      expect(prefs.verifyPin('0000'), isFalse);
      expect(prefs.verifyPin('2345'), isTrue);
      await prefs.closeSession();
      await session.signOut();
      await tester.pumpAndSettle();
      expect(find.text('Sesión cerrada'), findsOneWidget);
      expect(find.text('Dentro'), findsNothing);
      expect(prefs.requiresPinUnlock, isTrue);
      expect(session.isSignedIn, isFalse);
      await tester.enterText(fields.last, '123456');
      await tester.tap(find.text('Validar acceso'));
      await tester.pumpAndSettle();
      expect(find.text('Dentro'), findsOneWidget);
    },
  );

  testWidgets(
    'delete needs consent, preserves data on error, clears only app keys on success',
    (tester) async {
      await setup();
      await prefs.setLocalUser(name: 'Usuario', email: email);
      await prefs.setPin('0000');
      await session.verifyOtp(email, '123456');
      final saved = await SharedPreferences.getInstance();
      await saved.setString('local_app_database:payments', '[]');
      await saved.setString('app_pagos_cache:payments', '[]');
      await saved.setString('other', 'keep');
      var calls = 0;
      backend = (request) async {
        expect(request.method, 'DELETE');
        expect(request.url.path, '/auth/me');
        expect(request.headers['Authorization'], startsWith('Bearer '));
        return ++calls == 1
            ? http.Response('{"detail":"Reintentar"}', 503)
            : http.Response('', 204);
      };
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: DeleteAccountButton())),
      );
      await tester.tap(find.text('Borrar usuario'));
      await tester.pumpAndSettle();
      final ok = find.widgetWithText(FilledButton, 'Ok');
      expect(tester.widget<FilledButton>(ok).onPressed, isNull);
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(ok);
      await tester.pumpAndSettle();
      expect(find.text('Reintentar'), findsOneWidget);
      expect(prefs.hasPin, isTrue);
      expect(session.isSignedIn, isTrue);
      await tester.tap(ok);
      await tester.pumpAndSettle();
      expect(session.isSignedIn, isFalse);
      expect(prefs.hasLocalUser, isFalse);
      expect(prefs.hasPin, isFalse);
      expect(saved.getKeys(), {'other'});
    },
  );

  testWidgets(
    'Android settings exchange, resolve, report errors and sign out',
    (tester) async {
      await setup();
      await prefs.setLocalUser(name: 'Local', email: email);
      await session.verifyOtp(email, '123456');
      await tester.binding.setSurfaceSize(const Size(720, 1840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = LocalAppDatabase(userId: 'owner');
      final original = await db.exportSyncSnapshot();
      final row = original.services.single;
      var calls = 0;
      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        userId: 'owner',
        httpClient: MockClient((request) async {
          calls++;
          expect(request.url.path, '/sync/exchange');
          if (calls == 3) {
            return http.Response('{"detail":"Plan Premium requerido"}', 403);
          }
          if (calls == 2) {
            final data = jsonDecode(request.body);
            expect(data['services'].single['choice'], 'remote');
            expect(data['payments'], isEmpty);
          }
          return http.Response(
            jsonEncode({
              'service_id_map': {row['id']: row['id']},
              'payment_id_map': {},
              'conflicts': [
                if (calls == 1)
                  {'entity_type': 'service', 'server_id': row['id']},
              ],
              'services': [
                {
                  ...row,
                  'notes': 'Desde web',
                  'last_modified_at': '2026-12-15T00:00:00Z',
                },
              ],
              'payments': original.payments,
            }),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        DependenciesScope(
          dependencies: AppDependencies(
            servicesApi: ServicesApi.local(db),
            paymentsApi: PaymentsApi.local(db),
            calendarApi: CalendarApi.local(db),
            reportsApi: ReportsApi.local(db),
            syncApi: SyncApi(apiClient: client, localDatabase: db),
          ),
          child: const MaterialApp(home: AppAccessGate(child: SettingsPage())),
        ),
      );
      await tester.pumpAndSettle();
      final sync = find.text('Sincronizar cambios');
      final resolve = find.widgetWithText(
        OutlinedButton,
        'Resolver conflictos manualmente',
      );
      expect(tester.widget<OutlinedButton>(resolve).onPressed, isNull);
      await tester.tap(sync);
      await tester.pumpAndSettle();
      expect(find.text('Se detectaron conflictos'), findsOneWidget);
      await tester.tap(resolve);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Web'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Resolver conflictos'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cambios sincronizados correctamente'), findsOneWidget);
      expect((await db.listServices()).single.notes, 'Desde web');
      expect(tester.widget<OutlinedButton>(resolve).onPressed, isNull);
      await tester.tap(sync);
      await tester.pumpAndSettle();
      expect(find.textContaining('Plan Premium requerido'), findsOneWidget);
      await tester.tap(find.text('Cerrar sesión'));
      await tester.pumpAndSettle();
      expect(find.text('Sesión cerrada'), findsOneWidget);
      expect(find.text('Enviar código'), findsOneWidget);
      expect(session.isSignedIn, isFalse);
      expect(prefs.sessionClosed, isTrue);
    },
  );
}
