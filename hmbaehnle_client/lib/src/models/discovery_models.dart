/// Availability configuration extracted from a Home Assistant Discovery payload.
class AvailabilityConfig {
  const AvailabilityConfig({
    this.topic = 'hmbaehnle/availability',
    this.payloadAvailable = 'online',
    this.payloadNotAvailable = 'offline',
  });

  final String topic;
  final String payloadAvailable;
  final String payloadNotAvailable;
}

/// Discovery metadata for a Home Assistant `switch` entity.
class SwitchEntityConfig {
  const SwitchEntityConfig({
    required this.name,
    required this.uniqueId,
    required this.commandTopic,
    required this.stateTopic,
    this.payloadOn = 'ON',
    this.payloadOff = 'OFF',
    this.stateOn = 'ON',
    this.stateOff = 'OFF',
    this.availability,
  });

  final String name;
  final String uniqueId;
  final String commandTopic;
  final String stateTopic;
  final String payloadOn;
  final String payloadOff;
  final String stateOn;
  final String stateOff;
  final AvailabilityConfig? availability;
}

/// Discovery metadata for a Home Assistant `button` entity.
class ButtonEntityConfig {
  const ButtonEntityConfig({
    required this.name,
    required this.uniqueId,
    required this.commandTopic,
    this.payloadPress = 'PRESS',
    this.availability,
  });

  final String name;
  final String uniqueId;
  final String commandTopic;
  final String payloadPress;
  final AvailabilityConfig? availability;
}

/// Discovery metadata for a Home Assistant `binary_sensor` entity.
class BinarySensorEntityConfig {
  const BinarySensorEntityConfig({
    required this.name,
    required this.uniqueId,
    required this.stateTopic,
    this.payloadOn = 'ON',
    this.payloadOff = 'OFF',
    this.availability,
  });

  final String name;
  final String uniqueId;
  final String stateTopic;
  final String payloadOn;
  final String payloadOff;
  final AvailabilityConfig? availability;
}

/// Discovery metadata for a Home Assistant `number` entity.
class NumberEntityConfig {
  const NumberEntityConfig({
    required this.name,
    required this.uniqueId,
    required this.commandTopic,
    required this.stateTopic,
    this.min = -14,
    this.max = 14,
    this.step = 1,
    this.availability,
  });

  final String name;
  final String uniqueId;
  final String commandTopic;
  final String stateTopic;
  final int min;
  final int max;
  final int step;
  final AvailabilityConfig? availability;
}

/// Discovery metadata for a Home Assistant `select` entity.
class SelectEntityConfig {
  const SelectEntityConfig({
    required this.name,
    required this.uniqueId,
    required this.commandTopic,
    required this.stateTopic,
    this.options = const ['forward', 'reverse'],
    this.availability,
  });

  final String name;
  final String uniqueId;
  final String commandTopic;
  final String stateTopic;
  final List<String> options;
  final AvailabilityConfig? availability;
}

/// Aggregated discovery metadata for the central layout device (`hmbaehnle_central`).
class CentralDeviceConfig {
  const CentralDeviceConfig({
    this.power,
    this.emergencyStop,
    this.emergencyStopState,
  });

  final SwitchEntityConfig? power;
  final ButtonEntityConfig? emergencyStop;
  final BinarySensorEntityConfig? emergencyStopState;

  AvailabilityConfig get effectiveAvailability =>
      power?.availability ??
      emergencyStop?.availability ??
      emergencyStopState?.availability ??
      const AvailabilityConfig();

  String get availabilityTopic => effectiveAvailability.topic;

  Iterable<String> get stateTopics => [
        if (power != null && power!.stateTopic.isNotEmpty) power!.stateTopic,
        if (emergencyStopState != null &&
            emergencyStopState!.stateTopic.isNotEmpty)
          emergencyStopState!.stateTopic,
      ];

  CentralDeviceConfig copyWith({
    SwitchEntityConfig? power,
    bool clearPower = false,
    ButtonEntityConfig? emergencyStop,
    bool clearEmergencyStop = false,
    BinarySensorEntityConfig? emergencyStopState,
    bool clearEmergencyStopState = false,
  }) {
    return CentralDeviceConfig(
      power: clearPower ? null : (power ?? this.power),
      emergencyStop: clearEmergencyStop
          ? null
          : (emergencyStop ?? this.emergencyStop),
      emergencyStopState: clearEmergencyStopState
          ? null
          : (emergencyStopState ?? this.emergencyStopState),
    );
  }
}

/// Aggregated discovery metadata for a locomotive device (`hmbaehnle_loco_<address>`).
class LocomotiveConfig {
  const LocomotiveConfig({
    required this.address,
    required this.name,
    this.speed,
    this.direction,
    this.light,
  });

  final int address;
  final String name;
  final NumberEntityConfig? speed;
  final SelectEntityConfig? direction;
  final SwitchEntityConfig? light;

  int get minStep => speed?.min ?? -14;
  int get maxStep => speed?.max ?? 14;

  Iterable<String> get stateTopics => [
        if (speed != null && speed!.stateTopic.isNotEmpty) speed!.stateTopic,
        if (direction != null && direction!.stateTopic.isNotEmpty)
          direction!.stateTopic,
        if (light != null && light!.stateTopic.isNotEmpty) light!.stateTopic,
      ];

  bool get isEmpty => speed == null && direction == null && light == null;

  LocomotiveConfig copyWith({
    String? name,
    NumberEntityConfig? speed,
    bool clearSpeed = false,
    SelectEntityConfig? direction,
    bool clearDirection = false,
    SwitchEntityConfig? light,
    bool clearLight = false,
  }) {
    return LocomotiveConfig(
      address: address,
      name: name ?? this.name,
      speed: clearSpeed ? null : (speed ?? this.speed),
      direction: clearDirection ? null : (direction ?? this.direction),
      light: clearLight ? null : (light ?? this.light),
    );
  }
}
