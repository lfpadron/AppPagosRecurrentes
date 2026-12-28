import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';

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
          if (request.url.path == '/services/suggestions') {
            return http.Response('{}', 200);
          }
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
      final totalsBytes = downloads.first['bytes'] as List<int>;
      if (format == 'Excel') {
        expect(downloads.first['fileName'], endsWith('.xlsx'));
        final sheet = SpreadsheetDecoder.decodeBytes(
          totalsBytes,
        ).tables['Totales']!;
        expect(sheet.rows, hasLength(12));
        expect(sheet.rows.every((row) => row.length == 3), isTrue);
        expect(sheet.rows.first, ['campo', 'valor', 'moneda']);
        expect(sheet.rows[6][1], isA<num>());
        expect(sheet.rows[6][1], 1);
        expect(sheet.rows[8], ['cuanto_he_pagado', 90, 'MXN']);
      } else if (format == 'JSON') {
        expect(jsonDecode(utf8.decode(totalsBytes))['paid_total'], 90);
      } else {
        final totals = utf8.decode(totalsBytes);
        expect(totals, contains('campo,valor,moneda'));
        expect(totals, contains('cuanto_he_pagado,90.00,MXN'));
      }

      final objectField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.label is Text &&
            (widget.decoration!.label as Text).data == 'Entidad',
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
      final extension = {'Excel': 'xlsx', 'CSV': 'csv', 'JSON': 'json'}[format];
      expect(download['fileName'], endsWith('.$extension'));
      final bytes = download['bytes'] as List<int>;
      if (format == 'Excel') {
        final sheet = SpreadsheetDecoder.decodeBytes(
          bytes,
        ).tables['Detalle de pagos']!;
        expect(sheet.rows, hasLength(2));
        expect(sheet.rows.every((row) => row.length == 19), isTrue);
        expect(sheet.rows.first, [
          'id',
          'servicio_id',
          'tipo',
          'estado',
          'entidad',
          'servicio',
          'proveedor',
          'numero_servicio',
          'fecha_corte',
          'fecha_limite',
          'moneda',
          'monto_estimado',
          'monto_pagado',
          'fecha_pago',
          'domiciliado',
          'cuenta_cargo',
          'metodo_pago',
          'comprobante_id',
          'notas',
        ]);
        final payment = sheet.rows[1];
        expect(payment[0], 'payment-1');
        expect(payment[1], 'service-1');
        expect(payment[4], 'Casa, "México"');
        expect(payment[7], '00123');
        expect(payment[9], summaryFilters['start_date']);
        expect(payment[10], 'MXN');
        expect(payment[11], isA<num>());
        expect(payment[11], 100);
        expect(payment[12], isA<num>());
        expect(payment[12], 90);
        expect(payment[15], 'Cuenta principal');
        expect(payment[16], 'Transferencia');
        expect(payment[18], 'Línea 1\nLínea 2\tReferencia');
      } else if (format == 'JSON') {
        final payments = jsonDecode(utf8.decode(bytes)) as List<dynamic>;
        expect(payments, hasLength(1));
        expect(payments.single['id'], 'payment-1');
        expect(payments.single['paid_amount'], 90);
        expect(payments.single['service_number_snapshot'], '00123');
        expect(payments.single['notes'], 'Línea 1\nLínea 2\tReferencia');
      } else {
        final content = utf8.decode(bytes);
        expect(bytes.take(3), [239, 187, 191]);
        expect(content, contains('id,servicio_id,tipo'));
        expect(content, contains('payment-1,service-1,recurring'));
        expect(content, contains('"Casa, ""México"""'));
        expect(content, contains('"Línea 1\nLínea 2\tReferencia"'));
        expect(content, contains('MXN,100.00,90.00'));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
