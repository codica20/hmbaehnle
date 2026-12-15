import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/ui/widgets/hold_repeat_button.dart';

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      home: Scaffold(
        body: Center(child: child),
      ),
    );
  }

  testWidgets('single tap fires exactly once', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      wrap(
        HoldRepeatButton(
          label: 'Schneller',
          icon: Icons.add,
          onStep: () => count++,
        ),
      ),
    );

    await tester.tap(find.byType(HoldRepeatButton));
    await tester.pump(const Duration(milliseconds: 600));

    expect(count, 1);
  });

  testWidgets('releasing before 500 ms does not trigger repeat', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      wrap(
        HoldRepeatButton(
          label: 'Schneller',
          icon: Icons.add,
          onStep: () => count++,
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldRepeatButton)),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));

    expect(count, 1);
  });

  testWidgets('holding >= 500 ms repeats every 100 ms until released', (
    tester,
  ) async {
    var count = 0;
    await tester.pumpWidget(
      wrap(
        HoldRepeatButton(
          label: 'Schneller',
          icon: Icons.add,
          onStep: () => count++,
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldRepeatButton)),
    );
    expect(count, 1);

    // At 500 ms: first auto-repeat triggers
    await tester.pump(const Duration(milliseconds: 500));
    expect(count, 2);

    // At 600 ms, 700 ms, 800 ms: three more repeats
    await tester.pump(const Duration(milliseconds: 300));
    expect(count, 5);

    // Releasing stops further repeats immediately
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));
    expect(count, 5);
  });

  testWidgets('disabled button ignores taps and holds', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      wrap(
        HoldRepeatButton(
          label: 'Schneller',
          icon: Icons.add,
          enabled: false,
          onStep: () => count++,
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldRepeatButton)),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.up();

    expect(count, 0);
  });
}
