import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pagos_recurrentes_mobile/core/network/api_client.dart';
import 'package:pagos_recurrentes_mobile/core/storage/local_app_database.dart';
import 'package:pagos_recurrentes_mobile/features/payments/data/payments_api.dart';
import 'package:pagos_recurrentes_mobile/features/sync/data/sync_api.dart';
import 'package:pagos_recurrentes_mobile/shared/widgets/sync_conflict_dialog.dart';

void main() {
  test(
    'exchanges changes and preserves unselected conflicts across restarts and errors',
    () async {
      SharedPreferences.setMockInitialValues({});
      final database = LocalAppDatabase(userId: 'owner');
      final payments = PaymentsApi.local(database);
      final original = await database.exportSyncSnapshot();
      final rows = original.payments;
      final first = rows.first['id'] as String;
      final second = rows[1]['id'] as String;
      const base = '2026-01-01T12:00:00.000Z';
      const web = '2026-01-02T12:00:00.000Z';
      final server = [
        for (final row in rows) {...row, 'last_modified_at': base},
      ];
      var call = 0;
      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        userId: 'owner',
        httpClient: MockClient((request) async {
          expect(request.url.path, '/sync/exchange');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final sent = body['payments'] as List;
          final conflicts = <Map<String, String>>[];
          call++;
          if (call == 2) {
            expect(sent, hasLength(2));
            expect(sent.first['base_modified_at'], base);
            expect(body['services'], isEmpty);
            for (final row in server.take(3)) {
              row['notes'] = 'web';
              row['last_modified_at'] = web;
            }
            for (final id in [first, second]) {
              conflicts.add({'entity_type': 'payment', 'server_id': id});
            }
          } else if (call == 3) {
            return http.Response(
              '{"detail":"Sin conexión"}',
              503,
              headers: {'Content-Type': 'application/json; charset=utf-8'},
            );
          } else if (call == 4) {
            expect(sent.single['id'], first);
            expect(sent.single['choice'], 'local');
            expect(sent.single['base_modified_at'], web);
            server.first = Map<String, Object?>.from(sent.single);
            server[2]['notes'] = 'later change';
          } else if (call == 5) {
            expect(sent.single['id'], second);
            expect(sent.single['choice'], 'remote');
          } else if (call == 6) {
            expect(sent, isEmpty);
          }
          return http.Response(
            jsonEncode({
              'service_id_map': {
                for (final item in body['services']) item['id']: item['id'],
              },
              'payment_id_map': {
                for (final item in sent) item['id']: item['id'],
              },
              'conflicts': conflicts,
              'services': [
                for (final item in original.services)
                  {...item, 'last_modified_at': base},
              ],
              'payments': server,
            }),
            200,
          );
        }),
      );
      SyncApi api() => SyncApi(apiClient: client, localDatabase: database);
      expect(await api().synchronize('owner'), isEmpty);
      for (final id in [first, second]) {
        await payments.cancel(id, reason: 'phone');
      }
      final pending = await api().synchronize('owner');
      expect(pending, hasLength(2));
      expect((await database.getPayment(first)).notes, 'phone');
      final third = rows[2]['id'] as String;
      expect((await database.getPayment(third)).notes, 'web');
      await expectLater(
        api().synchronize('owner'),
        throwsA(isA<ApiException>()),
      );
      expect(await api().pendingConflicts('owner'), hasLength(2));
      final left = await api().synchronize(
        'owner',
        choices: {pending.first: SyncChoice.local},
      );
      expect(left.single.key, 'payment:$second');
      expect((await database.getPayment(second)).notes, 'phone');
      expect((await database.getPayment(third)).notes, 'web');
      expect(
        await api().synchronize(
          'owner',
          choices: {left.single: SyncChoice.remote},
        ),
        isEmpty,
      );
      expect((await database.getPayment(first)).notes, 'phone');
      expect((await database.getPayment(second)).notes, 'web');
      expect(await api().synchronize('owner'), isEmpty);
      expect((await database.getPayment(third)).notes, 'later change');
      await expectLater(
        api().synchronize('other'),
        throwsA(isA<ApiException>()),
      );
      expect(call, 6);
    },
  );

  testWidgets(
    'conflict choices start empty, support all, clear and a single row',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(365, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const row = {
        'object_name': 'Casa',
        'service_name': 'Luz',
        'status': 'active',
        'last_modified_at': '2026-01-01T12:15:00',
      };
      final conflicts = [
        for (final id in ['1', '2'])
          SyncConflict(
            key: 'service:$id',
            local: row,
            remote: {...row, 'notes': 'Cambio $id'},
          ),
      ];
      SyncChoices? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<SyncChoices>(
                  context: context,
                  builder: (_) => SyncConflictDialog(conflicts: conflicts),
                );
              },
              child: const Text('Abrir'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      final submit = find.widgetWithText(FilledButton, 'Resolver conflictos');
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      expect(find.text('2026-01-01 12:15'), findsWidgets);
      for (final label in ['Celular', 'Web']) {
        await tester.tap(find.widgetWithText(OutlinedButton, label));
        await tester.pumpAndSettle();
        expect(find.text('2 de 2 seleccionados'), findsOneWidget);
      }
      await tester.tap(find.text('Limpiar'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.tap(find.text('Web').at(1));
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(result, {conflicts.first: SyncChoice.remote});
    },
  );
}
