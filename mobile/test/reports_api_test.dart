import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pagos_recurrentes_mobile/core/network/api_client.dart';
import 'package:pagos_recurrentes_mobile/features/reports/data/reports_api.dart';

void main() {
  test('period summary falls back to payments when endpoint is missing', () async {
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
  });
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
