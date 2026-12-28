import 'package:flutter/material.dart';

import '../app_preferences.dart';
import '../auth/auth_session_controller.dart';

class DeleteAccountButton extends StatelessWidget {
  const DeleteAccountButton({super.key});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.error,
      ),
      icon: const Icon(Icons.delete_forever_outlined),
      label: const Text('Borrar usuario'),
      onPressed: () => _confirm(context),
    );
  }

  Future<void> _confirm(BuildContext context) async {
    final prefs = AppPreferences.instance;
    final auth = AuthSessionController.instance;
    final account = auth.userId;
    final messenger = ScaffoldMessenger.of(context);
    if (prefs.linkedUserId != null && prefs.linkedUserId != account) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Inicia sesión con el correo vinculado en Sincronización para borrar la cuenta y sus datos.',
          ),
        ),
      );
      return;
    }

    var checked = false;
    var busy = false;
    String? error;
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => PopScope(
          canPop: !busy,
          child: AlertDialog(
            scrollable: true,
            title: const Text('Borrar usuario'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  account == null
                      ? 'Se borrarán el usuario local, el PIN, los servicios y los pagos de este dispositivo. Esta acción es irreversible y solo afecta los datos locales.'
                      : 'Se eliminarán la cuenta ${auth.userEmail}, todos sus servicios, pagos e historial del servidor y los datos de este dispositivo. Las copias locales en otros dispositivos se deben borrar allí. Esta acción es irreversible.',
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Entiendo que perderé mis datos y quiero borrar mi usuario.',
                  ),
                  value: checked,
                  onChanged: busy
                      ? null
                      : (value) => update(() => checked = value ?? false),
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: !checked || busy
                    ? null
                    : () async {
                        update(() {
                          busy = true;
                          error = null;
                        });
                        try {
                          if (account != auth.userId) {
                            throw Exception(
                              'La sesión cambió. Revisa la cuenta.',
                            );
                          }
                          if (account != null) await auth.deleteAccount();
                          await prefs.eraseLocalAccount();
                          if (context.mounted) Navigator.pop(context, true);
                        } catch (e) {
                          if (context.mounted) {
                            update(() {
                              error = formatAuthError(e);
                              busy = false;
                            });
                          }
                        }
                      },
                child: Text(busy ? 'Borrando…' : 'Ok'),
              ),
            ],
          ),
        ),
      ),
    );
    if (deleted == true && messenger.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Usuario y datos borrados.')),
      );
    }
  }
}
