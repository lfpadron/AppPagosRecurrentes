import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/network/api_client.dart';
import '../../../shared/app_preferences.dart';
import '../../../shared/date_picker.dart';
import '../../../shared/dependencies.dart';
import '../../../shared/export/download_file.dart';
import '../../../shared/export/export_format.dart';
import '../../../shared/export/simple_xlsx.dart';
import '../../../shared/formatters.dart';
import '../../../shared/service_currency_options.dart';
import '../../../shared/widgets/api_error_view.dart';
import '../../payments/data/payment_instance.dart';
import '../../reports/data/reports_api.dart';
import '../../services/data/service_account.dart';

enum _ReportPreset { thisMonth, previousMonth, nextMonth, custom }

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  bool _loaded = false;
  _ReportPreset _preset = _ReportPreset.thisMonth;
  String? _serviceId;
  late String _currency;
  List<ServiceAccount> _services = const [];
  final _objectNameController = TextEditingController();
  final _providerNameController = TextEditingController();
  late DateTime _startDate;
  late DateTime _endDate;
  late Future<List<ServiceAccount>> _servicesFuture;
  late Future<PeriodReportSummary> _summaryFuture;

  ReportsApi get _reportsApi => DependenciesScope.of(context).reportsApi;

  @override
  void initState() {
    super.initState();
    final today = dateOnly(DateTime.now());
    _startDate = DateTime(today.year, today.month);
    _endDate = DateTime(today.year, today.month + 1, 0);
    _currency = AppPreferences.instance.defaultCurrency;
    _servicesFuture = Future.value(const []);
    _summaryFuture = Future.value(_emptySummary());
  }

  @override
  void dispose() {
    _objectNameController.dispose();
    _providerNameController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _servicesFuture = DependenciesScope.of(
      context,
    ).servicesApi.listAllServices();
    _servicesFuture.then((services) {
      if (!mounted) return;
      final nextCurrency = _preferredCurrencyFor(services);
      setState(() {
        _services = services;
        _currency = nextCurrency;
        _summaryFuture = _fetchSummary();
      });
    });
    _refreshSummary();
  }

  PeriodReportSummary _emptySummary() {
    return PeriodReportSummary(
      startDate: _startDate,
      endDate: _endDate,
      currency: _currency,
      paymentCount: 0,
      estimatedTotal: 0,
      paidTotal: 0,
      manualPendingTotal: 0,
      autopayPendingTotal: 0,
    );
  }

  String _preferredCurrencyFor(List<ServiceAccount> services) {
    final options = _currencyOptionsFor(services);
    final preferred = AppPreferences.instance.defaultCurrency;
    if (options.contains(preferred)) return preferred;
    if (options.contains(_currency)) return _currency;
    return options.first;
  }

  List<String> _currencyOptionsFor(List<ServiceAccount> services) {
    final options = serviceCurrencyOptions(services);
    if (options.isEmpty) {
      return [AppPreferences.instance.defaultCurrency];
    }
    return options;
  }

  Future<PeriodReportSummary> _fetchSummary() {
    return _reportsApi.periodSummary(
      startDate: _startDate,
      endDate: _endDate,
      serviceAccountId: _serviceId,
      objectName: _textOrNull(_objectNameController),
      providerName: _textOrNull(_providerNameController),
      currency: _currency,
    );
  }

  void _refreshSummary() {
    setState(() {
      _summaryFuture = _fetchSummary();
    });
  }

  void _clearFilters() {
    setState(() {
      _objectNameController.clear();
      _providerNameController.clear();
      _serviceId = null;
      _currency = _preferredCurrencyFor(_services);
      _preset = _ReportPreset.thisMonth;
      _applyPresetDates();
      _summaryFuture = _fetchSummary();
    });
  }

  void _applyPresetDates() {
    final today = dateOnly(DateTime.now());
    if (_preset == _ReportPreset.thisMonth) {
      _startDate = DateTime(today.year, today.month);
      _endDate = DateTime(today.year, today.month + 1, 0);
    } else if (_preset == _ReportPreset.previousMonth) {
      _startDate = DateTime(today.year, today.month - 1);
      _endDate = DateTime(today.year, today.month, 0);
    } else if (_preset == _ReportPreset.nextMonth) {
      _startDate = DateTime(today.year, today.month + 1);
      _endDate = DateTime(today.year, today.month + 2, 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reportes')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ReportSection(
            title: 'Filtros',
            icon: Icons.tune_outlined,
            child: Column(
              children: [
                TextField(
                  controller: _objectNameController,
                  decoration: const InputDecoration(
                    labelText: 'Predio/objeto',
                    prefixIcon: Icon(Icons.location_city_outlined),
                  ),
                  onSubmitted: (_) => _refreshSummary(),
                ),
                const SizedBox(height: 12),
                FutureBuilder<List<ServiceAccount>>(
                  future: _servicesFuture,
                  builder: (context, snapshot) {
                    final services = snapshot.data ?? _services;
                    final selectedService =
                        services.any((service) => service.id == _serviceId)
                        ? _serviceId ?? ''
                        : '';
                    return DropdownButtonFormField<String>(
                      initialValue: selectedService,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Servicio',
                        prefixIcon: Icon(Icons.home_repair_service_outlined),
                      ),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('Todos')),
                        ...services.map(
                          (service) => DropdownMenuItem(
                            value: service.id,
                            child: Text(
                              '${service.objectName} - ${service.serviceName}',
                            ),
                          ),
                        ),
                      ],
                      onChanged: (value) {
                        _serviceId = value == null || value.isEmpty
                            ? null
                            : value;
                        _refreshSummary();
                      },
                    );
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _providerNameController,
                  decoration: const InputDecoration(
                    labelText: 'Proveedor',
                    prefixIcon: Icon(Icons.business_outlined),
                  ),
                  onSubmitted: (_) => _refreshSummary(),
                ),
                const SizedBox(height: 12),
                FutureBuilder<List<ServiceAccount>>(
                  future: _servicesFuture,
                  builder: (context, snapshot) {
                    final services = snapshot.data ?? _services;
                    final currencies = _currencyOptionsFor(services);
                    final selectedCurrency = currencies.contains(_currency)
                        ? _currency
                        : _preferredCurrencyFor(services);
                    if (selectedCurrency != _currency) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted || _currency == selectedCurrency) return;
                        setState(() {
                          _currency = selectedCurrency;
                          _summaryFuture = _fetchSummary();
                        });
                      });
                    }
                    return DropdownButtonFormField<String>(
                      initialValue: selectedCurrency,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Moneda',
                        prefixIcon: Icon(Icons.currency_exchange_outlined),
                      ),
                      items: [
                        ...currencies.map(
                          (currency) => DropdownMenuItem(
                            value: currency,
                            child: Text(currency),
                          ),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null || value.isEmpty) return;
                        _currency = value;
                        _refreshSummary();
                      },
                    );
                  },
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _refreshSummary,
                        icon: const Icon(Icons.search),
                        label: const Text('Aplicar filtros'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _clearFilters,
                        icon: const Icon(Icons.cleaning_services_outlined),
                        label: const Text('Limpiar'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _ReportSection(
            title: 'Resumen del periodo',
            icon: Icons.summarize_outlined,
            child: Column(
              children: [
                DropdownButtonFormField<_ReportPreset>(
                  initialValue: _preset,
                  decoration: const InputDecoration(
                    labelText: 'Atajo',
                    prefixIcon: Icon(Icons.event_outlined),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: _ReportPreset.thisMonth,
                      child: Text('Este mes'),
                    ),
                    DropdownMenuItem(
                      value: _ReportPreset.previousMonth,
                      child: Text('Mes anterior'),
                    ),
                    DropdownMenuItem(
                      value: _ReportPreset.nextMonth,
                      child: Text('Proximo mes'),
                    ),
                    DropdownMenuItem(
                      value: _ReportPreset.custom,
                      child: Text('Rango personalizado'),
                    ),
                  ],
                  onChanged: (value) {
                    _preset = value ?? _ReportPreset.thisMonth;
                    _applyPresetDates();
                    _refreshSummary();
                  },
                ),
                if (_preset == _ReportPreset.custom)
                  _RangePicker(
                    start: _startDate,
                    end: _endDate,
                    onChanged: (start, end) {
                      _startDate = start;
                      _endDate = end;
                      _refreshSummary();
                    },
                  ),
                const SizedBox(height: 12),
                FutureBuilder<PeriodReportSummary>(
                  future: _summaryFuture,
                  builder: (context, snapshot) => _SummaryResult(
                    snapshot: snapshot,
                    onRetry: _refreshSummary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportSection extends StatelessWidget {
  const _ReportSection({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon),
                const SizedBox(width: 8),
                Text(title, style: Theme.of(context).textTheme.titleLarge),
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}

class _SummaryResult extends StatefulWidget {
  const _SummaryResult({required this.snapshot, required this.onRetry});

  final AsyncSnapshot<PeriodReportSummary> snapshot;
  final VoidCallback onRetry;

  @override
  State<_SummaryResult> createState() => _SummaryResultState();
}

class _SummaryResultState extends State<_SummaryResult> {
  _ReportExportType _exportType = _ReportExportType.totals;
  bool _exporting = false;

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (snapshot.hasError) {
      final error = snapshot.error;
      return ApiErrorView(
        message: error is ApiException ? error.message : error.toString(),
        onRetry: widget.onRetry,
      );
    }
    final summary = snapshot.data!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            '${formatDate(summary.startDate)} a ${formatDate(summary.endDate)}',
          ),
          subtitle: Text(
            '${summary.paymentCount} pagos en ${summary.currency}',
          ),
          trailing: const Icon(Icons.date_range_outlined),
        ),
        _SummaryAmountRow(
          label: 'Estimado',
          value: summary.estimatedTotal,
          currency: summary.currency,
          icon: Icons.request_quote_outlined,
        ),
        _SummaryAmountRow(
          label: 'Cuanto he pagado',
          value: summary.paidTotal,
          currency: summary.currency,
          icon: Icons.payments_outlined,
        ),
        _SummaryAmountRow(
          label: 'Cuanto me falta por pagar',
          value: summary.manualPendingTotal,
          currency: summary.currency,
          icon: Icons.pending_actions_outlined,
        ),
        _SummaryAmountRow(
          label: 'Pendiente por domiciliacion',
          value: summary.autopayPendingTotal,
          currency: summary.currency,
          icon: Icons.account_balance_wallet_outlined,
        ),
        const Divider(height: 24),
        _SummaryAmountRow(
          label: 'Total pendiente',
          value: summary.totalPending,
          currency: summary.currency,
          icon: Icons.calculate_outlined,
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<_ReportExportType>(
          initialValue: _exportType,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Reporte a descargar',
            prefixIcon: Icon(Icons.description_outlined),
          ),
          items: const [
            DropdownMenuItem(
              value: _ReportExportType.totals,
              child: Text('Totales'),
            ),
            DropdownMenuItem(
              value: _ReportExportType.details,
              child: Text('Detalle de pagos'),
            ),
          ],
          onChanged: _exporting
              ? null
              : (value) {
                  if (value == null) return;
                  setState(() => _exportType = value);
                },
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _exporting
                  ? null
                  : () => _export(
                      context,
                      format: _ReportExportFormat.excel,
                      summary: summary,
                    ),
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Excel'),
            ),
            OutlinedButton.icon(
              onPressed: _exporting
                  ? null
                  : () => _export(
                      context,
                      format: _ReportExportFormat.csv,
                      summary: summary,
                    ),
              icon: const Icon(Icons.text_snippet_outlined),
              label: const Text('CSV'),
            ),
            OutlinedButton.icon(
              onPressed: _exporting
                  ? null
                  : () => _export(
                      context,
                      format: _ReportExportFormat.json,
                      summary: summary,
                    ),
              icon: const Icon(Icons.data_object_outlined),
              label: const Text('JSON'),
            ),
          ],
        ),
        if (_exporting) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ],
      ],
    );
  }

  Future<void> _export(
    BuildContext context, {
    required _ReportExportFormat format,
    required PeriodReportSummary summary,
  }) async {
    final exportType = _exportType;
    setState(() => _exporting = true);
    try {
      final payments = exportType == _ReportExportType.details
          ? await DependenciesScope.of(context).reportsApi.periodDetails(
              startDate: summary.startDate,
              endDate: summary.endDate,
              currency: summary.currency,
              serviceAccountId: summary.serviceAccountId,
              objectName: summary.objectName,
              providerName: summary.providerName,
            )
          : null;
      if (!context.mounted) return;
      await _showExport(
        context,
        format: format,
        summary: summary,
        payments: payments,
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No se pudo exportar el reporte: '
            '${error is ApiException ? error.message : error}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _showExport(
    BuildContext context, {
    required _ReportExportFormat format,
    required PeriodReportSummary summary,
    List<PaymentInstance>? payments,
  }) async {
    final reportName = payments == null
        ? 'reporte_periodo'
        : 'reporte_periodo_detalle';
    final baseName =
        '${reportName}_${summary.currency}_${isoDate(summary.startDate)}_${isoDate(summary.endDate)}';
    if (format == _ReportExportFormat.excel) {
      await downloadBytesFile(
        fileName: exportFileName(baseName, 'xlsx'),
        bytes: buildSimpleXlsx(
          sheetName: payments == null ? 'Totales' : 'Detalle de pagos',
          rows: payments == null
              ? _summaryRows(summary)
              : _paymentRows(payments, formatAmounts: false),
          numericCells: true,
        ),
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
      return;
    }
    final rawContent = switch (format) {
      _ReportExportFormat.json => const JsonEncoder.withIndent('  ').convert(
        payments == null
            ? summary.toJson()
            : payments.map((payment) => payment.toJson()).toList(),
      ),
      _ReportExportFormat.csv =>
        payments == null
            ? _summaryCsv(summary)
            : _paymentsDelimited(payments, ','),
      _ReportExportFormat.excel => '',
    };
    final label = switch (format) {
      _ReportExportFormat.json => 'JSON',
      _ReportExportFormat.csv => 'CSV',
      _ReportExportFormat.excel => 'Excel',
    };
    final extension = switch (format) {
      _ReportExportFormat.json => 'json',
      _ReportExportFormat.csv => 'csv',
      _ReportExportFormat.excel => 'xlsx',
    };
    final mimeType = switch (format) {
      _ReportExportFormat.json => utf8Mime('application/json'),
      _ReportExportFormat.csv => utf8Mime('text/csv'),
      _ReportExportFormat.excel =>
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    };
    final content = format == _ReportExportFormat.json
        ? rawContent
        : withUtf8Bom(rawContent);
    final downloaded = await downloadTextFile(
      fileName: exportFileName(baseName, extension),
      content: content,
      mimeType: mimeType,
    );
    if (!context.mounted || downloaded) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          payments == null
              ? 'Export $label - Reporte de periodo'
              : 'Export $label - Detalle de pagos',
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 520),
          child: SingleChildScrollView(child: SelectableText(content)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }
}

class _SummaryAmountRow extends StatelessWidget {
  const _SummaryAmountRow({
    required this.label,
    required this.value,
    required this.currency,
    required this.icon,
  });

  final String label;
  final double value;
  final String currency;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(label),
      trailing: Text(
        formatMoneyWithCurrency(value, currency),
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }
}

enum _ReportExportFormat { excel, csv, json }

enum _ReportExportType { totals, details }

List<List<Object?>> _paymentRows(
  List<PaymentInstance> payments, {
  bool formatAmounts = true,
}) {
  return <List<Object?>>[
    [
      'id',
      'servicio_id',
      'tipo',
      'estado',
      'predio_objeto',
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
    ],
    for (final payment in payments)
      [
        payment.id,
        payment.serviceAccountId,
        payment.paymentType.value,
        payment.status.value,
        payment.objectName,
        payment.serviceName,
        payment.providerName,
        payment.serviceNumber,
        payment.cutoffDate == null ? null : isoDate(payment.cutoffDate!),
        isoDate(payment.dueDate),
        payment.currency,
        !formatAmounts || payment.estimatedAmount == null
            ? payment.estimatedAmount
            : formatAmount(payment.estimatedAmount),
        !formatAmounts || payment.paidAmount == null
            ? payment.paidAmount
            : formatAmount(payment.paidAmount),
        payment.paidAt == null ? null : isoDate(payment.paidAt!),
        payment.isAutopay,
        payment.chargeAccount,
        payment.paymentMethod,
        payment.receiptFileId,
        payment.notes,
      ],
  ];
}

String _paymentsDelimited(List<PaymentInstance> payments, String separator) {
  return _paymentRows(payments)
      .map((row) {
        return row
            .map((value) {
              final text = value?.toString() ?? '';
              if (text.contains(separator) ||
                  text.contains('"') ||
                  text.contains('\n') ||
                  text.contains('\r')) {
                return '"${text.replaceAll('"', '""')}"';
              }
              return text;
            })
            .join(separator);
      })
      .join('\n');
}

String _summaryCsv(PeriodReportSummary summary) {
  final rows = [
    'campo,valor,moneda',
    'fecha_inicio,${isoDate(summary.startDate)},',
    'fecha_fin,${isoDate(summary.endDate)},',
    'predio_objeto,${_csv(summary.objectName ?? '')},',
    'servicio_id,${summary.serviceAccountId ?? ''},',
    'proveedor,${_csv(summary.providerName ?? '')},',
    'pagos,${summary.paymentCount},',
    'estimado,${formatAmount(summary.estimatedTotal)},${summary.currency}',
    'cuanto_he_pagado,${formatAmount(summary.paidTotal)},${summary.currency}',
    'cuanto_me_falta_por_pagar,${formatAmount(summary.manualPendingTotal)},${summary.currency}',
    'pendiente_por_domiciliacion,${formatAmount(summary.autopayPendingTotal)},${summary.currency}',
    'total_pendiente,${formatAmount(summary.totalPending)},${summary.currency}',
  ];
  return rows.join('\n');
}

List<List<Object?>> _summaryRows(PeriodReportSummary summary) {
  return [
    ['campo', 'valor', 'moneda'],
    ['fecha_inicio', isoDate(summary.startDate), null],
    ['fecha_fin', isoDate(summary.endDate), null],
    ['predio_objeto', summary.objectName, null],
    ['servicio_id', summary.serviceAccountId, null],
    ['proveedor', summary.providerName, null],
    ['pagos', summary.paymentCount, null],
    ['estimado', summary.estimatedTotal, summary.currency],
    ['cuanto_he_pagado', summary.paidTotal, summary.currency],
    ['cuanto_me_falta_por_pagar', summary.manualPendingTotal, summary.currency],
    [
      'pendiente_por_domiciliacion',
      summary.autopayPendingTotal,
      summary.currency,
    ],
    ['total_pendiente', summary.totalPending, summary.currency],
  ];
}

String _csv(String value) {
  if (!value.contains(',') && !value.contains('"') && !value.contains('\n')) {
    return value;
  }
  return '"${value.replaceAll('"', '""')}"';
}

String? _textOrNull(TextEditingController controller) {
  final value = controller.text.trim();
  return value.isEmpty ? null : value;
}

class _RangePicker extends StatelessWidget {
  const _RangePicker({
    required this.start,
    required this.end,
    required this.onChanged,
  });

  final DateTime start;
  final DateTime end;
  final void Function(DateTime start, DateTime end) onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pick(context, true),
              icon: const Icon(Icons.event_outlined),
              label: Text(formatDate(start)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pick(context, false),
              icon: const Icon(Icons.event_available_outlined),
              label: Text(formatDate(end)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pick(BuildContext context, bool isStart) async {
    final picked = await pickAppDate(
      context,
      initialDate: isStart ? start : end,
    );
    if (picked == null) return;
    final normalized = dateOnly(picked);
    if (isStart) {
      onChanged(normalized, normalized.isAfter(end) ? normalized : end);
    } else {
      onChanged(normalized.isBefore(start) ? normalized : start, normalized);
    }
  }
}
