import 'package:material_ui/material_ui.dart';

import '../../models/client_settings.dart';
import '../../models/discovery_models.dart';
import '../../models/runtime_state.dart';
import '../../services/speed_converter.dart';
import 'hold_repeat_button.dart';

/// Main control panel for the currently selected locomotive.
class LocoControlPanel extends StatelessWidget {
  const LocoControlPanel({
    super.key,
    required this.locomotive,
    required this.locoState,
    required this.speedDisplayMode,
    required this.canControlLocos,
    required this.disabledReason,
    required this.onStepSpeed,
    required this.onToggleLight,
    required this.onToggleDirection,
  });

  final LocomotiveConfig locomotive;
  final LocoRuntimeState locoState;
  final SpeedDisplayMode speedDisplayMode;
  final bool canControlLocos;
  final String? disabledReason;
  final ValueChanged<int> onStepSpeed;
  final VoidCallback onToggleLight;
  final VoidCallback onToggleDirection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final mainSpeedText = SpeedConverter.formatMainDisplay(
      locoState.speedStep,
      locomotive.maxStep,
      speedDisplayMode,
    );

    final isForward = locoState.direction == LocoDirection.forward;
    final canDecrement =
        canControlLocos && locoState.speedStep > locomotive.minStep;
    final canIncrement =
        canControlLocos && locoState.speedStep < locomotive.maxStep;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                locomotive.name,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Decoder-Adresse ${locomotive.address} · ${locomotive.maxStep} Fahrstufen',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (!canControlLocos && disabledReason != null) ...[
                const SizedBox(height: 16),
                Container(
                  key: const ValueKey('loco-disabled-banner'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.lock_outline,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          disabledReason!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Card(
                elevation: 0,
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 28,
                  ),
                  child: Column(
                    children: [
                      Text(
                        'Aktuelle Geschwindigkeit',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            locoState.speedStep == 0
                                ? Icons.pause_circle_outline
                                : isForward
                                    ? Icons.arrow_circle_right_outlined
                                    : Icons.arrow_circle_left_outlined,
                            size: 36,
                            color: locoState.speedStep == 0
                                ? colors.onSurfaceVariant
                                : colors.primary,
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              mainSpeedText,
                              key: const ValueKey('loco-speed-display'),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.displaySmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              _LightAndDirectionCard(
                locoState: locoState,
                canControlLocos: canControlLocos,
                hasLightControl: locomotive.light != null,
                hasDirectionControl: locomotive.direction != null,
                onToggleLight: onToggleLight,
                onToggleDirection: onToggleDirection,
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: HoldRepeatButton(
                      key: const ValueKey('speed-minus-button'),
                      label: 'Langsamer / Rückwärts',
                      subLabel: '−1 Fahrstufe',
                      tooltip: 'Langsamer / Rückwärts (Taste: -)',
                      icon: Icons.remove,
                      enabled: canDecrement,
                      onStep: () => onStepSpeed(-1),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: HoldRepeatButton(
                      key: const ValueKey('speed-plus-button'),
                      label: 'Schneller / Vorwärts',
                      subLabel: '+1 Fahrstufe',
                      tooltip: 'Schneller / Vorwärts (Taste: +)',
                      icon: Icons.add,
                      enabled: canIncrement,
                      onStep: () => onStepSpeed(1),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LightAndDirectionCard extends StatelessWidget {
  const _LightAndDirectionCard({
    required this.locoState,
    required this.canControlLocos,
    required this.hasLightControl,
    required this.hasDirectionControl,
    required this.onToggleLight,
    required this.onToggleDirection,
  });

  final LocoRuntimeState locoState;
  final bool canControlLocos;
  final bool hasLightControl;
  final bool hasDirectionControl;
  final VoidCallback onToggleLight;
  final VoidCallback onToggleDirection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isForward = locoState.direction == LocoDirection.forward;
    final directionText = isForward ? 'Vorwärts' : 'Rückwärts';

    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  locoState.lightOn
                      ? Icons.lightbulb
                      : Icons.lightbulb_outline,
                  size: 28,
                  color: locoState.lightOn
                      ? Colors.amber.shade700
                      : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Stirnlicht (F0): ${locoState.lightOn ? 'EIN' : 'AUS'}',
                        key: const ValueKey('loco-light-status'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        locoState.lightOn
                            ? 'Scheint in Richtung: $directionText'
                            : 'Eingestellte Lichtrichtung: $directionText',
                        key: const ValueKey('loco-direction-status'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  isForward ? Icons.arrow_forward : Icons.arrow_back,
                  color: locoState.lightOn
                      ? Colors.amber.shade800
                      : colors.onSurfaceVariant,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('light-toggle-button'),
                    onPressed:
                        canControlLocos && hasLightControl ? onToggleLight : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: locoState.lightOn
                          ? Colors.amber.shade200
                          : null,
                      foregroundColor: locoState.lightOn
                          ? Colors.brown.shade900
                          : null,
                    ),
                    icon: Icon(
                      locoState.lightOn
                          ? Icons.lightbulb
                          : Icons.lightbulb_outline,
                    ),
                    label: Text(locoState.lightOn ? 'Licht Aus' : 'Licht Ein'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('direction-toggle-button'),
                    onPressed: canControlLocos && hasDirectionControl
                        ? onToggleDirection
                        : null,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    icon: const Icon(Icons.swap_horiz),
                    label: Text('Richtung: $directionText'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
