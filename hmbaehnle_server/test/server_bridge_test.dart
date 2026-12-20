import 'dart:async';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:hmbaehnle_server/hmbaehnle_server.dart';
import 'package:test/test.dart';

class _PublishedMessage {
  const _PublishedMessage(this.topic, this.payload, this.retain);

  final String topic;
  final String payload;
  final bool retain;
}

class _FakeMqttGateway implements MqttGateway {
  final StreamController<MqttIncomingMessage> _messages =
      StreamController<MqttIncomingMessage>.broadcast();
  final StreamController<void> _reconnected =
      StreamController<void>.broadcast();

  final List<_PublishedMessage> published = <_PublishedMessage>[];
  final Set<String> subscriptions = <String>{};
  final List<String> unsubscribed = <String>[];
  void Function(String topic)? onSubscribe;

  bool _connected = false;

  @override
  bool get isConnected => _connected;

  @override
  Stream<MqttIncomingMessage> get messages => _messages.stream;

  @override
  Stream<void> get onReconnected => _reconnected.stream;

  @override
  Future<void> connect() async {
    _connected = true;
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
  }

  @override
  void publish(String topic, String payload, {bool retain = false}) {
    published.add(_PublishedMessage(topic, payload, retain));
  }

  @override
  void subscribe(String topic) {
    subscriptions.add(topic);
    onSubscribe?.call(topic);
  }

  @override
  void unsubscribe(String topic) {
    unsubscribed.add(topic);
    subscriptions.remove(topic);
  }

  void simulateIncoming(String topic, String payload, {bool retain = false}) {
    _messages.add(
      MqttIncomingMessage(topic: topic, payload: payload, retain: retain),
    );
  }

  Future<void> dispose() async {
    await _messages.close();
    await _reconnected.close();
  }
}

void main() {
  group('ServerBridge', () {
    late ServerConfig config;
    late DemoLenzCentral central;
    late _FakeMqttGateway mqtt;
    late ServerBridge bridge;

    setUp(() async {
      config = const ServerConfig(
        lenz: LenzConfig(host: 'demo'),
        mqtt: MqttConfig(host: '127.0.0.1'),
        locomotives: [
          LocoConfig(name: 'BR 218', address: 3, speedSteps: SpeedSteps.steps14),
          LocoConfig(name: 'ICE 3', address: 42, speedSteps: SpeedSteps.steps128),
        ],
      );
      central = DemoLenzCentral(locomotives: config.locomotives);
      mqtt = _FakeMqttGateway();
      bridge = ServerBridge(config: config, central: central, mqtt: mqtt);
      await bridge.start();
    });

    tearDown(() async {
      await bridge.stop();
      await mqtt.dispose();
      await central.dispose();
    });

    test('publishes availability online, retained discovery, and retained initial states', () {
      final online = mqtt.published.where((m) => m.topic == 'hmbaehnle/availability');
      expect(online.single.payload, equals('online'));
      expect(online.single.retain, isTrue);

      final discovery = mqtt.published.where((m) => m.topic.endsWith('/config'));
      expect(discovery, hasLength(9));
      expect(discovery.every((m) => m.retain), isTrue);

      final states = mqtt.published.where((m) => m.topic.endsWith('/state')).toList();
      expect(states, hasLength(8)); // 2 layout + 3*2 locos
      expect(states.every((m) => m.retain), isTrue);

      expect(mqtt.subscriptions, containsAll([
        'hmbaehnle/layout/power/set',
        'hmbaehnle/layout/emergency_stop/set',
        'hmbaehnle/loco/3/speed/set',
        'hmbaehnle/loco/3/direction/set',
        'hmbaehnle/loco/3/light/set',
        'hmbaehnle/loco/42/speed/set',
        'hmbaehnle/loco/42/direction/set',
        'hmbaehnle/loco/42/light/set',
      ]));
    });

    test('handles speed clamping, negative speed, zero preserving direction, and direction flip', () async {
      mqtt.published.clear();

      // Forward speed 7
      mqtt.simulateIncoming('hmbaehnle/loco/3/speed/set', '7');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/3/speed/state').last.payload,
        equals('7'),
      );
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/3/speed/state').last.retain,
        isTrue,
      );

      // Reverse speed clamped from -99 to -14
      mqtt.simulateIncoming('hmbaehnle/loco/3/speed/set', '-99');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/3/speed/state').last.payload,
        equals('-14'),
      );
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/3/direction/state').last.payload,
        equals('reverse'),
      );

      // Stop (0) keeps 'reverse' direction
      mqtt.simulateIncoming('hmbaehnle/loco/3/speed/set', '0');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/3/speed/state').last.payload,
        equals('0'),
      );
      expect(central.cachedLocoState(3)?.direction, equals(LocoDirection.reverse));

      // Flip light direction at standstill (speed == 0)
      mqtt.simulateIncoming('hmbaehnle/loco/3/direction/set', 'forward');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/3/direction/state').last.payload,
        equals('forward'),
      );
      expect(central.cachedLocoState(3)?.speedStep, equals(0));

      // Flip direction while moving (+5 -> reverse => -5)
      mqtt.simulateIncoming('hmbaehnle/loco/3/speed/set', '5');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      mqtt.simulateIncoming('hmbaehnle/loco/3/direction/set', 'reverse');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/3/speed/state').last.payload,
        equals('-5'),
      );
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/3/direction/state').last.payload,
        equals('reverse'),
      );
    });

    test('handles light, power, and emergency stop commands and clears estop on drive', () async {
      mqtt.published.clear();

      mqtt.simulateIncoming('hmbaehnle/loco/42/light/set', 'ON');
      mqtt.simulateIncoming('hmbaehnle/loco/42/speed/set', '50');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(central.cachedLocoState(42)?.lightOn, isTrue);
      expect(central.cachedLocoState(42)?.speedStep, equals(50));

      // Emergency stop: halts loco 42, keeps light ON, sets emergency_stop/state ON
      mqtt.simulateIncoming('hmbaehnle/layout/emergency_stop/set', 'PRESS');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final estopMsg = mqtt.published
          .where((m) => m.topic == 'hmbaehnle/layout/emergency_stop/state')
          .last;
      expect(estopMsg.payload, equals('ON'));
      expect(estopMsg.retain, isTrue);
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/loco/42/speed/state').last.payload,
        equals('0'),
      );
      expect(central.cachedLocoState(42)?.lightOn, isTrue);

      // Driving again clears emergency stop
      mqtt.simulateIncoming('hmbaehnle/loco/42/speed/set', '10');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        mqtt.published.where((m) => m.topic == 'hmbaehnle/layout/emergency_stop/state').last.payload,
        equals('OFF'),
      );

      // Power OFF / ON
      mqtt.simulateIncoming('hmbaehnle/layout/power/set', 'OFF');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final powerMsg = mqtt.published
          .where((m) => m.topic == 'hmbaehnle/layout/power/state')
          .last;
      expect(powerMsg.payload, equals('OFF'));
      expect(powerMsg.retain, isTrue);

      // Clean stop publishes offline availability
      await bridge.stop();
      final lastAvail = mqtt.published.where((m) => m.topic == 'hmbaehnle/availability').last;
      expect(lastAvail.payload, equals('offline'));
      expect(lastAvail.retain, isTrue);
    });
  });

  group('ServerBridge stale retained topic cleanup', () {
    test('clears stale retained loco discovery and state topics on start', () async {
      const config = ServerConfig(
        lenz: LenzConfig(host: 'demo'),
        mqtt: MqttConfig(host: '127.0.0.1'),
        locomotives: [
          LocoConfig(name: 'BR 218', address: 3, speedSteps: SpeedSteps.steps14),
        ],
      );
      final central = DemoLenzCentral(locomotives: config.locomotives);
      final mqtt = _FakeMqttGateway();
      mqtt.onSubscribe = (topic) {
        if (topic == 'homeassistant/+/hmbaehnle/+/config') {
          // Existing configured central & loco 3 (must be kept)
          mqtt.simulateIncoming(
            'homeassistant/switch/hmbaehnle/power/config',
            '{"unique_id":"hmbaehnle_central_power"}',
            retain: true,
          );
          mqtt.simulateIncoming(
            'homeassistant/number/hmbaehnle/loco_3_speed/config',
            '{"unique_id":"hmbaehnle_loco_3_speed"}',
            retain: true,
          );
          // Removed loco 99 (must be cleared)
          mqtt.simulateIncoming(
            'homeassistant/number/hmbaehnle/loco_99_speed/config',
            '{"unique_id":"hmbaehnle_loco_99_speed"}',
            retain: true,
          );
          mqtt.simulateIncoming(
            'homeassistant/select/hmbaehnle/loco_99_direction/config',
            '{"unique_id":"hmbaehnle_loco_99_direction"}',
            retain: true,
          );
          // Non-retained message must NOT trigger deletion
          mqtt.simulateIncoming(
            'homeassistant/number/hmbaehnle/loco_77_speed/config',
            '{"unique_id":"hmbaehnle_loco_77_speed"}',
            retain: false,
          );
        } else if (topic == 'hmbaehnle/loco/+/+/state') {
          mqtt.simulateIncoming(
            'hmbaehnle/loco/3/speed/state',
            '0',
            retain: true,
          );
          mqtt.simulateIncoming(
            'hmbaehnle/loco/99/speed/state',
            '5',
            retain: true,
          );
          mqtt.simulateIncoming(
            'hmbaehnle/loco/99/light/state',
            'ON',
            retain: true,
          );
          mqtt.simulateIncoming(
            'hmbaehnle/loco/77/speed/state',
            '2',
            retain: false,
          );
        }
      };

      final bridge = ServerBridge(
        config: config,
        central: central,
        mqtt: mqtt,
        staleCleanupIdleTimeout: const Duration(milliseconds: 20),
        staleCleanupMaxWait: const Duration(milliseconds: 200),
      );
      await bridge.start();
      addTearDown(() async {
        await bridge.stop();
        await mqtt.dispose();
        await central.dispose();
      });

      expect(
        mqtt.unsubscribed,
        containsAll([
          'homeassistant/+/hmbaehnle/+/config',
          'hmbaehnle/loco/+/+/state',
        ]),
      );

      final cleared = mqtt.published
          .where((m) => m.payload.isEmpty && m.retain)
          .map((m) => m.topic)
          .toSet();
      expect(
        cleared,
        equals({
          'homeassistant/number/hmbaehnle/loco_99_speed/config',
          'homeassistant/select/hmbaehnle/loco_99_direction/config',
          'hmbaehnle/loco/99/speed/state',
          'hmbaehnle/loco/99/light/state',
        }),
      );

      // Configured loco 3 and central power must NOT be cleared
      expect(
        cleared,
        isNot(contains('homeassistant/switch/hmbaehnle/power/config')),
      );
      expect(
        cleared,
        isNot(contains('homeassistant/number/hmbaehnle/loco_3_speed/config')),
      );
      expect(
        cleared,
        isNot(contains('hmbaehnle/loco/3/speed/state')),
      );
    });
  });
}
