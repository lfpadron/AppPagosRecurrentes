import 'package:flutter/material.dart';

import '../dependencies.dart';

class ServiceNameFields extends StatefulWidget {
  const ServiceNameFields({
    required this.entity,
    this.service,
    this.provider,
    this.serviceLabel = 'Servicio',
    this.onApply,
    super.key,
  });

  final TextEditingController entity;
  final TextEditingController? service;
  final TextEditingController? provider;
  final String serviceLabel;
  final VoidCallback? onApply;

  @override
  State<ServiceNameFields> createState() => _ServiceNameFieldsState();
}

class _ServiceNameFieldsState extends State<ServiceNameFields> {
  late Future<Map<String, List<String>>> _options;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _options = DependenciesScope.of(context).servicesApi.suggestions();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, List<String>>>(
      future: _options,
      builder: (context, snapshot) {
        final editing = widget.onApply == null;
        final loading = snapshot.connectionState == ConnectionState.waiting;
        const progress = SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
        Widget field(
          TextEditingController controller,
          String label,
          IconData icon,
          String key,
        ) {
          return Padding(
            padding: EdgeInsets.only(bottom: editing ? 12 : 0),
            child: DropdownMenuFormField<String>(
              controller: controller,
              label: Text(label),
              leadingIcon: Icon(icon),
              trailingIcon: loading ? progress : null,
              selectedTrailingIcon: loading ? progress : null,
              expandedInsets: EdgeInsets.zero,
              menuHeight: 240,
              requestFocusOnTap: true,
              enableFilter: true,
              // Enter must preserve a newly typed name, even if it is a prefix.
              enableSearch: false,
              onSelected: (_) => widget.onApply?.call(),
              validator: (_) => editing && controller.text.trim().isEmpty
                  ? 'Campo requerido'
                  : null,
              dropdownMenuEntries: [
                for (final value in snapshot.data?[key] ?? const <String>[])
                  DropdownMenuEntry(value: value, label: value),
              ],
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            field(
              widget.entity,
              'Entidad',
              Icons.location_city_outlined,
              'entities',
            ),
            if (widget.service != null)
              field(
                widget.service!,
                widget.serviceLabel,
                Icons.home_repair_service_outlined,
                'services',
              ),
            if (widget.provider != null)
              field(
                widget.provider!,
                'Proveedor',
                Icons.business_outlined,
                'providers',
              ),
            if (snapshot.hasError && !loading)
              TextButton.icon(
                onPressed: () {
                  final api = DependenciesScope.of(context).servicesApi;
                  setState(() => _options = api.suggestions());
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar sugerencias'),
              ),
          ],
        );
      },
    );
  }
}
