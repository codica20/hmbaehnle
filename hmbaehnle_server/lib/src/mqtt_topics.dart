/// Generates operative and Home Assistant discovery MQTT topics.
class MqttTopics {
  MqttTopics({
    String baseTopic = 'hmbaehnle',
    String discoveryPrefix = 'homeassistant',
  })  : baseTopic = _trimSlashes(baseTopic),
        discoveryPrefix = _trimSlashes(discoveryPrefix);

  final String baseTopic;
  final String discoveryPrefix;

  static String _trimSlashes(String value) {
    return value.trim().replaceAll(RegExp(r'^/+|/+$'), '');
  }

  String get availability => '$baseTopic/availability';

  String get layoutPowerState => '$baseTopic/layout/power/state';
  String get layoutPowerSet => '$baseTopic/layout/power/set';

  String get layoutEmergencyStopState =>
      '$baseTopic/layout/emergency_stop/state';
  String get layoutEmergencyStopSet => '$baseTopic/layout/emergency_stop/set';

  String locoSpeedState(int address) => '$baseTopic/loco/$address/speed/state';
  String locoSpeedSet(int address) => '$baseTopic/loco/$address/speed/set';

  String locoDirectionState(int address) =>
      '$baseTopic/loco/$address/direction/state';
  String locoDirectionSet(int address) =>
      '$baseTopic/loco/$address/direction/set';

  String locoLightState(int address) => '$baseTopic/loco/$address/light/state';
  String locoLightSet(int address) => '$baseTopic/loco/$address/light/set';

  String discoveryConfig(String component, String nodeId, String objectId) =>
      '$discoveryPrefix/$component/$nodeId/$objectId/config';
}
