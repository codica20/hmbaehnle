/// Direction of travel (and F0 headlight direction) of a DCC locomotive.
enum LocoDirection {
  forward,
  reverse,
}

/// Supported DCC speed step modes in XpressNet.
enum SpeedSteps {
  steps14(14),
  steps28(28),
  steps128(126);

  const SpeedSteps(this.maxStep);

  /// Maximum usable speed step in this mode (`14`, `28`, or `126`).
  final int maxStep;

  /// Resolves a configured step count (`14`, `28`, `126`, or `128`) to [SpeedSteps].
  static SpeedSteps fromConfigValue(int value) {
    return switch (value) {
      14 => SpeedSteps.steps14,
      28 => SpeedSteps.steps28,
      126 || 128 => SpeedSteps.steps128,
      _ => throw ArgumentError.value(
          value,
          'value',
          'Unsupported speed step count; expected 14, 28, or 128.',
        ),
    };
  }
}

/// Current state of the Lenz command station and TCP connection.
class CentralState {
  const CentralState({
    this.connected = false,
    this.trackPowerOn = false,
    this.emergencyStop = false,
  });

  final bool connected;
  final bool trackPowerOn;
  final bool emergencyStop;

  CentralState copyWith({
    bool? connected,
    bool? trackPowerOn,
    bool? emergencyStop,
  }) {
    return CentralState(
      connected: connected ?? this.connected,
      trackPowerOn: trackPowerOn ?? this.trackPowerOn,
      emergencyStop: emergencyStop ?? this.emergencyStop,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CentralState &&
          connected == other.connected &&
          trackPowerOn == other.trackPowerOn &&
          emergencyStop == other.emergencyStop;

  @override
  int get hashCode => Object.hash(connected, trackPowerOn, emergencyStop);

  @override
  String toString() =>
      'CentralState(connected: $connected, trackPowerOn: $trackPowerOn, '
      'emergencyStop: $emergencyStop)';
}

/// Current state of a single DCC locomotive.
class LocoState {
  const LocoState({
    required this.address,
    this.speedStep = 0,
    this.speedSteps = SpeedSteps.steps14,
    this.direction = LocoDirection.forward,
    this.lightOn = false,
    this.functionsGroup1 = 0,
    this.busyByOtherThrottle = false,
  });

  final int address;
  final int speedStep;
  final SpeedSteps speedSteps;
  final LocoDirection direction;
  final bool lightOn;

  /// 5-bit mask for function group 1: bit 4 = F0, bits 3..0 = F4..F1.
  final int functionsGroup1;
  final bool busyByOtherThrottle;

  int get maxSteps => speedSteps.maxStep;

  LocoState copyWith({
    int? address,
    int? speedStep,
    SpeedSteps? speedSteps,
    LocoDirection? direction,
    bool? lightOn,
    int? functionsGroup1,
    bool? busyByOtherThrottle,
  }) {
    final nextLight = lightOn ?? this.lightOn;
    var nextGroup1 = functionsGroup1 ?? this.functionsGroup1;
    if (lightOn != null && functionsGroup1 == null) {
      nextGroup1 = nextLight ? (nextGroup1 | 0x10) : (nextGroup1 & ~0x10);
    }
    return LocoState(
      address: address ?? this.address,
      speedStep: speedStep ?? this.speedStep,
      speedSteps: speedSteps ?? this.speedSteps,
      direction: direction ?? this.direction,
      lightOn: lightOn ?? ((nextGroup1 & 0x10) != 0),
      functionsGroup1: nextGroup1 & 0x1F,
      busyByOtherThrottle: busyByOtherThrottle ?? this.busyByOtherThrottle,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LocoState &&
          address == other.address &&
          speedStep == other.speedStep &&
          speedSteps == other.speedSteps &&
          direction == other.direction &&
          lightOn == other.lightOn &&
          functionsGroup1 == other.functionsGroup1 &&
          busyByOtherThrottle == other.busyByOtherThrottle;

  @override
  int get hashCode => Object.hash(
        address,
        speedStep,
        speedSteps,
        direction,
        lightOn,
        functionsGroup1,
        busyByOtherThrottle,
      );

  @override
  String toString() =>
      'LocoState(address: $address, speedStep: $speedStep/${speedSteps.maxStep}, '
      'direction: $direction, lightOn: $lightOn, '
      'functionsGroup1: 0x${functionsGroup1.toRadixString(16)}, '
      'busy: $busyByOtherThrottle)';
}

/// Base exception for all errors raised by `hmbaehnle_lenz`.
class LenzException implements Exception {
  const LenzException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Raised when the connection to the Lenz interface is not open or drops.
class LenzConnectionException extends LenzException {
  const LenzConnectionException(super.message);
}

/// Raised when the Lenz interface or command station does not reply in time.
class LenzTimeoutException extends LenzException {
  const LenzTimeoutException(super.message);
}

/// Raised when the Lenz interface returns a protocol error or malformed frame.
class LenzProtocolException extends LenzException {
  const LenzProtocolException(super.message, {this.errorCode});

  final int? errorCode;
}
