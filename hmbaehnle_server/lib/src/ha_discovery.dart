import 'dart:convert';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';

import 'config.dart';
import 'mqtt_topics.dart';

/// A single Home Assistant MQTT Discovery message to publish retained.
class DiscoveryMessage {
  const DiscoveryMessage({
    required this.topic,
    required this.payload,
  });

  final String topic;
  final Map<String, Object?> payload;

  String toJsonString() => jsonEncode(payload);
}

/// Builds Home Assistant MQTT Discovery payloads for the central and all locos.
class HaDiscoveryBuilder {
  const HaDiscoveryBuilder(this.topics);

  final MqttTopics topics;

  static const String manufacturer = 'HmBaehnle';
  static const String centralDeviceId = 'hmbaehnle_central';
  static const String centralNodeId = 'hmbaehnle';

  static String locoDeviceId(int address) => 'hmbaehnle_loco_$address';

  List<Map<String, String>> _availabilityList() => [
        {
          'topic': topics.availability,
          'payload_available': 'online',
          'payload_not_available': 'offline',
        },
      ];

  Map<String, Object?> _centralDevice() => {
        'identifiers': [centralDeviceId],
        'name': 'HmBaehnle Anlage',
        'manufacturer': manufacturer,
        'model': 'Lenz LZV200 Zentrale',
      };

  Map<String, Object?> _locoDevice(LocoConfig loco) {
    final stepLabel =
        loco.speedSteps == SpeedSteps.steps128 ? 128 : loco.speedSteps.maxStep;
    return {
      'identifiers': [locoDeviceId(loco.address)],
      'name': loco.name,
      'manufacturer': manufacturer,
      'model': 'DCC Lokomotive ($stepLabel Fahrstufen)',
      'via_device': centralDeviceId,
    };
  }

  /// Generates all discovery messages for the layout and configured [locomotives].
  List<DiscoveryMessage> buildAll(List<LocoConfig> locomotives) {
    return [
      ...buildCentral(),
      for (final loco in locomotives) ...buildLocomotive(loco),
    ];
  }

  /// Generates discovery messages for the central layout device.
  List<DiscoveryMessage> buildCentral() {
    final availability = _availabilityList();
    final device = _centralDevice();

    return [
      DiscoveryMessage(
        topic: topics.discoveryConfig('switch', centralNodeId, 'power'),
        payload: {
          'name': 'Gleisspannung',
          'unique_id': '${centralDeviceId}_power',
          'default_entity_id': 'switch.hmbaehnle_power',
          'command_topic': topics.layoutPowerSet,
          'state_topic': topics.layoutPowerState,
          'payload_on': 'ON',
          'payload_off': 'OFF',
          'state_on': 'ON',
          'state_off': 'OFF',
          'icon': 'mdi:power',
          'availability': availability,
          'device': device,
        },
      ),
      DiscoveryMessage(
        topic: topics.discoveryConfig('button', centralNodeId, 'emergency_stop'),
        payload: {
          'name': 'Notaus',
          'unique_id': '${centralDeviceId}_emergency_stop',
          'default_entity_id': 'button.hmbaehnle_emergency_stop',
          'command_topic': topics.layoutEmergencyStopSet,
          'payload_press': 'PRESS',
          'icon': 'mdi:alert-octagon',
          'availability': availability,
          'device': device,
        },
      ),
      DiscoveryMessage(
        topic: topics.discoveryConfig(
          'binary_sensor',
          centralNodeId,
          'emergency_stop_state',
        ),
        payload: {
          'name': 'Notaus aktiv',
          'unique_id': '${centralDeviceId}_emergency_stop_state',
          'default_entity_id': 'binary_sensor.hmbaehnle_emergency_stop_state',
          'state_topic': topics.layoutEmergencyStopState,
          'payload_on': 'ON',
          'payload_off': 'OFF',
          'device_class': 'problem',
          'availability': availability,
          'device': device,
        },
      ),
    ];
  }

  /// Generates discovery messages for a single configured locomotive.
  List<DiscoveryMessage> buildLocomotive(LocoConfig loco) {
    final addr = loco.address;
    final nodeId = locoDeviceId(addr);
    final maxStep = loco.speedSteps.maxStep;
    final availability = _availabilityList();
    final device = _locoDevice(loco);

    return [
      DiscoveryMessage(
        topic: topics.discoveryConfig('number', centralNodeId, 'loco_${addr}_speed'),
        payload: {
          'name': 'Fahrstufe',
          'unique_id': '${nodeId}_speed',
          'default_entity_id': 'number.${nodeId}_speed',
          'command_topic': topics.locoSpeedSet(addr),
          'state_topic': topics.locoSpeedState(addr),
          'min': -maxStep,
          'max': maxStep,
          'step': 1,
          'mode': 'slider',
          'icon': 'mdi:train',
          'availability': availability,
          'device': device,
        },
      ),
      DiscoveryMessage(
        topic: topics.discoveryConfig('select', centralNodeId, 'loco_${addr}_direction'),
        payload: {
          'name': 'Richtung',
          'unique_id': '${nodeId}_direction',
          'default_entity_id': 'select.${nodeId}_direction',
          'command_topic': topics.locoDirectionSet(addr),
          'state_topic': topics.locoDirectionState(addr),
          'options': ['forward', 'reverse'],
          'icon': 'mdi:swap-horizontal',
          'availability': availability,
          'device': device,
        },
      ),
      DiscoveryMessage(
        topic: topics.discoveryConfig('switch', centralNodeId, 'loco_${addr}_light'),
        payload: {
          'name': 'Licht (F0)',
          'unique_id': '${nodeId}_light',
          'default_entity_id': 'switch.${nodeId}_light',
          'command_topic': topics.locoLightSet(addr),
          'state_topic': topics.locoLightState(addr),
          'payload_on': 'ON',
          'payload_off': 'OFF',
          'state_on': 'ON',
          'state_off': 'OFF',
          'icon': 'mdi:lightbulb',
          'availability': availability,
          'device': device,
        },
      ),
    ];
  }
}
