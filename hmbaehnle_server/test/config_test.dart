import 'dart:io';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:hmbaehnle_server/hmbaehnle_server.dart';
import 'package:test/test.dart';

void main() {
  group('ServerConfig', () {
    test('parses complete configuration with defaults and custom speed steps', () {
      const yaml = '''
lenz:
  host: "192.168.0.200"
mqtt:
  host: "127.0.0.1"
locomotives:
  - name: "BR 218"
    address: 3
  - name: "BR 101"
    address: 120
    speed_steps: 28
  - name: "ICE 3"
    address: 42
    speed_steps: 128
''';

      final config = ServerConfig.fromYamlString(yaml);
      expect(config.lenz.host, equals('192.168.0.200'));
      expect(config.lenz.port, equals(5550));
      expect(config.mqtt.host, equals('127.0.0.1'));
      expect(config.mqtt.port, equals(1883));
      expect(config.mqtt.discoveryPrefix, equals('homeassistant'));
      expect(config.mqtt.baseTopic, equals('hmbaehnle'));
      expect(config.mqtt.clientId, equals('hmbaehnle_server'));
      expect(config.mqtt.tls, isFalse);

      expect(config.locomotives, hasLength(3));
      expect(config.locomotives[0].speedSteps, equals(SpeedSteps.steps14));
      expect(config.locomotives[1].speedSteps, equals(SpeedSteps.steps28));
      expect(config.locomotives[2].speedSteps, equals(SpeedSteps.steps128));
    });

    test('allows missing lenz section in demoMode', () {
      const yaml = '''
mqtt:
  host: "localhost"
  port: 8883
  tls: true
  discovery_prefix: "ha"
  base_topic: "bahn"
locomotives:
  - name: "Köf"
    address: 1
''';

      expect(
        () => ServerConfig.fromYamlString(yaml, demoMode: false),
        throwsA(isA<ConfigException>()),
      );

      final demoConfig = ServerConfig.fromYamlString(yaml, demoMode: true);
      expect(demoConfig.mqtt.port, equals(8883));
      expect(demoConfig.mqtt.tls, isTrue);
      expect(demoConfig.mqtt.discoveryPrefix, equals('ha'));
      expect(demoConfig.mqtt.baseTopic, equals('bahn'));
    });

    test('rejects invalid mqtt, duplicate locos, bad speed_steps, missing file', () {
      expect(
        () => ServerConfig.fromYamlString('''
lenz:
  host: "192.168.0.200"
locomotives:
  - name: "A"
    address: 3
'''),
        throwsA(isA<ConfigException>()),
      );

      expect(
        () => ServerConfig.fromYamlString('''
mqtt:
  host: "localhost"
locomotives:
  - name: "A"
    address: 3
  - name: "B"
    address: 3
''', demoMode: true),
        throwsA(isA<ConfigException>()),
      );

      expect(
        () => ServerConfig.fromYamlString('''
mqtt:
  host: "localhost"
locomotives:
  - name: "A"
    address: 3
  - name: "A"
    address: 4
''', demoMode: true),
        throwsA(isA<ConfigException>()),
      );

      expect(
        () => ServerConfig.fromYamlString('''
mqtt:
  host: "localhost"
locomotives:
  - name: "A"
    address: 3
    speed_steps: 64
''', demoMode: true),
        throwsA(isA<ConfigException>()),
      );

      expect(
        () => ServerConfig.fromFile(
          '${Directory.systemTemp.path}/nonexistent_hmbaehnle_${DateTime.now().microsecondsSinceEpoch}.yaml',
        ),
        throwsA(isA<ConfigException>()),
      );
    });
  });
}
