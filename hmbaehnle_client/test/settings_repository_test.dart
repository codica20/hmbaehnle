import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/client_settings.dart';
import 'package:hmbaehnle_client/src/services/settings_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('loads default settings when preferences are empty', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = SharedPreferencesSettingsRepository();

    final loaded = await repo.load();

    expect(loaded.host, isEmpty);
    expect(loaded.port, isNull);
    expect(loaded.transportType, MqttTransportType.tcp);
    expect(loaded.webSocketPath, isNull);
    expect(loaded.useTls, isFalse);
    expect(loaded.username, isNull);
    expect(loaded.password, isNull);
    expect(loaded.discoveryPrefix, 'homeassistant');
    expect(loaded.speedDisplayMode, SpeedDisplayMode.percent);
  });

  test('persists and restores all settings including optional fields', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = SharedPreferencesSettingsRepository();

    const saved = ClientSettings(
      host: '192.168.178.50',
      port: 9443,
      transportType: MqttTransportType.webSocket,
      webSocketPath: '/mqtt',
      useTls: true,
      username: 'lokfuehrer',
      password: 'geheim',
      discoveryPrefix: 'ha_custom',
      speedDisplayMode: SpeedDisplayMode.step,
    );

    await repo.save(saved);
    final loaded = await repo.load();

    expect(loaded, saved);
  });

  test('clears optional fields when overwritten with null/empty', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = SharedPreferencesSettingsRepository();

    await repo.save(
      const ClientSettings(
        host: 'localhost',
        port: 1884,
        username: 'user',
        password: 'pw',
      ),
    );
    await repo.save(const ClientSettings(host: 'localhost'));

    final loaded = await repo.load();
    expect(loaded.port, isNull);
    expect(loaded.username, isNull);
    expect(loaded.password, isNull);
  });
}
