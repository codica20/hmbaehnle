import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:hmbaehnle_server/hmbaehnle_server.dart';
import 'package:test/test.dart';

void main() {
  group('HaDiscoveryBuilder', () {
    test('builds discovery messages for central and locos with custom prefixes', () {
      final topics = MqttTopics(
        baseTopic: 'bahn',
        discoveryPrefix: 'ha_custom',
      );
      final builder = HaDiscoveryBuilder(topics);

      final messages = builder.buildAll(const [
        LocoConfig(name: 'BR 218', address: 3, speedSteps: SpeedSteps.steps14),
        LocoConfig(name: 'ICE 3', address: 42, speedSteps: SpeedSteps.steps128),
      ]);

      // 3 central entities + 3 entities per loco = 9 total
      expect(messages, hasLength(9));

      final byTopic = {for (final m in messages) m.topic: m.payload};

      final power = byTopic['ha_custom/switch/hmbaehnle/power/config']!;
      expect(power['command_topic'], equals('bahn/layout/power/set'));
      expect(power['state_topic'], equals('bahn/layout/power/state'));
      expect(
        (power['device'] as Map<String, Object?>)['manufacturer'],
        equals('HmBaehnle'),
      );

      final estop =
          byTopic['ha_custom/button/hmbaehnle/emergency_stop/config']!;
      expect(estop['payload_press'], equals('PRESS'));

      final loco3Speed =
          byTopic['ha_custom/number/hmbaehnle_loco_3/speed/config']!;
      expect(loco3Speed['min'], equals(-14));
      expect(loco3Speed['max'], equals(14));
      expect(loco3Speed['step'], equals(1));
      expect(
        (loco3Speed['device'] as Map<String, Object?>)['via_device'],
        equals('hmbaehnle_central'),
      );

      final iceSpeed =
          byTopic['ha_custom/number/hmbaehnle_loco_42/speed/config']!;
      expect(iceSpeed['min'], equals(-126));
      expect(iceSpeed['max'], equals(126));

      final iceDir =
          byTopic['ha_custom/select/hmbaehnle_loco_42/direction/config']!;
      expect(iceDir['options'], equals(['forward', 'reverse']));
    });
  });
}
