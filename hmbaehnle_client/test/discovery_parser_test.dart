import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/services/discovery_parser.dart';

void main() {
  group('DiscoveryAggregator', () {
    test('parses central layout entities and ignores foreign manufacturers', () {
      final aggregator = DiscoveryAggregator();

      final foreign = aggregator.processMessage(
        'homeassistant/switch/other_device/power/config',
        jsonEncode({
          'name': 'Steckdose',
          'unique_id': 'other_power',
          'command_topic': 'other/set',
          'state_topic': 'other/state',
          'device': {
            'identifiers': ['other_1'],
            'manufacturer': 'OtherVendor',
          },
        }),
      );
      expect(foreign.changed, isFalse);
      expect(aggregator.central.power, isNull);

      final powerRes = aggregator.processMessage(
        'homeassistant/switch/hmbaehnle/power/config',
        jsonEncode({
          'name': 'Gleisspannung',
          'unique_id': 'hmbaehnle_central_power',
          'command_topic': 'hmbaehnle/layout/power/set',
          'state_topic': 'hmbaehnle/layout/power/state',
          'payload_on': 'ON',
          'payload_off': 'OFF',
          'state_on': 'ON',
          'state_off': 'OFF',
          'availability': [
            {
              'topic': 'hmbaehnle/availability',
              'payload_available': 'online',
              'payload_not_available': 'offline',
            }
          ],
          'device': {
            'identifiers': ['hmbaehnle_central'],
            'name': 'HmBaehnle Anlage',
            'manufacturer': 'HmBaehnle',
          },
        }),
      );

      final estopBtnRes = aggregator.processMessage(
        'homeassistant/button/hmbaehnle/emergency_stop/config',
        jsonEncode({
          'name': 'Notaus',
          'unique_id': 'hmbaehnle_central_emergency_stop',
          'command_topic': 'hmbaehnle/layout/emergency_stop/set',
          'payload_press': 'PRESS',
          'device': {
            'identifiers': ['hmbaehnle_central'],
            'manufacturer': 'HmBaehnle',
          },
        }),
      );

      final estopStateRes = aggregator.processMessage(
        'homeassistant/binary_sensor/hmbaehnle/emergency_stop_state/config',
        jsonEncode({
          'name': 'Notaus aktiv',
          'unique_id': 'hmbaehnle_central_emergency_stop_state',
          'state_topic': 'hmbaehnle/layout/emergency_stop/state',
          'payload_on': 'ON',
          'payload_off': 'OFF',
          'device': {
            'identifiers': ['hmbaehnle_central'],
            'manufacturer': 'HmBaehnle',
          },
        }),
      );

      expect(powerRes.changed, isTrue);
      expect(powerRes.newStateTopics, ['hmbaehnle/layout/power/state']);
      expect(estopBtnRes.changed, isTrue);
      expect(estopBtnRes.newStateTopics, isEmpty);
      expect(estopStateRes.changed, isTrue);
      expect(
        estopStateRes.newStateTopics,
        ['hmbaehnle/layout/emergency_stop/state'],
      );

      expect(aggregator.central.power?.commandTopic, 'hmbaehnle/layout/power/set');
      expect(
        aggregator.central.emergencyStop?.commandTopic,
        'hmbaehnle/layout/emergency_stop/set',
      );
      expect(
        aggregator.central.emergencyStopState?.stateTopic,
        'hmbaehnle/layout/emergency_stop/state',
      );
    });

    test('aggregates locomotives in any order and sorts by address', () {
      final aggregator = DiscoveryAggregator();

      // Arrive out of order: loco 42 light first, then loco 3 speed, etc.
      aggregator.processMessage(
        'homeassistant/switch/hmbaehnle/loco_42_light/config',
        jsonEncode({
          'unique_id': 'hmbaehnle_loco_42_light',
          'command_topic': 'hmbaehnle/loco/42/light/set',
          'state_topic': 'hmbaehnle/loco/42/light/state',
          'device': {
            'identifiers': ['hmbaehnle_loco_42'],
            'name': 'ICE 3',
            'manufacturer': 'HmBaehnle',
          },
        }),
      );

      aggregator.processMessage(
        'homeassistant/number/hmbaehnle/loco_42_speed/config',
        jsonEncode({
          'unique_id': 'hmbaehnle_loco_42_speed',
          'command_topic': 'hmbaehnle/loco/42/speed/set',
          'state_topic': 'hmbaehnle/loco/42/speed/state',
          'min': -126,
          'max': 126,
          'device': {
            'identifiers': ['hmbaehnle_loco_42'],
            'name': 'ICE 3',
            'manufacturer': 'HmBaehnle',
          },
        }),
      );

      aggregator.processMessage(
        'homeassistant/number/hmbaehnle/loco_3_speed/config',
        jsonEncode({
          'unique_id': 'hmbaehnle_loco_3_speed',
          'command_topic': 'hmbaehnle/loco/3/speed/set',
          'state_topic': 'hmbaehnle/loco/3/speed/state',
          'min': -14,
          'max': 14,
          'device': {
            'identifiers': ['hmbaehnle_loco_3'],
            'name': 'BR 218',
            'manufacturer': 'HmBaehnle',
          },
        }),
      );

      aggregator.processMessage(
        'homeassistant/select/hmbaehnle/loco_3_direction/config',
        jsonEncode({
          'unique_id': 'hmbaehnle_loco_3_direction',
          'command_topic': 'hmbaehnle/loco/3/direction/set',
          'state_topic': 'hmbaehnle/loco/3/direction/state',
          'options': ['forward', 'reverse'],
          'device': {
            'identifiers': ['hmbaehnle_loco_3'],
            'name': 'BR 218',
            'manufacturer': 'HmBaehnle',
          },
        }),
      );

      final locos = aggregator.locomotives;
      expect(locos.length, 2);
      expect(locos[0].address, 3);
      expect(locos[0].name, 'BR 218');
      expect(locos[0].maxStep, 14);
      expect(locos[0].direction?.commandTopic, 'hmbaehnle/loco/3/direction/set');

      expect(locos[1].address, 42);
      expect(locos[1].name, 'ICE 3');
      expect(locos[1].minStep, -126);
      expect(locos[1].maxStep, 126);
      expect(locos[1].light?.commandTopic, 'hmbaehnle/loco/42/light/set');
    });

    test('ignores empty and malformed payloads safely', () {
      final aggregator = DiscoveryAggregator();

      expect(
        aggregator.processMessage('homeassistant/switch/hmbaehnle/power/config', '').changed,
        isFalse,
      );
      expect(
        aggregator.processMessage('homeassistant/switch/hmbaehnle/power/config', '{bad').changed,
        isFalse,
      );
    });

    test('removes loco entities and locomotive on empty config payloads', () {
      final aggregator = DiscoveryAggregator();

      aggregator.processMessage(
        'homeassistant/number/hmbaehnle/loco_3_speed/config',
        jsonEncode({
          'unique_id': 'hmbaehnle_loco_3_speed',
          'command_topic': 'hmbaehnle/loco/3/speed/set',
          'state_topic': 'hmbaehnle/loco/3/speed/state',
          'min': -14,
          'max': 14,
          'device': {
            'identifiers': ['hmbaehnle_loco_3'],
            'name': 'BR 218',
            'manufacturer': 'HmBaehnle',
          },
        }),
      );
      aggregator.processMessage(
        'homeassistant/switch/hmbaehnle/loco_3_light/config',
        jsonEncode({
          'unique_id': 'hmbaehnle_loco_3_light',
          'command_topic': 'hmbaehnle/loco/3/light/set',
          'state_topic': 'hmbaehnle/loco/3/light/state',
          'device': {
            'identifiers': ['hmbaehnle_loco_3'],
            'name': 'BR 218',
            'manufacturer': 'HmBaehnle',
          },
        }),
      );
      expect(aggregator.locomotives, hasLength(1));

      final removeSpeed = aggregator.processMessage(
        'homeassistant/number/hmbaehnle/loco_3_speed/config',
        '',
      );
      expect(removeSpeed.changed, isTrue);
      expect(removeSpeed.removedStateTopics, ['hmbaehnle/loco/3/speed/state']);
      expect(removeSpeed.removedLocoAddresses, isEmpty);
      expect(aggregator.locomotives, hasLength(1));
      expect(aggregator.locomotives.single.speed, isNull);
      expect(aggregator.locomotives.single.light, isNotNull);

      final removeLight = aggregator.processMessage(
        'homeassistant/switch/hmbaehnle/loco_3_light/config',
        '   ',
      );
      expect(removeLight.changed, isTrue);
      expect(removeLight.removedStateTopics, ['hmbaehnle/loco/3/light/state']);
      expect(removeLight.removedLocoAddresses, [3]);
      expect(aggregator.locomotives, isEmpty);
    });
  });
}
