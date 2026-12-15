import 'package:material_ui/material_ui.dart';

import '../models/runtime_state.dart';
import '../state/hmbaehnle_controller.dart';
import 'widgets/layout_control_bar.dart';
import 'widgets/loco_control_panel.dart';
import 'widgets/loco_selector.dart';
import 'widgets/settings_dialog.dart';

/// Primary application screen combining layout controls, loco list, and throttle.
class MainScreen extends StatelessWidget {
  const MainScreen({
    super.key,
    required this.controller,
  });

  final HmBaehnleController controller;

  Future<void> _openSettings(BuildContext context) async {
    final next = await SettingsDialog.show(
      context,
      initialSettings: controller.settings,
    );
    if (next != null) {
      await controller.updateSettings(next);
    }
  }

  String? _disabledControlReason() {
    if (!controller.isConnected) {
      return 'Steuerung gesperrt: Keine Verbindung zum MQTT-Broker.';
    }
    if (!controller.layoutState.serverOnline) {
      return 'Steuerung gesperrt: HmBaehnle-Server ist offline.';
    }
    if (!controller.layoutState.powerOn) {
      return 'Steuerung gesperrt: Anlage ist ausgeschaltet.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final central = controller.centralConfig;

        return Scaffold(
          appBar: AppBar(
            title: const Text('HmBaehnle'),
            actions: [
              IconButton(
                key: const ValueKey('open-settings-button'),
                tooltip: 'Einstellungen',
                icon: const Icon(Icons.settings),
                onPressed: () => _openSettings(context),
              ),
            ],
          ),
          body: Column(
            children: [
              LayoutControlBar(
                connectionState: controller.connectionState,
                layoutState: controller.layoutState,
                canControlLayout: controller.canControlLayout,
                hasPowerControl: central.power != null,
                hasEmergencyStop: central.emergencyStop != null,
                onTogglePower: () =>
                    controller.setTrackPower(!controller.layoutState.powerOn),
                onEmergencyStop: controller.triggerEmergencyStop,
              ),
              if (controller.errorMessage != null)
                _ErrorBanner(
                  message: controller.errorMessage!,
                  onRetry: controller.settings.hasValidBrokerHost
                      ? controller.connect
                      : null,
                ),
              Expanded(
                child: _buildBody(context),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context) {
    final locos = controller.locomotives;
    if (locos.isEmpty) {
      return _EmptyState(
        controller: controller,
        onOpenSettings: () => _openSettings(context),
      );
    }

    final selectedLoco = controller.selectedLocomotive ?? locos.first;
    final selectedState = controller.locoStateFor(selectedLoco.address);
    final disabledReason = _disabledControlReason();

    return LayoutBuilder(
      builder: (context, constraints) {
        final useSidebar = constraints.maxWidth >= 760;
        final selector = LocoSelector(
          locomotives: locos,
          selectedAddress: selectedLoco.address,
          locoStateFor: controller.locoStateFor,
          speedDisplayMode: controller.settings.speedDisplayMode,
          onSelectLoco: controller.selectLoco,
          isSidebar: useSidebar,
        );

        final panel = LocoControlPanel(
          locomotive: selectedLoco,
          locoState: selectedState,
          speedDisplayMode: controller.settings.speedDisplayMode,
          canControlLocos: controller.canControlLocos,
          disabledReason: disabledReason,
          onStepSpeed: controller.stepSpeed,
          onToggleLight: controller.toggleLight,
          onToggleDirection: controller.toggleDirection,
        );

        if (useSidebar) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              selector,
              Expanded(child: panel),
            ],
          );
        }

        return Column(
          children: [
            selector,
            Expanded(child: panel),
          ],
        );
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.message,
    this.onRetry,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: colors.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: colors.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: colors.onErrorContainer),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              child: const Text('Erneut verbinden'),
            ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.controller,
    required this.onOpenSettings,
  });

  final HmBaehnleController controller;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    late final IconData icon;
    late final String title;
    late final String subtitle;
    var showSettingsButton = false;

    if (!controller.settings.hasValidBrokerHost) {
      icon = Icons.settings_input_antenna;
      title = 'Kein MQTT-Broker eingerichtet';
      subtitle =
          'Bitte die Verbindungsdaten des MQTT-Brokers in den Einstellungen hinterlegen.';
      showSettingsButton = true;
    } else if (controller.connectionState == BrokerConnectionState.connecting ||
        controller.connectionState == BrokerConnectionState.reconnecting) {
      icon = Icons.sync;
      title = 'Verbindung zum MQTT-Broker wird aufgebaut…';
      subtitle =
          '${controller.settings.host}:${controller.settings.effectivePort}';
    } else if (!controller.isConnected) {
      icon = Icons.cloud_off_outlined;
      title = 'Nicht mit dem MQTT-Broker verbunden';
      subtitle =
          'Verbindung zu ${controller.settings.host}:${controller.settings.effectivePort} prüfen.';
      showSettingsButton = true;
    } else if (!controller.layoutState.serverOnline) {
      icon = Icons.dns_outlined;
      title = 'HmBaehnle-Server ist offline';
      subtitle =
          'Warte auf den Server-Start und Discovery-Nachrichten über „${controller.settings.effectiveDiscoveryPrefix}“.';
    } else {
      icon = Icons.train_outlined;
      title = 'Noch keine Loks empfangen';
      subtitle =
          'Warte auf Home-Assistant-Discovery-Payloads unter „${controller.settings.effectiveDiscoveryPrefix}“.';
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 64, color: colors.onSurfaceVariant),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (showSettingsButton) ...[
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onOpenSettings,
                  icon: const Icon(Icons.settings),
                  label: const Text('Einstellungen öffnen'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
