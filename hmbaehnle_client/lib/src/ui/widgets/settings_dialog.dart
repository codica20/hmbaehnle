import 'package:material_ui/material_ui.dart';

import '../../models/client_settings.dart';

/// Modal settings dialog for MQTT broker connection and display preferences.
class SettingsDialog extends StatefulWidget {
  const SettingsDialog({
    super.key,
    required this.initialSettings,
  });

  final ClientSettings initialSettings;

  static Future<ClientSettings?> show(
    BuildContext context, {
    required ClientSettings initialSettings,
  }) {
    return showDialog<ClientSettings>(
      context: context,
      builder: (context) => SettingsDialog(initialSettings: initialSettings),
    );
  }

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _hostController;
  late final TextEditingController _portController;
  late final TextEditingController _wsPathController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late final TextEditingController _discoveryPrefixController;

  late MqttTransportType _transportType;
  late bool _useTls;
  late SpeedDisplayMode _speedDisplayMode;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    final s = widget.initialSettings;
    _hostController = TextEditingController(text: s.host);
    _portController = TextEditingController(text: s.port?.toString() ?? '');
    _wsPathController = TextEditingController(text: s.webSocketPath ?? '');
    _usernameController = TextEditingController(text: s.username ?? '');
    _passwordController = TextEditingController(text: s.password ?? '');
    _discoveryPrefixController = TextEditingController(
      text: s.discoveryPrefix,
    );
    _transportType = s.transportType;
    _useTls = s.useTls;
    _speedDisplayMode = s.speedDisplayMode;
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _wsPathController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _discoveryPrefixController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final portRaw = _portController.text.trim();
    final port = portRaw.isEmpty ? null : int.parse(portRaw);
    final wsPathRaw = _wsPathController.text.trim();
    final usernameRaw = _usernameController.text.trim();
    final passwordRaw = _passwordController.text;
    final prefixRaw = _discoveryPrefixController.text.trim();

    final result = ClientSettings(
      host: _hostController.text.trim(),
      port: port,
      transportType: _transportType,
      webSocketPath: _transportType == MqttTransportType.webSocket &&
              wsPathRaw.isNotEmpty
          ? wsPathRaw
          : null,
      useTls: _useTls,
      username: usernameRaw.isEmpty ? null : usernameRaw,
      password: passwordRaw.isEmpty ? null : passwordRaw,
      discoveryPrefix: prefixRaw.isEmpty
          ? ClientSettings.defaultDiscoveryPrefix
          : prefixRaw,
      speedDisplayMode: _speedDisplayMode,
    );

    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final defaultPort = _transportType == MqttTransportType.webSocket
        ? ClientSettings.defaultWebSocketPort
        : ClientSettings.defaultTcpPort;

    return AlertDialog(
      title: const Text('Einstellungen'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'MQTT-Broker',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('settings-host-field'),
                  controller: _hostController,
                  decoration: const InputDecoration(
                    labelText: 'Host-Adresse *',
                    hintText: 'z. B. 192.168.0.10 oder localhost',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Bitte eine Host-Adresse angeben.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<MqttTransportType>(
                  key: const ValueKey('settings-transport-field'),
                  initialValue: _transportType,
                  decoration: const InputDecoration(
                    labelText: 'Verbindungstyp',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: MqttTransportType.tcp,
                      child: Text('TCP'),
                    ),
                    DropdownMenuItem(
                      value: MqttTransportType.webSocket,
                      child: Text('WebSocket (ws / wss)'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() {
                        _transportType = value;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('settings-port-field'),
                  controller: _portController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Port (optional)',
                    hintText: 'Standard: $defaultPort',
                    border: const OutlineInputBorder(),
                  ),
                  validator: (value) {
                    final trimmed = value?.trim() ?? '';
                    if (trimmed.isEmpty) {
                      return null;
                    }
                    final parsed = int.tryParse(trimmed);
                    if (parsed == null || parsed < 1 || parsed > 65535) {
                      return 'Bitte einen gültigen Port (1–65535) angeben.';
                    }
                    return null;
                  },
                ),
                if (_transportType == MqttTransportType.webSocket) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const ValueKey('settings-ws-path-field'),
                    controller: _wsPathController,
                    decoration: const InputDecoration(
                      labelText: 'WebSocket-Pfad (optional)',
                      hintText: 'z. B. /mqtt',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const ValueKey('settings-tls-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('TLS verwenden'),
                  value: _useTls,
                  onChanged: (value) {
                    setState(() {
                      _useTls = value;
                    });
                  },
                ),
                const SizedBox(height: 8),
                TextFormField(
                  key: const ValueKey('settings-username-field'),
                  controller: _usernameController,
                  decoration: const InputDecoration(
                    labelText: 'Benutzername (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('settings-password-field'),
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  decoration: InputDecoration(
                    labelText: 'Passwort (optional)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() {
                          _obscurePassword = !_obscurePassword;
                        });
                      },
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('settings-discovery-field'),
                  controller: _discoveryPrefixController,
                  decoration: const InputDecoration(
                    labelText: 'Discovery-Präfix',
                    hintText: 'Standard: homeassistant',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Darstellung',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 8),
                const Text('Geschwindigkeitsanzeige'),
                const SizedBox(height: 8),
                SegmentedButton<SpeedDisplayMode>(
                  key: const ValueKey('settings-speed-mode-segment'),
                  segments: const [
                    ButtonSegment<SpeedDisplayMode>(
                      value: SpeedDisplayMode.percent,
                      label: Text('Prozent'),
                      icon: Icon(Icons.percent),
                    ),
                    ButtonSegment<SpeedDisplayMode>(
                      value: SpeedDisplayMode.step,
                      label: Text('Fahrstufe'),
                      icon: Icon(Icons.speed),
                    ),
                  ],
                  selected: {_speedDisplayMode},
                  onSelectionChanged: (selection) {
                    if (selection.isNotEmpty) {
                      setState(() {
                        _speedDisplayMode = selection.first;
                      });
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-cancel-button'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          key: const ValueKey('settings-save-button'),
          onPressed: _submit,
          child: const Text('Speichern'),
        ),
      ],
    );
  }
}
