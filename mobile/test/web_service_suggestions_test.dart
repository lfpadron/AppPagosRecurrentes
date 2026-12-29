import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pagos_recurrentes_mobile/core/network/api_client.dart';
import 'package:pagos_recurrentes_mobile/core/storage/local_app_database.dart';
import 'package:pagos_recurrentes_mobile/features/calendar/data/calendar_api.dart';
import 'package:pagos_recurrentes_mobile/features/payments/data/payments_api.dart';
import 'package:pagos_recurrentes_mobile/features/reports/data/reports_api.dart';
import 'package:pagos_recurrentes_mobile/features/services/data/services_api.dart';
import 'package:pagos_recurrentes_mobile/features/services/presentation/service_form_dialog.dart';
import 'package:pagos_recurrentes_mobile/features/services/presentation/services_page.dart';
import 'package:pagos_recurrentes_mobile/features/sync/data/sync_api.dart';
import 'package:pagos_recurrentes_mobile/shared/dependencies.dart';
import 'package:pagos_recurrentes_mobile/shared/widgets/service_name_fields.dart';

const service = {
  'id': '1',
  'user_id': 'owner',
  'active': true,
  'object_name': 'GT Central',
  'service_name': 'Internet fibra',
  'provider_name': 'Red Norte',
  'service_number': '11',
  'is_autopay': false,
  'initial_due_date': '2026-02-01',
  'frequency': 'monthly',
  'interval_count': 1,
  'currency': 'MXN',
  'version': 1,
};

http.Response jsonResponse(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'Content-Type': 'application/json; charset=utf-8'},
);

ApiClient client(Future<http.Response> Function(http.Request) respond) =>
    ApiClient(
      baseUrl: 'https://api.example.test',
      userId: 'owner',
      httpClient: MockClient(respond),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'legacy server fallback reads every service page and deduplicates names',
    () async {
      final offsets = <String?>[];
      final api = ServicesApi(
        client((request) async {
          if (request.url.path == '/services/suggestions') {
            return http.Response('{}', 404);
          }
          expect(request.url.path, '/services');
          final query = request.url.queryParameters;
          expect(query['object_name'], isNull);
          expect(query['status'], isNull);
          offsets.add(query['offset']);
          if (query['offset'] == '0') {
            return jsonResponse(
              List.generate(500, (i) => {...service, 'id': '$i'}),
            );
          }
          return jsonResponse([
            {
              ...service,
              'id': '500',
              'object_name': ' gt central ',
              'provider_name': 'Otro',
            },
            {
              ...service,
              'id': '501',
              'object_name': 'Oficina',
              'service_name': 'Agua',
            },
          ]);
        }),
      );
      final names = await api.suggestions();
      expect(offsets, ['0', '500']);
      expect(names['entities'], ['GT Central', 'Oficina']);
      expect(names['services'], ['Agua', 'Internet fibra']);
      expect(names['providers'], ['Otro', 'Red Norte']);
    },
  );

  test(
    'a working suggestions endpoint keeps names from one-time payments',
    () async {
      final api = ServicesApi(
        client((request) async {
          expect(request.url.path, '/services/suggestions');
          return jsonResponse({
            'entities': ['GT Central', 'GT Temporal'],
            'services': ['Internet fibra'],
            'providers': ['Red Norte'],
          });
        }),
      );
      expect((await api.suggestions())['entities'], [
        'GT Central',
        'GT Temporal',
      ]);
    },
  );

  testWidgets(
    'web filter and create form suggest existing names and submit new values',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final firstPage = Completer<http.Response>();
      var attempts = 0;
      String? filter;
      Map<String, dynamic>? saved;
      final httpClient = client((request) async {
        if (request.url.path == '/services/suggestions') {
          attempts++;
          return http.Response('{"detail":"Not a UUID"}', 422);
        }
        expect(request.url.path, '/services');
        if (request.method == 'POST') {
          saved = jsonDecode(request.body);
          return jsonResponse({...service, ...saved!});
        }
        final query = request.url.queryParameters;
        if (query['limit'] == '500') {
          expect(query['object_name'], isNull);
          if (!firstPage.isCompleted) return firstPage.future;
          return jsonResponse([
            service,
            if (saved != null) {...service, ...saved!},
          ]);
        }
        filter = query['object_name'];
        return jsonResponse([]);
      });

      await tester.pumpWidget(
        DependenciesScope(
          dependencies: AppDependencies(
            servicesApi: ServicesApi(httpClient),
            paymentsApi: PaymentsApi(httpClient),
            calendarApi: CalendarApi(httpClient),
            reportsApi: ReportsApi(httpClient),
            syncApi: SyncApi(
              apiClient: httpClient,
              localDatabase: LocalAppDatabase(userId: 'owner'),
            ),
          ),
          child: const MaterialApp(home: ServicesPage()),
        ),
      );
      await tester.pump();
      await tester.pump();
      final entity = find.descendant(
        of: find.byType(ServiceNameFields),
        matching: find.byType(TextField),
      );
      await tester.enterText(entity, 'GT');
      firstPage.complete(jsonResponse([service]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GT Central').last);
      await tester.pumpAndSettle();
      expect(filter, 'GT Central');

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(ServiceFormDialog),
        matching: find.byType(TextField),
      );
      const names = ['GT Central', 'Internet fibra', 'Red Norte'];
      for (var i = 0; i < names.length; i++) {
        final field = fields.at(i);
        await tester.enterText(field, names[i].substring(0, 2).toLowerCase());
        await tester.pumpAndSettle();
        await tester.tap(find.text(names[i]).last);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, names[i]);
        await tester.enterText(field, '${names[i]} nuevo');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      await tester.enterText(fields.at(3), '987');
      await tester.tap(find.text('Crear'));
      await tester.pumpAndSettle();
      expect(saved?['object_name'], 'GT Central nuevo');
      expect(saved?['service_name'], 'Internet fibra nuevo');
      expect(saved?['provider_name'], 'Red Norte nuevo');
      expect(attempts, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
