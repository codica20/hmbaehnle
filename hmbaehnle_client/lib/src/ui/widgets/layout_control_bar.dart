import 'package:material_ui/material_ui.dart';

import '../../models/runtime_state.dart';

/// Persistent header bar displaying broker/server status, track power, and NOTAUS.
class LayoutControlBar extends StatelessWidget {
  const LayoutControlBar({
    super.key,
    required this.connectionState,
    required this.layoutState,
    required this.canControlLayout,
    required this.hasPowerControl,
    required this.hasEmergencyStop,
    required this.onTogglePower,
    required this.onEmergencyStop,
  });

  final BrokerConnectionState connectionState;
  final LayoutRuntimeState layoutState;
  final bool canControlLayout;
  final bool hasPowerControl;
  final bool hasEmergencyStop;
  final VoidCallback onTogglePower;
  final VoidCallback onEmergencyStop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Material(
      color: colors.surfaceContainerLow,
      elevation: 1,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                _StatusIndicators(
                  connectionState: connectionState,
                  layoutState: layoutState,
                ),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      key: const ValueKey('layout-power-button'),
                      onPressed: canControlLayout && hasPowerControl
                          ? onTogglePower
                          : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(168, 52),
                        backgroundColor: layoutState.powerOn
                            ? Colors.green.shade700
                            : colors.surfaceContainerHighest,
                        foregroundColor: layoutState.powerOn
                            ? Colors.white
                            : colors.onSurface,
                      ),
                      icon: Icon(
                        layoutState.powerOn
                            ? Icons.power
                            : Icons.power_off_outlined,
                      ),
                      label: Text(
                        layoutState.powerOn ? 'Anlage: EIN' : 'Anlage: AUS',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    Tooltip(
                      message: 'Notaus auslösen (Taste: Leertaste)',
                      child: ElevatedButton.icon(
                        key: const ValueKey('emergency-stop-button'),
                        onPressed: canControlLayout && hasEmergencyStop
                            ? onEmergencyStop
                            : null,
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(180, 56),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 14,
                          ),
                          backgroundColor: Colors.red.shade700,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor:
                              Colors.red.shade200.withValues(alpha: 0.45),
                          disabledForegroundColor:
                              Colors.white.withValues(alpha: 0.7),
                          elevation: 3,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.dangerous_outlined, size: 26),
                        label: const Text(
                          'NOTAUS',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (layoutState.emergencyStopActive)
            Container(
              key: const ValueKey('emergency-stop-banner'),
              width: double.infinity,
              color: Colors.red.shade800,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.white),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Notaus aktiv – Loks gestoppt. Zum Fortsetzen Fahrbefehl geben oder „Anlage: EIN“ drücken.',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusIndicators extends StatelessWidget {
  const _StatusIndicators({
    required this.connectionState,
    required this.layoutState,
  });

  final BrokerConnectionState connectionState;
  final LayoutRuntimeState layoutState;

  @override
  Widget build(BuildContext context) {
    final (brokerLabel, brokerColor, brokerIcon) = switch (connectionState) {
      BrokerConnectionState.connected => (
          'Broker: Verbunden',
          Colors.green.shade700,
          Icons.cloud_done_outlined,
        ),
      BrokerConnectionState.connecting => (
          'Broker: Verbinde…',
          Colors.orange.shade700,
          Icons.sync,
        ),
      BrokerConnectionState.reconnecting => (
          'Broker: Verbinde neu…',
          Colors.orange.shade700,
          Icons.sync_problem,
        ),
      BrokerConnectionState.error => (
          'Broker: Fehler',
          Colors.red.shade700,
          Icons.cloud_off,
        ),
      BrokerConnectionState.disconnected => (
          'Broker: Getrennt',
          Colors.grey.shade700,
          Icons.cloud_off_outlined,
        ),
    };

    final serverOnline =
        connectionState == BrokerConnectionState.connected &&
        layoutState.serverOnline;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _StatusChip(
          icon: brokerIcon,
          label: brokerLabel,
          color: brokerColor,
        ),
        _StatusChip(
          icon: serverOnline ? Icons.dns : Icons.dns_outlined,
          label: serverOnline ? 'Server: Online' : 'Server: Offline',
          color: serverOnline ? Colors.green.shade700 : Colors.orange.shade800,
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}
