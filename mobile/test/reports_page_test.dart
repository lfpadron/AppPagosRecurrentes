import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pagos_recurrentes_mobile/core/network/api_client.dart';
import 'package:pagos_recurrentes_mobile/core/storage/local_app_database.dart';
import 'package:pagos_recurrentes_mobile/features/calendar/data/calendar_api.dart';
import 'package:pagos_recurrentes_mobile/features/payments/data/payments_api.dart';
import 'package:pagos_recurrentes_mobile/features/reports/data/reports_api.dart';
import 'package:pagos_recurrentes_mobile/features/reports/presentation/reports_page.dart';
import 'package:pagos_recurrentes_mobile/features/services/data/services_api.dart';
import 'package:pagos_recurrentes_mobile/features/sync/data/sync_api.dart';
import 'package:pagos_recurrentes_mobile/shared/dependencies.dart';

void main() {
  for (final format in ['Excel', 'CSV', 'JSON']) {
    testWidgets('exports totals and filtered payment details as $format', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(1000, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const pickerChannel = MethodChannel(
        'miguelruivo.flutter.plugins.filepicker',
      );
      final downloads = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pickerChannel,
        (call) async {
          expect(call.method, 'save');
          downloads.add(Map<Object?, Object?>.from(call.arguments as Map));
          return 'saved-report';
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pickerChannel,
          null,
        ),
      );

      var detailRequests = 0;
      late Map<String, String> summaryFilters;
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.test',
        userId: 'user-1',
        httpClient: MockClient((request) async {
          final query = request.url.queryParameters;
          if (request.url.path == '/services') return http.Response('[]', 200);
          if (request.url.path == '/reports/period-summary') {
            summaryFilters = query;
            return http.Response(
              jsonEncode({
                ...query,
                'payment_count': 1,
                'estimated_total': 100,
                'paid_total': 90,
                'manual_pending_total': 0,
                'autopay_pending_total': 0,
              }),
              200,
            );
          }
          expect(request.url.path, '/payments');
          detailRequests++;
          expect(query['start_date'], summaryFilters['start_date']);
          expect(query['end_date'], summaryFilters['end_date']);
          expect(query['currency'], 'MXN');
          expect(query['object_name'], 'Casa');
          expect(query['provider_name'], 'Proveedor');
          return http.Response(
            jsonEncode([
              {
                'id': 'payment-1',
                'user_id': 'user-1',
                'service_account_id': 'service-1',
                'payment_type': 'recurring',
                'status': 'paid',
                'object_name_snapshot': 'Casa, "México"',
                'service_name_snapshot': 'Luz',
                'provider_name_snapshot': 'Proveedor',
                'service_number_snapshot': '00123',
                'due_date': query['start_date'],
                'currency': 'MXN',
                'estimated_amount': 100,
                'paid_amount': 90,
                'paid_at': query['start_date'],
                'is_autopay_snapshot': false,
                'charge_account_snapshot': 'Cuenta principal',
                'payment_method': 'Transferencia',
                'notes': 'Línea 1\nLínea 2\tReferencia',
                'generated_by_system': true,
              },
            ]),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DependenciesScope(
            dependencies: AppDependencies(
              servicesApi: ServicesApi(apiClient),
              paymentsApi: PaymentsApi(apiClient),
              calendarApi: CalendarApi(apiClient),
              reportsApi: ReportsApi(apiClient),
              syncApi: SyncApi(
                apiClient: apiClient,
                localDatabase: LocalAppDatabase(userId: 'user-1'),
              ),
            ),
            child: const ReportsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Reporte a descargar'), findsOneWidget);
      await tester.ensureVisible(find.text(format));
      await tester.tap(find.text(format));
      await tester.pumpAndSettle();
      expect(downloads, hasLength(1));
      expect(detailRequests, 0);
      expect(downloads.first['fileName'], startsWith('reporte_periodo_MXN_'));
      final totals = utf8.decode(downloads.first['bytes'] as List<int>);
      if (format == 'JSON') {
        expect(jsonDecode(totals)['paid_total'], 90);
      } else {
        final separator = format == 'CSV' ? ',' : '\t';
        expect(totals, contains('campo${separator}valor${separator}moneda'));
        expect(
          totals,
          contains('cuanto_he_pagado${separator}90.00${separator}MXN'),
        );
      }

      final objectField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Predio/objeto',
      );
      final providerField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'Proveedor',
      );
      await tester.ensureVisible(objectField);
      await tester.enterText(objectField, 'Casa');
      await tester.enterText(providerField, 'Proveedor');
      await tester.tap(find.text('Aplicar filtros'));
      await tester.pumpAndSettle();
      await tester.enterText(objectField, 'Sin aplicar');

      await tester.ensureVisible(find.text('Totales').last);
      await tester.tap(find.text('Totales').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Detalle de pagos').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(format));
      await tester.tap(find.text(format));
      await tester.pumpAndSettle();

      expect(downloads, hasLength(2));
      expect(detailRequests, 1);
      final download = downloads.last;
      expect(download['fileName'], startsWith('reporte_periodo_detalle_MXN_'));
      final extension = {'Excel': 'xls', 'CSV': 'csv', 'JSON': 'json'}[format];
      expect(download['fileName'], endsWith('.$extension'));
      final content = utf8.decode(download['bytes'] as List<int>);
      if (format == 'JSON') {
        final payments = jsonDecode(content) as List<dynamic>;
        expect(payments, hasLength(1));
        expect(payments.single['id'], 'payment-1');
        expect(payments.single['paid_amount'], 90);
        expect(payments.single['service_number_snapshot'], '00123');
        expect(payments.single['notes'], 'Línea 1\nLínea 2\tReferencia');
      } else {
        final separator = format == 'CSV' ? ',' : '\t';
        expect((download['bytes'] as List<int>).take(3), [239, 187, 191]);
        expect(content, contains('id${separator}servicio_id${separator}tipo'));
        expect(
          content,
          contains('payment-1${separator}service-1${separator}recurring'),
        );
        expect(content, contains('"Casa, ""México"""'));
        expect(content, contains('"Línea 1\nLínea 2\tReferencia"'));
        expect(content, contains('MXN${separator}100.00${separator}90.00'));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
