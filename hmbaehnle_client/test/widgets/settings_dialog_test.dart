import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/client_settings.dart';
import 'package:hmbaehnle_client/src/ui/widgets/settings_dialog.dart';

void main() {
  testWidgets('validates required host and saves updated websocket/mode settings', (
    tester,
  ) async {
    ClientSettings? savedResult;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  savedResult = await SettingsDialog.show(
                    context,
                    initialSettings: const ClientSettings(),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Try saving with empty host -> validation error shown
    await tester.tap(find.byKey(const ValueKey('settings-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('Bitte eine Host-Adresse angeben.'), findsOneWidget);
    expect(savedResult, isNull);

    // Fill host, switch to WebSocket, enter WS path, toggle TLS, switch to Fahrstufe
    await tester.enterText(
      find.byKey(const ValueKey('settings-host-field')),
      '192.168.0.10',
    );
    await tester.tap(find.byKey(const ValueKey('settings-transport-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WebSocket (ws / wss)').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('settings-ws-path-field')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('settings-ws-path-field')),
      '/mqtt',
    );

    final tlsFinder = find.byKey(const ValueKey('settings-tls-switch'));
    await tester.ensureVisible(tlsFinder);
    await tester.tap(tlsFinder);

    final stepModeFinder = find.text('Fahrstufe');
    await tester.ensureVisible(stepModeFinder);
    await tester.tap(stepModeFinder);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('settings-save-button')));
    await tester.pumpAndSettle();

    expect(savedResult, isNotNull);
    expect(savedResult!.host, '192.168.0.10');
    expect(savedResult!.transportType, MqttTransportType.webSocket);
    expect(savedResult!.webSocketPath, '/mqtt');
    expect(savedResult!.useTls, isTrue);
    expect(savedResult!.speedDisplayMode, SpeedDisplayMode.step);
  });
}
