import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/client_settings.dart';
import 'package:hmbaehnle_client/src/services/speed_converter.dart';

void main() {
  group('ClientSettings', () {
    test('provides protocol-specific default ports', () {
      const tcp = ClientSettings(host: 'localhost');
      expect(tcp.effectivePort, 1883);

      const ws = ClientSettings(
        host: 'localhost',
        transportType: MqttTransportType.webSocket,
      );
      expect(ws.effectivePort, 9001);

      const custom = ClientSettings(
        host: 'localhost',
        port: 8883,
        transportType: MqttTransportType.tcp,
      );
      expect(custom.effectivePort, 8883);
    });

    test('normalizes discovery prefix and websocket path', () {
      const settings = ClientSettings(
        host: '192.168.0.10',
        webSocketPath: 'mqtt',
        discoveryPrefix: ' /custom_prefix/ ',
      );

      expect(settings.effectiveWebSocketPath, '/mqtt');
      expect(settings.effectiveDiscoveryPrefix, 'custom_prefix');
      expect(settings.hasValidBrokerHost, isTrue);
    });

    test('detects whether broker connection parameters changed', () {
      const a = ClientSettings(
        host: 'broker.local',
        speedDisplayMode: SpeedDisplayMode.percent,
      );
      const b = ClientSettings(
        host: 'broker.local',
        speedDisplayMode: SpeedDisplayMode.step,
      );
      const c = ClientSettings(
        host: 'other.local',
        speedDisplayMode: SpeedDisplayMode.percent,
      );

      expect(a.hasSameBrokerConnection(b), isTrue);
      expect(a.hasSameBrokerConnection(c), isFalse);
    });
  });

  group('SpeedConverter', () {
    test('converts speed steps to rounded percent for 14, 28 and 126 steps', () {
      expect(SpeedConverter.toPercent(0, 14), 0);
      expect(SpeedConverter.toPercent(7, 14), 50);
      expect(SpeedConverter.toPercent(-7, 14), -50);
      expect(SpeedConverter.toPercent(14, 14), 100);
      expect(SpeedConverter.toPercent(-14, 14), -100);

      expect(SpeedConverter.toPercent(14, 28), 50);
      expect(SpeedConverter.toPercent(-5, 14), -36);
      expect(SpeedConverter.toPercent(63, 126), 50);
      expect(SpeedConverter.toPercent(-126, 126), -100);
      expect(SpeedConverter.toPercent(5, 0), 0);
    });

    test('formats main display strings in percent and step modes', () {
      expect(
        SpeedConverter.formatMainDisplay(0, 14, SpeedDisplayMode.percent),
        'Halt (0 %)',
      );
      expect(
        SpeedConverter.formatMainDisplay(7, 14, SpeedDisplayMode.percent),
        'Vorwärts 50 %',
      );
      expect(
        SpeedConverter.formatMainDisplay(-7, 14, SpeedDisplayMode.percent),
        'Rückwärts 50 %',
      );

      expect(
        SpeedConverter.formatMainDisplay(0, 14, SpeedDisplayMode.step),
        '0 / 14',
      );
      expect(
        SpeedConverter.formatMainDisplay(7, 14, SpeedDisplayMode.step),
        '+7 / 14',
      );
      expect(
        SpeedConverter.formatMainDisplay(-7, 14, SpeedDisplayMode.step),
        '-7 / 14',
      );
    });
  });
}
