import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pagos_recurrentes_mobile/features/payments/presentation/one_time_payment_dialog.dart';
import 'package:pagos_recurrentes_mobile/features/services/presentation/service_form_dialog.dart';
import 'package:pagos_recurrentes_mobile/shared/app_preferences.dart';
import 'package:pagos_recurrentes_mobile/shared/app_access_gate.dart';
import 'package:pagos_recurrentes_mobile/core/network/api_client.dart';
import 'package:pagos_recurrentes_mobile/core/storage/local_app_database.dart';
import 'package:pagos_recurrentes_mobile/features/calendar/data/calendar_api.dart';
import 'package:pagos_recurrentes_mobile/features/payments/data/payments_api.dart';
import 'package:pagos_recurrentes_mobile/features/settings/presentation/settings_page.dart';
import 'package:pagos_recurrentes_mobile/features/reports/data/reports_api.dart';
import 'package:pagos_recurrentes_mobile/features/services/data/services_api.dart';
import 'package:pagos_recurrentes_mobile/features/sync/data/sync_api.dart';
import 'package:pagos_recurrentes_mobile/shared/dependencies.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('settings page smoke test', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    const userId = '00000000-0000-0000-0000-000000000001';
    final localDatabase = LocalAppDatabase(userId: userId);
    final apiClient = ApiClient(
      baseUrl: 'http://localhost:8000',
      userId: userId,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DependenciesScope(
          dependencies: AppDependencies(
            servicesApi: ServicesApi.local(localDatabase),
            paymentsApi: PaymentsApi.local(localDatabase),
            calendarApi: CalendarApi.local(localDatabase),
            reportsApi: ReportsApi.local(localDatabase),
            syncApi: SyncApi(
              apiClient: apiClient,
              localDatabase: localDatabase,
            ),
          ),
          child: const SettingsPage(),
        ),
      ),
    );

    expect(find.text('Configuracion'), findsOneWidget);
    expect(find.text('Preferencias'), findsOneWidget);
    expect(find.text('Usuario local'), findsOneWidget);
  });

  testWidgets('local logout hides account data and persists across restarts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = AppPreferences.instance;
    await prefs.load();
    await prefs.setLocalUser(name: 'Local', email: 'owner@example.test');
    await prefs.setPin('1234');
    final database = LocalAppDatabase(userId: 'test');
    await tester.pumpWidget(
      _app(database, const AppAccessGate(child: SettingsPage())),
    );
    await tester.scrollUntilVisible(
      find.text('Cerrar sesión'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Cerrar sesión'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cerrar sesión'));
    await tester.pumpAndSettle();
    await prefs.load();
    await tester.pumpAndSettle();
    expect(find.text('Sesión cerrada'), findsOneWidget);
    expect(find.text('Preferencias'), findsNothing);
    await tester.tap(find.text('Entrar'));
    await tester.pumpAndSettle();
    expect(find.text('Desbloquear'), findsOneWidget);
  });

  testWidgets(
    'entity field suggests existing names and accepts a new one in both forms',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final database = LocalAppDatabase(userId: 'test');
      await PaymentsApi.local(database).createOneTime(
        OneTimePaymentDraft(
          objectName: 'Oficina',
          serviceName: 'Agua',
          providerName: 'Zona norte',
          dueDate: DateTime(2027),
        ),
      );
      for (final dialog in [
        const ServiceFormDialog(),
        const OneTimePaymentDialog(),
      ]) {
        await tester.pumpWidget(_app(database, Scaffold(body: dialog)));
        await tester.pumpAndSettle();
        final field = find.byType(TextField).first;
        await tester.tap(field);
        await tester.enterText(field, 'fic');
        await tester.pumpAndSettle();
        expect(find.text('Oficina'), findsWidgets);
        await tester.tap(find.text('Oficina').last);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, 'Oficina');
        await tester.enterText(field, 'Oficina nueva');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(field).controller!.text,
          'Oficina nueva',
        );
      }
    },
  );
}

Widget _app(LocalAppDatabase db, Widget home) {
  return DependenciesScope(
    dependencies: AppDependencies(
      servicesApi: ServicesApi.local(db),
      paymentsApi: PaymentsApi.local(db),
      calendarApi: CalendarApi.local(db),
      reportsApi: ReportsApi.local(db),
      syncApi: SyncApi(
        apiClient: ApiClient(baseUrl: 'https://test.invalid', userId: 'test'),
        localDatabase: db,
      ),
    ),
    child: MaterialApp(home: home),
  );
}
