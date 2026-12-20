import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/client_settings.dart';
import 'package:hmbaehnle_client/src/models/discovery_models.dart';
import 'package:hmbaehnle_client/src/models/runtime_state.dart';
import 'package:hmbaehnle_client/src/ui/widgets/loco_control_panel.dart';

void main() {
  const loco = LocomotiveConfig(
    address: 3,
    name: 'BR 218',
    speed: NumberEntityConfig(
      name: 'Fahrstufe',
      uniqueId: 'hmbaehnle_loco_3_speed',
      commandTopic: 'hmbaehnle/loco/3/speed/set',
      stateTopic: 'hmbaehnle/loco/3/speed/state',
      min: -14,
      max: 14,
    ),
    direction: SelectEntityConfig(
      name: 'Richtung',
      uniqueId: 'hmbaehnle_loco_3_direction',
      commandTopic: 'hmbaehnle/loco/3/direction/set',
      stateTopic: 'hmbaehnle/loco/3/direction/state',
    ),
    light: SwitchEntityConfig(
      name: 'Licht (F0)',
      uniqueId: 'hmbaehnle_loco_3_light',
      commandTopic: 'hmbaehnle/loco/3/light/set',
      stateTopic: 'hmbaehnle/loco/3/light/state',
    ),
  );

  testWidgets('switches display between percent and step mode', (tester) async {
    const state = LocoRuntimeState(
      speedStep: 7,
      direction: LocoDirection.forward,
      lightOn: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocoControlPanel(
            locomotive: loco,
            locoState: state,
            speedDisplayMode: SpeedDisplayMode.percent,
            canControlLocos: true,
            disabledReason: null,
            onStepSpeed: (_) {},
            onToggleLight: () {},
            onToggleDirection: () {},
          ),
        ),
      ),
    );

    expect(find.text('Vorwärts 50 %'), findsOneWidget);
    expect(find.text('Stirnlicht (F0): EIN'), findsOneWidget);
    expect(find.text('Scheint in Richtung: Vorwärts'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocoControlPanel(
            locomotive: loco,
            locoState: state,
            speedDisplayMode: SpeedDisplayMode.step,
            canControlLocos: true,
            disabledReason: null,
            onStepSpeed: (_) {},
            onToggleLight: () {},
            onToggleDirection: () {},
          ),
        ),
      ),
    );

    expect(find.text('+7 / 14'), findsOneWidget);
  });

  testWidgets('locks controls when disabled and shows reason', (tester) async {
    var stepped = false;
    var lightToggled = false;
    var directionToggled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocoControlPanel(
            locomotive: loco,
            locoState: const LocoRuntimeState(),
            speedDisplayMode: SpeedDisplayMode.percent,
            canControlLocos: false,
            disabledReason: 'Steuerung gesperrt: Anlage ist ausgeschaltet.',
            onStepSpeed: (_) => stepped = true,
            onToggleLight: () => lightToggled = true,
            onToggleDirection: () => directionToggled = true,
          ),
        ),
      ),
    );

    expect(
      find.text('Steuerung gesperrt: Anlage ist ausgeschaltet.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('speed-plus-button')));
    final lightBtn = find.byKey(const ValueKey('light-toggle-button'));
    await tester.ensureVisible(lightBtn);
    await tester.tap(lightBtn);
    final dirBtn = find.byKey(const ValueKey('direction-toggle-button'));
    await tester.ensureVisible(dirBtn);
    await tester.tap(dirBtn);

    expect(stepped, isFalse);
    expect(lightToggled, isFalse);
    expect(directionToggled, isFalse);
  });

  testWidgets('places speed buttons below light toggle and shows keyboard tooltips', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocoControlPanel(
            locomotive: loco,
            locoState: const LocoRuntimeState(),
            speedDisplayMode: SpeedDisplayMode.percent,
            canControlLocos: true,
            disabledReason: null,
            onStepSpeed: (_) {},
            onToggleLight: () {},
            onToggleDirection: () {},
          ),
        ),
      ),
    );

    final lightTop =
        tester.getTopLeft(find.byKey(const ValueKey('light-toggle-button'))).dy;
    final minusTop =
        tester.getTopLeft(find.byKey(const ValueKey('speed-minus-button'))).dy;
    final plusTop =
        tester.getTopLeft(find.byKey(const ValueKey('speed-plus-button'))).dy;

    expect(lightTop, lessThan(minusTop));
    expect(lightTop, lessThan(plusTop));

    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && w.message == 'Langsamer / Rückwärts (Taste: -)',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && w.message == 'Schneller / Vorwärts (Taste: +)',
      ),
      findsOneWidget,
    );
  });
}
