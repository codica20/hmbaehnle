import '../models/client_settings.dart';

/// Converts between DCC speed steps and user-facing percent/step strings.
class SpeedConverter {
  const SpeedConverter._();

  /// Converts [speedStep] in `[-maxStep, maxStep]` to rounded percent `[-100, 100]`.
  static int toPercent(int speedStep, int maxStep) {
    if (maxStep <= 0) {
      return 0;
    }
    final pct = ((speedStep / maxStep) * 100).round();
    return pct.clamp(-100, 100);
  }

  /// Formats the main speed readout in German according to [mode].
  static String formatMainDisplay(
    int speedStep,
    int maxStep,
    SpeedDisplayMode mode,
  ) {
    switch (mode) {
      case SpeedDisplayMode.percent:
        final pct = toPercent(speedStep, maxStep);
        if (speedStep == 0) {
          return 'Halt (0 %)';
        }
        if (speedStep > 0) {
          return 'Vorwärts $pct %';
        }
        return 'Rückwärts ${pct.abs()} %';
      case SpeedDisplayMode.step:
        if (speedStep > 0) {
          return '+$speedStep / $maxStep';
        }
        return '$speedStep / $maxStep';
    }
  }

  /// Formats a compact speed label for locomotive selection lists.
  static String formatCompact(
    int speedStep,
    int maxStep,
    SpeedDisplayMode mode,
  ) {
    switch (mode) {
      case SpeedDisplayMode.percent:
        final pct = toPercent(speedStep, maxStep);
        if (speedStep > 0) {
          return '+$pct %';
        }
        return '$pct %';
      case SpeedDisplayMode.step:
        if (speedStep > 0) {
          return '+$speedStep/$maxStep';
        }
        return '$speedStep/$maxStep';
    }
  }
}
