import 'package:flutter/material.dart';

import '../../features/payments/data/payment_instance.dart';
import '../../features/services/data/service_account.dart';
import '../../features/sync/data/sync_api.dart';
import '../formatters.dart';

class SyncConflictDialog extends StatefulWidget {
  const SyncConflictDialog({required this.conflicts, super.key});

  final List<SyncConflict> conflicts;

  @override
  State<SyncConflictDialog> createState() => _SyncConflictDialogState();
}

class _SyncConflictDialogState extends State<SyncConflictDialog> {
  final SyncChoices _choices = {};

  void _chooseAll(SyncChoice? choice) {
    setState(() {
      _choices.clear();
      if (choice != null) {
        for (final conflict in widget.conflicts) {
          _choices[conflict] = choice;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxWidth < 650;
        return _dialog(context, compact, bounds.maxHeight < 500);
      },
    );
  }

  Widget _dialog(BuildContext context, bool compact, bool short) {
    final content = Scaffold(
      appBar: AppBar(
        title: const Text('Resolver conflictos'),
        leading: CloseButton(onPressed: () => Navigator.pop(context)),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!short) const Text('Elige una versión por registro.'),
              const SizedBox(height: 8),
              if (compact && !short) const Text('Aplicar a todos'),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (!compact) const Text('Aplicar a todos  '),
                    for (final side in SyncChoice.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: OutlinedButton(
                          onPressed: () => _chooseAll(side),
                          child: Text(_label(side)),
                        ),
                      ),
                    TextButton(
                      onPressed: () => _chooseAll(null),
                      child: const Text('Limpiar'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (!short)
                ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        const SizedBox(width: 104, child: Text('Conservar')),
                        Expanded(
                          child: Text(
                            compact ? 'Detalle y actualización' : 'Detalle',
                          ),
                        ),
                        if (!compact)
                          const SizedBox(
                            width: 145,
                            child: Text('Actualización'),
                          ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: ListView.separated(
                  itemCount: widget.conflicts.length,
                  separatorBuilder: (_, _) => const Divider(thickness: 2),
                  itemBuilder: (context, index) {
                    final conflict = widget.conflicts[index];
                    return Column(
                      children: [
                        for (final side in SyncChoice.values)
                          _version(conflict, side, compact),
                      ],
                    );
                  },
                ),
              ),
              if (!short) const Divider(),
              Text(
                '${_choices.length} de ${widget.conflicts.length} seleccionados',
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _choices.isEmpty
                    ? null
                    : () => Navigator.pop(context, _choices),
                child: const Text('Resolver conflictos'),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
    return compact || short
        ? Dialog.fullscreen(child: content)
        : Dialog(child: SizedBox(width: 880, height: 680, child: content));
  }

  Widget _version(SyncConflict conflict, SyncChoice side, bool compact) {
    final selected = _choices[conflict] == side;
    final row = side == SyncChoice.local ? conflict.local : conflict.remote;
    final date = formatDateTime(
      DateTime.tryParse('${row['last_modified_at']}'),
    );
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Ink(
        color: selected ? colors.primaryContainer : colors.surface,
        child: InkWell(
          onTap: () => setState(() {
            if (selected) {
              _choices.remove(conflict);
            } else {
              _choices[conflict] = side;
            }
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Row(
              children: [
                SizedBox(
                  width: 104,
                  child: Row(
                    children: [
                      Icon(
                        selected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        color: selected ? colors.primary : colors.outline,
                      ),
                      const SizedBox(width: 6),
                      Flexible(child: Text(_label(side))),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_detail(conflict, row)),
                      if (compact)
                        Text(
                          date,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                if (!compact) SizedBox(width: 145, child: Text(date)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _label(SyncChoice side) => side == SyncChoice.local ? 'Celular' : 'Web';

String _detail(SyncConflict conflict, Map<String, Object?> row) {
  final suffix = conflict.isPayment ? '_snapshot' : '';
  final title = [
    for (final field in [
      'object_name',
      'service_name',
      'provider_name',
      'service_number',
    ])
      if (row['$field$suffix']?.toString().isNotEmpty == true)
        row['$field$suffix'],
  ].join(' · ');
  final status = row['status'] as String;
  final description = conflict.isPayment
      ? "Pago · ${row['due_date']} · ${parsePaymentStatus(status).label}"
      : "Servicio · ${parseServiceLifecycleStatus(status).label}";
  final changes = <String>[
    if (row['estimated_amount'] != null)
      "Estimado ${row['estimated_amount']} ${row['currency']}",
    if (row['paid_amount'] != null)
      "Pagado ${row['paid_amount']} ${row['currency']}",
    for (final field in _detailLabels.entries)
      if (conflict.local[field.key] != conflict.remote[field.key])
        "${field.value} ${_display(row[field.key])}",
  ];
  return [
    title,
    description,
    changes.join(' · '),
  ].where((s) => s.isNotEmpty).join('\n');
}

String _display(Object? value) => switch (value) {
  true => 'Sí',
  false => 'No',
  null => '—',
  _ => value.toString(),
};

const _detailLabels = {
  'paid_at': 'Fecha de pago',
  'payment_method': 'Método',
  'notes': 'Notas',
  'cutoff_date': 'Corte',
  'initial_due_date': 'Primer vencimiento',
  'initial_cutoff_date': 'Primer corte',
  'frequency': 'Frecuencia',
  'interval_count': 'Intervalo',
  'recurrence_end_date': 'Fin',
  'recurrence_payment_count': 'Número de pagos',
  'charge_account': 'Cuenta',
  'charge_account_snapshot': 'Cuenta',
  'is_autopay': 'Domiciliado',
  'is_autopay_snapshot': 'Domiciliado',
  'provider_url': 'URL',
  'paused_from': 'Pausa',
  'ended_at': 'Terminación',
  'end_reason': 'Motivo',
  'weekend_adjustment': 'Fin de semana',
  'icon_key': 'Icono',
  'service_icon_key_snapshot': 'Icono',
  'receipt_file_id': 'Comprobante',
};
