import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pagos_recurrentes_mobile/core/network/api_client.dart';
import 'package:pagos_recurrentes_mobile/core/storage/local_app_database.dart';
import 'package:pagos_recurrentes_mobile/features/reports/data/reports_api.dart';

void main() {
  test(
    'period summary falls back to payments when endpoint is missing',
    () async {
      SharedPreferences.setMockInitialValues({});
      final requestedPaths = <String>[];
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.test',
        userId: 'user-1',
        httpClient: MockClient((request) async {
          requestedPaths.add(request.url.path);
          if (request.url.path == '/reports/period-summary') {
            return http.Response(
              '{"detail":"Not Found"}',
              404,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path == '/payments') {
            expect(request.url.queryParameters['limit'], '90');
            return http.Response(
              jsonEncode([
                _payment(
                  id: 'payment-paid',
                  status: 'paid',
                  estimatedAmount: 100,
                  paidAmount: 90,
                ),
                _payment(
                  id: 'payment-manual',
                  status: 'due_soon',
                  estimatedAmount: 200,
                ),
                _payment(
                  id: 'payment-autopay',
                  status: 'autopay_pending_confirmation',
                  estimatedAmount: 300,
                  isAutopay: true,
                ),
                _payment(
                  id: 'payment-cancelled',
                  status: 'cancelled',
                  estimatedAmount: 400,
                ),
              ]),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{"detail":"Unexpected path"}', 500);
        }),
      );

      final summary = await ReportsApi(apiClient).periodSummary(
        startDate: DateTime(2026, 5),
        endDate: DateTime(2026, 5, 31),
        currency: 'mxn',
      );

      expect(
        requestedPaths,
        containsAllInOrder(['/reports/period-summary', '/payments']),
      );
      expect(summary.paymentCount, 3);
      expect(summary.currency, 'MXN');
      expect(summary.estimatedTotal, 600);
      expect(summary.paidTotal, 90);
      expect(summary.manualPendingTotal, 200);
      expect(summary.autopayPendingTotal, 300);
      expect(summary.totalPending, 500);
      expect(summary.toJson()['total_pending'], 500);
    },
  );

  test('period details fetch every page with the applied filters', () async {
    final requestedOffsets = <int>[];
    final rows = List.generate(
      94,
      (index) => _payment(
        id: 'payment-$index',
        status: index < 3
            ? [
                'cancelled',
                'cancelled_by_recalculation',
                'not_applicable_exception',
              ][index]
            : 'paid',
        estimatedAmount: 100,
        paidAmount: 90,
      ),
    );
    final api = ReportsApi(
      ApiClient(
        baseUrl: 'https://api.example.test',
        userId: 'user-1',
        httpClient: MockClient((request) async {
          expect(request.url.path, '/payments');
          final query = request.url.queryParameters;
          expect(query, containsPair('start_date', '2026-05-01'));
          expect(query, containsPair('end_date', '2026-05-31'));
          expect(query, containsPair('service_account_id', 'service-1'));
          expect(query, containsPair('object_name', 'Casa'));
          expect(query, containsPair('provider_name', 'Proveedor'));
          expect(query, containsPair('currency', 'MXN'));
          expect(query, containsPair('include_cancelled', 'false'));
          expect(query, containsPair('limit', '90'));
          final offset = int.parse(query['offset']!);
          requestedOffsets.add(offset);
          return http.Response(
            jsonEncode(rows.skip(offset).take(90).toList()),
            200,
          );
        }),
      ),
    );

    final payments = await api.periodDetails(
      startDate: DateTime(2026, 5),
      endDate: DateTime(2026, 5, 31),
      currency: ' mxn ',
      serviceAccountId: 'service-1',
      objectName: 'Casa',
      providerName: 'Proveedor',
    );

    expect(requestedOffsets, [0, 90]);
    expect(
      payments.map((payment) => payment.id),
      List.generate(91, (index) => 'payment-${index + 3}'),
    );
    expect(payments.last.paidAmount, 90);
  });

  test('local period details match summary filters across pages', () async {
    final matching = List.generate(
      95,
      (index) => {
        ..._payment(
          id: 'matching-$index',
          status: 'paid',
          estimatedAmount: 100,
        ),
        'due_date': index == 0 ? '2026-05-01' : '2026-05-31',
      },
    );
    final excluded = [
      {'due_date': '2026-04-30'},
      {'due_date': '2026-06-01'},
      {'service_account_id': 'service-2'},
      {'object_name_snapshot': 'Oficina'},
      {'provider_name_snapshot': 'Otro'},
      {'currency': 'USD'},
      {'status': 'cancelled'},
      {'status': 'cancelled_by_recalculation'},
      {'status': 'not_applicable_exception'},
    ];
    SharedPreferences.setMockInitialValues({
      'local_app_database:seeded_v2': true,
      'local_app_database:schema_version':
          LocalAppDatabase.currentSchemaVersion,
      'local_app_database:services': '[]',
      'local_app_database:payments': jsonEncode([
        ...matching,
        for (var index = 0; index < excluded.length; index++)
          {
            ..._payment(
              id: 'excluded-$index',
              status: 'paid',
              estimatedAmount: 500,
            ),
            ...excluded[index],
          },
      ]),
    });
    final api = ReportsApi.local(LocalAppDatabase(userId: 'user-1'));
    final payments = await api.periodDetails(
      startDate: DateTime(2026, 5),
      endDate: DateTime(2026, 5, 31),
      currency: ' mxn ',
      serviceAccountId: 'service-1',
      objectName: 'cas',
      providerName: 'provee',
    );
    final summary = await api.periodSummary(
      startDate: DateTime(2026, 5),
      endDate: DateTime(2026, 5, 31),
      currency: ' mxn ',
      serviceAccountId: 'service-1',
      objectName: 'cas',
      providerName: 'provee',
    );

    expect(payments, hasLength(95));
    expect(
      payments.map((payment) => payment.id).toSet(),
      matching.map((payment) => payment['id']).toSet(),
    );
    expect(summary.paymentCount, payments.length);
    expect(summary.estimatedTotal, 9500);
    expect(
      await api.periodDetails(
        startDate: DateTime(2026, 5),
        endDate: DateTime(2026, 5, 31),
        currency: 'EUR',
      ),
      isEmpty,
    );
  });

  test(
    'period details fail instead of returning an incomplete report',
    () async {
      final api = ReportsApi(
        ApiClient(
          baseUrl: 'https://api.example.test',
          userId: 'user-1',
          httpClient: MockClient((request) async {
            if (request.url.queryParameters['offset'] != '0') {
              return http.Response('{"detail":"No disponible"}', 500);
            }
            return http.Response(
              jsonEncode(
                List.generate(
                  90,
                  (index) => _payment(
                    id: 'payment-$index',
                    status: 'paid',
                    estimatedAmount: 100,
                  ),
                ),
              ),
              200,
            );
          }),
        ),
      );

      await expectLater(
        api.periodDetails(
          startDate: DateTime(2026, 5),
          endDate: DateTime(2026, 5, 31),
          currency: 'MXN',
        ),
        throwsA(isA<ApiException>()),
      );
    },
  );
}

Map<String, Object?> _payment({
  required String id,
  required String status,
  required num estimatedAmount,
  num? paidAmount,
  bool isAutopay = false,
}) {
  return {
    'id': id,
    'user_id': 'user-1',
    'service_account_id': 'service-1',
    'payment_type': 'recurring',
    'status': status,
    'object_name_snapshot': 'Casa',
    'service_name_snapshot': 'Ejemplo',
    'provider_name_snapshot': 'Proveedor',
    'service_number_snapshot': '001',
    'due_date': '2026-05-10',
    'currency': 'MXN',
    'estimated_amount': estimatedAmount,
    'paid_amount': paidAmount,
    'paid_at': paidAmount == null ? null : '2026-05-10',
    'is_autopay_snapshot': isAutopay,
    'generated_by_system': true,
  };
}
