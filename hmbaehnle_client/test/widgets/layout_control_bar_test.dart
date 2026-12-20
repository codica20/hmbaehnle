import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/runtime_state.dart';
import 'package:hmbaehnle_client/src/ui/widgets/layout_control_bar.dart';

void main() {
  testWidgets('displays status, power toggle, NOTAUS button, and emergency banner', (
    tester,
  ) async {
    var powerToggled = 0;
    var estopPressed = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LayoutControlBar(
            connectionState: BrokerConnectionState.connected,
            layoutState: const LayoutRuntimeState(
              serverOnline: true,
              powerOn: true,
              emergencyStopActive: true,
            ),
            canControlLayout: true,
            hasPowerControl: true,
            hasEmergencyStop: true,
            onTogglePower: () => powerToggled++,
            onEmergencyStop: () => estopPressed++,
          ),
        ),
      ),
    );

    expect(find.text('Broker: Verbunden'), findsOneWidget);
    expect(find.text('Server: Online'), findsOneWidget);
    expect(find.text('Anlage: EIN'), findsOneWidget);
    expect(find.text('NOTAUS'), findsOneWidget);
    expect(find.byKey(const ValueKey('emergency-stop-banner')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('layout-power-button')));
    await tester.tap(find.byKey(const ValueKey('emergency-stop-button')));

    expect(powerToggled, 1);
    expect(estopPressed, 1);
  });

  testWidgets('disables buttons when layout control is unavailable', (
    tester,
  ) async {
    var estopPressed = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LayoutControlBar(
            connectionState: BrokerConnectionState.disconnected,
            layoutState: const LayoutRuntimeState(
              serverOnline: false,
              powerOn: false,
              emergencyStopActive: false,
            ),
            canControlLayout: false,
            hasPowerControl: true,
            hasEmergencyStop: true,
            onTogglePower: () {},
            onEmergencyStop: () => estopPressed++,
          ),
        ),
      ),
    );

    expect(find.text('Server: Offline'), findsOneWidget);
    expect(find.byKey(const ValueKey('emergency-stop-banner')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('emergency-stop-button')));
    expect(estopPressed, 0);
  });

  testWidgets('shows keyboard shortcut tooltip on NOTAUS button', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LayoutControlBar(
            connectionState: BrokerConnectionState.connected,
            layoutState: const LayoutRuntimeState(serverOnline: true, powerOn: true),
            canControlLayout: true,
            hasPowerControl: true,
            hasEmergencyStop: true,
            onTogglePower: () {},
            onEmergencyStop: () {},
          ),
        ),
      ),
    );

    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip && w.message == 'Notaus auslösen (Taste: Leertaste)',
      ),
      findsOneWidget,
    );
  });
}
