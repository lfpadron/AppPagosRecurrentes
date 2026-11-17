import '../../../core/network/api_client.dart';
import '../../../core/storage/local_app_database.dart';
import '../../../shared/formatters.dart';
import '../../payments/data/payment_instance.dart';

class ReportsApi {
  const ReportsApi(this._apiClient) : _localDatabase = null;
  const ReportsApi.local(this._localDatabase) : _apiClient = null;

  final ApiClient? _apiClient;
  final LocalAppDatabase? _localDatabase;

  Future<List<PaymentInstance>> periodDetails({
    required DateTime startDate,
    required DateTime endDate,
    required String currency,
    String? serviceAccountId,
    String? objectName,
    String? providerName,
  }) async {
    const pageSize = 90;
    final normalizedCurrency = currency.trim().toUpperCase();
    final payments = <PaymentInstance>[];
    final localDatabase = _localDatabase;
    var offset = 0;

    while (true) {
      final List<PaymentInstance> page;
      if (localDatabase != null) {
        page = await localDatabase.listPayments(
          startDate: startDate,
          endDate: endDate,
          serviceAccountId: serviceAccountId,
          objectName: objectName,
          providerName: providerName,
          currency: normalizedCurrency,
          includeCancelled: false,
          limit: pageSize,
          offset: offset,
        );
      } else {
        final data =
            await _apiClient!.getJson('/payments', {
                  'start_date': isoDate(startDate),
                  'end_date': isoDate(endDate),
                  'service_account_id': serviceAccountId,
                  'object_name': objectName,
                  'provider_name': providerName,
                  'currency': normalizedCurrency,
                  'include_cancelled': false,
                  'limit': pageSize,
                  'offset': offset,
                })
                as List<dynamic>;
        page = data
            .map(
              (item) => PaymentInstance.fromJson(item as Map<String, dynamic>),
            )
            .toList();
      }
      payments.addAll(
        page.where((payment) => !_isExcludedFromPeriodReport(payment)),
      );
      if (page.length < pageSize) break;
      offset += pageSize;
    }

    return payments;
  }

  Future<PeriodReportSummary> periodSummary({
    required DateTime startDate,
    required DateTime endDate,
    required String currency,
    String? serviceAccountId,
    String? objectName,
    String? providerName,
  }) async {
    final localDatabase = _localDatabase;
    final normalizedCurrency = currency.trim().toUpperCase();
    if (localDatabase != null) {
      final payments = await localDatabase.listPayments(
        startDate: startDate,
        endDate: endDate,
        serviceAccountId: serviceAccountId,
        objectName: objectName,
        providerName: providerName,
        currency: normalizedCurrency,
        includeCancelled: false,
        limit: 100000,
      );
      return _periodSummaryFromPayments(
        payments,
        startDate: startDate,
        endDate: endDate,
        serviceAccountId: serviceAccountId,
        objectName: objectName,
        providerName: providerName,
        currency: normalizedCurrency,
      );
    }
    final apiClient = _apiClient!;
    try {
      final data =
          await apiClient.getJson('/reports/period-summary', {
                'start_date': isoDate(startDate),
                'end_date': isoDate(endDate),
                'service_account_id': serviceAccountId,
                'object_name': objectName,
                'provider_name': providerName,
                'currency': normalizedCurrency,
              })
              as Map<String, dynamic>;
      return PeriodReportSummary.fromJson(data);
    } on ApiException catch (error) {
      if (error.statusCode != 404) rethrow;
      return _remotePeriodSummaryFromPayments(
        apiClient,
        startDate: startDate,
        endDate: endDate,
        serviceAccountId: serviceAccountId,
        objectName: objectName,
        providerName: providerName,
        currency: normalizedCurrency,
      );
    }
  }

  Future<ReportSummary> paidSummary({
    required DateTime startDate,
    required DateTime endDate,
    String? serviceAccountId,
    String? objectName,
    String? currency,
  }) async {
    final localDatabase = _localDatabase;
    if (localDatabase != null) {
      final payments = await localDatabase.listPayments(
        startDate: startDate,
        endDate: endDate,
        serviceAccountId: serviceAccountId,
        objectName: objectName,
        currency: currency,
        status: PaymentStatus.paid,
        includeCancelled: false,
        limit: 100000,
      );
      return _summaryFromPayments(
        payments,
        startDate: startDate,
        endDate: endDate,
        serviceAccountId: serviceAccountId,
        currency: currency,
        amountFor: (payment) => payment.paidAmount ?? payment.estimatedAmount,
      );
    }
    final data =
        await _apiClient!.getJson('/reports/paid-summary', {
              'start_date': isoDate(startDate),
              'end_date': isoDate(endDate),
              'service_account_id': serviceAccountId,
              'object_name': objectName,
              'currency': currency,
            })
            as Map<String, dynamic>;
    return ReportSummary.fromJson(data);
  }

  Future<ReportSummary> estimatedSummary({
    required DateTime startDate,
    required DateTime endDate,
    String? serviceAccountId,
    String? objectName,
    String? currency,
    bool includeCancelled = false,
  }) async {
    final localDatabase = _localDatabase;
    if (localDatabase != null) {
      final payments = await localDatabase.listPayments(
        startDate: startDate,
        endDate: endDate,
        serviceAccountId: serviceAccountId,
        objectName: objectName,
        currency: currency,
        includeCancelled: includeCancelled,
        limit: 100000,
      );
      final pendingPayments = payments
          .where((payment) => payment.status != PaymentStatus.paid)
          .toList();
      return _summaryFromPayments(
        pendingPayments,
        startDate: startDate,
        endDate: endDate,
        serviceAccountId: serviceAccountId,
        currency: currency,
        amountFor: (payment) => payment.estimatedAmount,
      );
    }
    final data =
        await _apiClient!.getJson('/reports/estimated-summary', {
              'start_date': isoDate(startDate),
              'end_date': isoDate(endDate),
              'service_account_id': serviceAccountId,
              'object_name': objectName,
              'currency': currency,
              'include_cancelled': includeCancelled,
            })
            as Map<String, dynamic>;
    return ReportSummary.fromJson(data);
  }
}

Future<PeriodReportSummary> _remotePeriodSummaryFromPayments(
  ApiClient apiClient, {
  required DateTime startDate,
  required DateTime endDate,
  required String? serviceAccountId,
  required String? objectName,
  required String? providerName,
  required String currency,
}) async {
  const pageSize = 90;
  final payments = <PaymentInstance>[];
  var offset = 0;

  while (true) {
    final query = {
      'start_date': isoDate(startDate),
      'end_date': isoDate(endDate),
      'service_account_id': serviceAccountId,
      'object_name': objectName,
      'provider_name': providerName,
      'currency': currency,
      'include_cancelled': false,
      'limit': pageSize,
      'offset': offset,
    };
    final data =
        await apiClient.getJsonCached(
              '/payments',
              query,
              cacheKey: _reportsCacheKey('period-payments', query),
              fallbackCacheKey: 'period-payments:last',
            )
            as List<dynamic>;
    final page = data
        .map((item) => PaymentInstance.fromJson(item as Map<String, dynamic>))
        .toList();
    payments.addAll(page);
    if (page.length < pageSize) break;
    offset += pageSize;
  }

  return _periodSummaryFromPayments(
    payments,
    startDate: startDate,
    endDate: endDate,
    serviceAccountId: serviceAccountId,
    objectName: objectName,
    providerName: providerName,
    currency: currency,
  );
}

String _reportsCacheKey(String prefix, Map<String, Object?> query) {
  final entries =
      query.entries
          .where((entry) => entry.value != null)
          .map((entry) => '${entry.key}=${entry.value}')
          .toList()
        ..sort();
  return '$prefix:${entries.join('&')}';
}

PeriodReportSummary _periodSummaryFromPayments(
  List<PaymentInstance> payments, {
  required DateTime startDate,
  required DateTime endDate,
  required String? serviceAccountId,
  required String? objectName,
  required String? providerName,
  required String currency,
}) {
  var estimatedTotal = 0.0;
  var paidTotal = 0.0;
  var manualPendingTotal = 0.0;
  var autopayPendingTotal = 0.0;
  var paymentCount = 0;

  for (final payment in payments) {
    if (_isExcludedFromPeriodReport(payment)) continue;
    paymentCount++;
    final estimated = payment.estimatedAmount ?? 0;
    estimatedTotal += estimated;
    if (payment.status == PaymentStatus.paid) {
      paidTotal += payment.paidAmount ?? estimated;
    } else if (payment.isAutopay) {
      autopayPendingTotal += estimated;
    } else {
      manualPendingTotal += estimated;
    }
  }

  return PeriodReportSummary(
    startDate: startDate,
    endDate: endDate,
    serviceAccountId: serviceAccountId,
    objectName: objectName,
    providerName: providerName,
    currency: currency,
    paymentCount: paymentCount,
    estimatedTotal: estimatedTotal,
    paidTotal: paidTotal,
    manualPendingTotal: manualPendingTotal,
    autopayPendingTotal: autopayPendingTotal,
  );
}

bool _isExcludedFromPeriodReport(PaymentInstance payment) {
  return payment.status == PaymentStatus.cancelled ||
      payment.status == PaymentStatus.cancelledByRecalculation ||
      payment.status == PaymentStatus.notApplicableException;
}

ReportSummary _summaryFromPayments(
  List<PaymentInstance> payments, {
  required DateTime startDate,
  required DateTime endDate,
  required String? serviceAccountId,
  required String? currency,
  required double? Function(PaymentInstance payment) amountFor,
}) {
  final totalsByStatus = <String, double>{};
  var total = 0.0;
  final currencies = <String>{};
  for (final payment in payments) {
    final amount = amountFor(payment) ?? 0;
    total += amount;
    currencies.add(payment.currency);
    totalsByStatus[payment.status.value] =
        (totalsByStatus[payment.status.value] ?? 0) + amount;
  }
  return ReportSummary(
    startDate: startDate,
    endDate: endDate,
    serviceAccountId: serviceAccountId,
    paymentCount: payments.length,
    totalAmount: total,
    currency:
        currency ?? (currencies.length == 1 ? currencies.first : 'VARIAS'),
    totalsByStatus: totalsByStatus,
  );
}

class ReportSummary {
  const ReportSummary({
    required this.startDate,
    required this.endDate,
    required this.paymentCount,
    required this.totalAmount,
    required this.currency,
    required this.totalsByStatus,
    this.serviceAccountId,
  });

  final DateTime startDate;
  final DateTime endDate;
  final String? serviceAccountId;
  final int paymentCount;
  final double totalAmount;
  final String currency;
  final Map<String, double> totalsByStatus;

  factory ReportSummary.fromJson(Map<String, dynamic> json) {
    return ReportSummary(
      startDate: DateTime.parse(json['start_date'] as String),
      endDate: DateTime.parse(json['end_date'] as String),
      serviceAccountId: json['service_account_id'] as String?,
      paymentCount: json['payment_count'] as int,
      totalAmount: _double(json['total_amount']),
      currency: json['currency'] as String,
      totalsByStatus: (json['totals_by_status'] as Map<String, dynamic>).map(
        (key, value) => MapEntry(key, _double(value)),
      ),
    );
  }

  Map<String, Object?> toJson() {
    return {
      'start_date': isoDate(startDate),
      'end_date': isoDate(endDate),
      'service_account_id': serviceAccountId,
      'payment_count': paymentCount,
      'total_amount': totalAmount,
      'currency': currency,
      'totals_by_status': totalsByStatus,
    };
  }
}

class PeriodReportSummary {
  const PeriodReportSummary({
    required this.startDate,
    required this.endDate,
    required this.currency,
    required this.paymentCount,
    required this.estimatedTotal,
    required this.paidTotal,
    required this.manualPendingTotal,
    required this.autopayPendingTotal,
    this.serviceAccountId,
    this.objectName,
    this.providerName,
  });

  final DateTime startDate;
  final DateTime endDate;
  final String? serviceAccountId;
  final String? objectName;
  final String? providerName;
  final String currency;
  final int paymentCount;
  final double estimatedTotal;
  final double paidTotal;
  final double manualPendingTotal;
  final double autopayPendingTotal;

  double get totalPending => manualPendingTotal + autopayPendingTotal;

  factory PeriodReportSummary.fromJson(Map<String, dynamic> json) {
    return PeriodReportSummary(
      startDate: DateTime.parse(json['start_date'] as String),
      endDate: DateTime.parse(json['end_date'] as String),
      serviceAccountId: json['service_account_id'] as String?,
      objectName: json['object_name'] as String?,
      providerName: json['provider_name'] as String?,
      currency: json['currency'] as String,
      paymentCount: json['payment_count'] as int,
      estimatedTotal: _double(json['estimated_total']),
      paidTotal: _double(json['paid_total']),
      manualPendingTotal: _double(json['manual_pending_total']),
      autopayPendingTotal: _double(json['autopay_pending_total']),
    );
  }

  Map<String, Object?> toJson() {
    return {
      'start_date': isoDate(startDate),
      'end_date': isoDate(endDate),
      'service_account_id': serviceAccountId,
      'object_name': objectName,
      'provider_name': providerName,
      'currency': currency,
      'payment_count': paymentCount,
      'estimated_total': estimatedTotal,
      'paid_total': paidTotal,
      'manual_pending_total': manualPendingTotal,
      'autopay_pending_total': autopayPendingTotal,
      'total_pending': totalPending,
    };
  }
}

double _double(Object? value) {
  if (value == null) return 0;
  if (value is num) return value.toDouble();
  return double.parse(value.toString());
}
