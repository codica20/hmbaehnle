import 'package:shared_preferences/shared_preferences.dart';

import '../models/client_settings.dart';

/// Persistence contract for [ClientSettings].
abstract interface class SettingsRepository {
  Future<ClientSettings> load();

  Future<void> save(ClientSettings settings);
}

/// [SettingsRepository] backed by `shared_preferences`.
class SharedPreferencesSettingsRepository implements SettingsRepository {
  SharedPreferencesSettingsRepository({Future<SharedPreferences>? prefs})
      : _prefsFuture = prefs;

  static const String _keyHost = 'mqtt.host';
  static const String _keyPort = 'mqtt.port';
  static const String _keyTransportType = 'mqtt.transportType';
  static const String _keyWebSocketPath = 'mqtt.webSocketPath';
  static const String _keyUseTls = 'mqtt.useTls';
  static const String _keyUsername = 'mqtt.username';
  static const String _keyPassword = 'mqtt.password';
  static const String _keyDiscoveryPrefix = 'mqtt.discoveryPrefix';
  static const String _keySpeedDisplayMode = 'ui.speedDisplayMode';

  final Future<SharedPreferences>? _prefsFuture;

  Future<SharedPreferences> get _prefs =>
      _prefsFuture ?? SharedPreferences.getInstance();

  @override
  Future<ClientSettings> load() async {
    final prefs = await _prefs;
    final transportRaw = prefs.getString(_keyTransportType);
    final transportType = transportRaw == MqttTransportType.webSocket.name
        ? MqttTransportType.webSocket
        : MqttTransportType.tcp;

    final modeRaw = prefs.getString(_keySpeedDisplayMode);
    final speedDisplayMode = modeRaw == SpeedDisplayMode.step.name
        ? SpeedDisplayMode.step
        : SpeedDisplayMode.percent;

    final rawDiscovery = prefs.getString(_keyDiscoveryPrefix)?.trim();

    return ClientSettings(
      host: prefs.getString(_keyHost) ?? '',
      port: prefs.getInt(_keyPort),
      transportType: transportType,
      webSocketPath: _nonEmptyOrNull(prefs.getString(_keyWebSocketPath)),
      useTls: prefs.getBool(_keyUseTls) ?? false,
      username: _nonEmptyOrNull(prefs.getString(_keyUsername)),
      password: _nonEmptyOrNull(prefs.getString(_keyPassword)),
      discoveryPrefix: (rawDiscovery == null || rawDiscovery.isEmpty)
          ? ClientSettings.defaultDiscoveryPrefix
          : rawDiscovery,
      speedDisplayMode: speedDisplayMode,
    );
  }

  @override
  Future<void> save(ClientSettings settings) async {
    final prefs = await _prefs;
    await prefs.setString(_keyHost, settings.host.trim());

    if (settings.port != null) {
      await prefs.setInt(_keyPort, settings.port!);
    } else {
      await prefs.remove(_keyPort);
    }

    await prefs.setString(_keyTransportType, settings.transportType.name);

    await _setOptionalString(prefs, _keyWebSocketPath, settings.webSocketPath);
    await prefs.setBool(_keyUseTls, settings.useTls);
    await _setOptionalString(prefs, _keyUsername, settings.username);
    await _setOptionalString(prefs, _keyPassword, settings.password);
    await prefs.setString(
      _keyDiscoveryPrefix,
      settings.effectiveDiscoveryPrefix,
    );
    await prefs.setString(_keySpeedDisplayMode, settings.speedDisplayMode.name);
  }

  static String? _nonEmptyOrNull(String? value) {
    if (value == null || value.isEmpty) {
      return null;
    }
    return value;
  }

  static Future<void> _setOptionalString(
    SharedPreferences prefs,
    String key,
    String? value,
  ) async {
    if (value == null || value.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }
}
