import '../../../core/network/api_client.dart';
import '../../../core/storage/local_app_database.dart';
import '../../payments/data/payment_instance.dart';
import '../../services/data/service_account.dart';

enum SyncChoice { local, remote }

class SyncConflict {
  const SyncConflict({
    required this.key,
    required this.local,
    required this.remote,
  });

  final String key;
  final Map<String, Object?> local;
  final Map<String, Object?> remote;
  bool get isPayment => key.startsWith('payment:');
}

typedef SyncChoices = Map<SyncConflict, SyncChoice>;

class SyncApi {
  const SyncApi({
    required ApiClient apiClient,
    required LocalAppDatabase localDatabase,
  }) : _apiClient = apiClient,
       _localDatabase = localDatabase;

  final ApiClient _apiClient;
  final LocalAppDatabase _localDatabase;

  Future<SyncStatus> status() async {
    final data =
        await _apiClient.getJson('/sync/status') as Map<String, dynamic>;
    return SyncStatus.fromJson(data);
  }

  Future<List<SyncConflict>> pendingConflicts(String userId) async {
    final state = await _localDatabase.exchangeState();
    if (state['owner'] != userId) return [];
    final pending = Map<String, dynamic>.from(state['pending'] as Map);
    if (pending.isEmpty) return [];
    final snapshot = await _localDatabase.exportSyncSnapshot();
    return _conflicts(snapshot.services, snapshot.payments, pending);
  }

  Future<List<SyncConflict>> synchronize(
    String userId, {
    SyncChoices? choices,
  }) async {
    final state = await _localDatabase.exchangeState();
    if (state['owner'] != null && state['owner'] != userId) {
      throw ApiException(
        'Inicia sesión con la cuenta vinculada a este celular.',
      );
    }
    final versions = Map<String, dynamic>.from(state['versions'] as Map? ?? {});
    final pending = Map<String, dynamic>.from(state['pending'] as Map? ?? {});
    final snapshot = await _localDatabase.exportSyncSnapshot();
    final selected = {
      for (final item in choices?.keys ?? <SyncConflict>[]) item.key: item,
    };

    List<Map<String, Object?>> changes(
      String type,
      List<Map<String, Object?>> rows,
    ) {
      final result = <Map<String, Object?>>[];
      for (final row in rows) {
        final key = '$type:${row['id']}';
        final choice = selected[key];
        if (choices != null && choice == null) continue;
        if (choice != null) {
          if (row['last_modified_at'] != choice.local['last_modified_at'] ||
              !pending.containsKey(key)) {
            throw ApiException(
              'El registro cambió en el celular. Vuelve a sincronizar.',
            );
          }
          result.add({
            ...row,
            'choice': choices![choice]!.name,
            'base_modified_at': choice.remote['last_modified_at'],
          });
        } else if (pending.containsKey(key)) {
          result.add({...row, 'base_modified_at': null});
        } else if (!versions.containsKey(key) ||
            versions[key] != row['last_modified_at']) {
          result.add({
            ...row,
            if (versions.containsKey(key)) 'base_modified_at': versions[key],
          });
        }
      }
      return result;
    }

    final services = changes('service', snapshot.services);
    final payments = changes('payment', snapshot.payments);
    if (choices != null &&
        (choices.isEmpty ||
            services.length + payments.length != choices.length)) {
      throw ApiException(
        'Revisa los registros seleccionados y vuelve a sincronizar.',
      );
    }
    final data =
        await _apiClient
                .postJson('/sync/exchange', {
                  'device_id': snapshot.deviceId,
                  'platform': 'android',
                  'app_schema_version': snapshot.schemaVersion,
                  'last_sync_at': (await _localDatabase.storedLastSyncAt())
                      ?.toUtc()
                      .toIso8601String(),
                  'services': services,
                  'payments': payments,
                })
                .timeout(const Duration(seconds: 60))
            as Map<String, dynamic>;
    final serviceIds = _stringMap(data['service_id_map']);
    final paymentIds = _stringMap(data['payment_id_map']);
    final conflicts = {
      for (final item in data['conflicts'] as List)
        "${item['entity_type']}:${item['server_id']}",
    };
    List<Map<String, Object?>> merge(
      String type,
      List<Map<String, Object?>> rows,
      Map<String, String> ids,
    ) {
      final merged = <String, Map<String, Object?>>{};
      for (final row in rows) {
        final id = ids[row['id']] ?? row['id'] as String;
        merged[id] = {
          ...row,
          'id': id,
          if (type == 'payment')
            'service_account_id':
                serviceIds[row['service_account_id']] ??
                row['service_account_id'],
        };
      }
      final received = <String>{};
      for (final item in data['${type}s'] as List) {
        final id = item['id'] as String;
        final key = '$type:$id';
        if (choices != null && !selected.containsKey(key)) continue;
        if (item['user_id'] != userId) {
          throw ApiException('La sesión cambió. Inicia sesión de nuevo.');
        }
        received.add(id);
        final remote = type == 'payment'
            ? PaymentInstance.fromJson(item).toJson()
            : ServiceAccount.fromJson(item).toJson();
        if (conflicts.contains(key)) {
          pending[key] = remote;
        } else {
          pending.remove(key);
          versions[key] = remote['last_modified_at'];
          merged[id] = remote;
        }
      }
      if (!received.containsAll(ids.values) ||
          (choices == null && !received.containsAll(merged.keys))) {
        throw ApiException(
          'El servidor devolvió datos incompletos. Vuelve a sincronizar.',
        );
      }
      return merged.values.toList();
    }

    final nextServices = merge('service', snapshot.services, serviceIds);
    final nextPayments = merge('payment', snapshot.payments, paymentIds);
    await _localDatabase.saveExchange(
      sent: snapshot,
      services: nextServices.map(ServiceAccount.fromJson).toList(),
      payments: nextPayments.map(PaymentInstance.fromJson).toList(),
      state: {'owner': userId, 'versions': versions, 'pending': pending},
    );
    return _conflicts(nextServices, nextPayments, pending);
  }
}

List<SyncConflict> _conflicts(
  List<Map<String, Object?>> services,
  List<Map<String, Object?>> payments,
  Map<String, dynamic> pending,
) {
  final records = {
    for (final row in services) "service:${row['id']}": row,
    for (final row in payments) "payment:${row['id']}": row,
  };
  return [
    for (final entry in pending.entries)
      SyncConflict(
        key: entry.key,
        local: records[entry.key]!,
        remote: entry.value,
      ),
  ];
}

class SyncStatus {
  const SyncStatus({
    required this.userId,
    required this.isPremium,
    required this.serverTime,
    required this.serviceCount,
    required this.paymentCount,
    required this.deviceCount,
    required this.devices,
  });

  final String userId;
  final bool isPremium;
  final DateTime serverTime;
  final int serviceCount;
  final int paymentCount;
  final int deviceCount;
  final List<SyncDeviceStatus> devices;

  factory SyncStatus.fromJson(Map<String, dynamic> json) {
    return SyncStatus(
      userId: json['user_id'].toString(),
      isPremium: json['is_premium'] == true,
      serverTime: DateTime.parse(json['server_time'] as String),
      serviceCount: json['service_count'] as int,
      paymentCount: json['payment_count'] as int,
      deviceCount: json['device_count'] as int,
      devices: _jsonMapList(
        json['devices'],
      ).map(SyncDeviceStatus.fromJson).toList(),
    );
  }
}

class SyncDeviceStatus {
  const SyncDeviceStatus({
    required this.deviceId,
    required this.platform,
    required this.appSchemaVersion,
    required this.lastSeenAt,
    required this.lastBootstrapAt,
    required this.updatedAt,
  });

  final String deviceId;
  final String platform;
  final int? appSchemaVersion;
  final DateTime lastSeenAt;
  final DateTime? lastBootstrapAt;
  final DateTime updatedAt;

  factory SyncDeviceStatus.fromJson(Map<String, dynamic> json) {
    return SyncDeviceStatus(
      deviceId: json['device_id'].toString(),
      platform: json['platform'].toString(),
      appSchemaVersion: json['app_schema_version'] as int?,
      lastSeenAt: DateTime.parse(json['last_seen_at'] as String),
      lastBootstrapAt: _dateTimeOrNull(json['last_bootstrap_at']),
      updatedAt: DateTime.parse(json['updated_at'] as String),
    );
  }
}

Map<String, String> _stringMap(Object? value) {
  if (value is! Map<String, dynamic>) return const {};
  return value.map((key, item) => MapEntry(key, item.toString()));
}

List<Map<String, dynamic>> _jsonMapList(Object? value) {
  if (value is! List<dynamic>) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();
}

DateTime? _dateTimeOrNull(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString());
}
