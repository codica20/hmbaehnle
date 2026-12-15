/// Current state of the MQTT broker connection.
enum BrokerConnectionState {
  disconnected,
  connecting,
  connected,
  reconnecting,
  error,
}

/// Direction of a locomotive or its front headlight (F0).
enum LocoDirection {
  forward,
  reverse,
}

/// Live state of the central layout.
class LayoutRuntimeState {
  const LayoutRuntimeState({
    this.serverOnline = false,
    this.powerOn = false,
    this.emergencyStopActive = false,
  });

  final bool serverOnline;
  final bool powerOn;
  final bool emergencyStopActive;

  LayoutRuntimeState copyWith({
    bool? serverOnline,
    bool? powerOn,
    bool? emergencyStopActive,
  }) {
    return LayoutRuntimeState(
      serverOnline: serverOnline ?? this.serverOnline,
      powerOn: powerOn ?? this.powerOn,
      emergencyStopActive: emergencyStopActive ?? this.emergencyStopActive,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LayoutRuntimeState &&
            serverOnline == other.serverOnline &&
            powerOn == other.powerOn &&
            emergencyStopActive == other.emergencyStopActive;
  }

  @override
  int get hashCode => Object.hash(serverOnline, powerOn, emergencyStopActive);
}

/// Live state of an individual locomotive.
class LocoRuntimeState {
  const LocoRuntimeState({
    this.speedStep = 0,
    this.direction = LocoDirection.forward,
    this.lightOn = false,
  });

  final int speedStep;
  final LocoDirection direction;
  final bool lightOn;

  LocoRuntimeState copyWith({
    int? speedStep,
    LocoDirection? direction,
    bool? lightOn,
  }) {
    return LocoRuntimeState(
      speedStep: speedStep ?? this.speedStep,
      direction: direction ?? this.direction,
      lightOn: lightOn ?? this.lightOn,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LocoRuntimeState &&
            speedStep == other.speedStep &&
            direction == other.direction &&
            lightOn == other.lightOn;
  }

  @override
  int get hashCode => Object.hash(speedStep, direction, lightOn);
}
