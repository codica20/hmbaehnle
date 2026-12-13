import 'dart:typed_data';

import 'models.dart';

/// Interface-level acknowledgment / error codes returned by Lenz 23151 (`0x01 <code>`).
enum InterfaceStatus {
  pcInterfaceTimeout(0x01),
  interfaceCentralTimeout(0x02),
  unknownError(0x03),
  ok(0x04),
  notAddressed(0x05),
  bufferOverflow(0x06),
  commandNotAccepted(0x0A),
  other(-1);

  const InterfaceStatus(this.code);

  final int code;

  static InterfaceStatus fromCode(int code) {
    for (final value in InterfaceStatus.values) {
      if (value.code == code) {
        return value;
      }
    }
    return InterfaceStatus.other;
  }
}

/// Decoded XpressNet message received from the Lenz interface or command station.
sealed class XpressNetMessage {
  const XpressNetMessage();
}

/// Interface status response (`0x01 <code>`).
class InterfaceStatusMessage extends XpressNetMessage {
  const InterfaceStatusMessage(this.status, this.rawCode);

  final InterfaceStatus status;
  final int rawCode;
}

/// Broadcast update of command station power / emergency stop (`0x61`/`0x81`).
class CentralBroadcastMessage extends XpressNetMessage {
  const CentralBroadcastMessage({
    required this.trackPowerOn,
    required this.emergencyStop,
  });

  final bool trackPowerOn;
  final bool emergencyStop;
}

/// Response to `0x21 0x24` central status request (`0x62 0x22 <status>`).
class CentralStatusMessage extends XpressNetMessage {
  const CentralStatusMessage({
    required this.trackPowerOn,
    required this.emergencyStop,
    required this.rawStatus,
  });

  final bool trackPowerOn;
  final bool emergencyStop;
  final int rawStatus;
}

/// Response to `0xE3 0x00` locomotive info request (`0xE4 ...`).
class LocoInfoMessage extends XpressNetMessage {
  const LocoInfoMessage({
    required this.busyByOtherThrottle,
    required this.speedSteps,
    required this.speedStep,
    required this.direction,
    required this.functionsGroup1,
    required this.functionsGroup2,
  });

  final bool busyByOtherThrottle;
  final SpeedSteps speedSteps;
  final int speedStep;
  final LocoDirection direction;
  final int functionsGroup1;
  final int functionsGroup2;

  bool get lightOn => (functionsGroup1 & 0x10) != 0;
}

/// Broadcast notification that another throttle took control (`0xE3 0x40 AH AL`).
class LocoTakenOverMessage extends XpressNetMessage {
  const LocoTakenOverMessage(this.address);

  final int address;
}

/// Fallback for valid XpressNet packets not handled specifically.
class UnknownXpressNetMessage extends XpressNetMessage {
  const UnknownXpressNetMessage(this.payload);

  final Uint8List payload;
}

/// Encoding and decoding utilities for XpressNet commands and responses.
class XpressNetCodec {
  const XpressNetCodec._();

  static const int minAddress = 1;
  static const int maxAddress = 9999;

  /// Validates and encodes a DCC locomotive [address] (`1..9999`) into `(AH, AL)`.
  ///
  /// Addresses `1..99` use `AH = 0x00`; addresses `100..9999` set `0xC0` in `AH`.
  static (int ah, int al) encodeAddress(int address) {
    if (address < minAddress || address > maxAddress) {
      throw RangeError.range(address, minAddress, maxAddress, 'address');
    }
    if (address < 100) {
      return (0x00, address & 0xFF);
    }
    final ah = 0xC0 | ((address >> 8) & 0x3F);
    final al = address & 0xFF;
    return (ah, al);
  }

  /// Decodes `(AH, AL)` back into a DCC locomotive address.
  static int decodeAddress(int ah, int al) {
    if ((ah & 0xC0) == 0xC0) {
      return ((ah & 0x3F) << 8) | (al & 0xFF);
    }
    return al & 0xFF;
  }

  /// Track power ON (`0x21 0x81`) or OFF (`0x21 0x80`).
  static Uint8List encodeTrackPower(bool on) =>
      Uint8List.fromList([0x21, on ? 0x81 : 0x80]);

  /// Global emergency stop (`0x80`).
  static Uint8List encodeEmergencyStop() => Uint8List.fromList([0x80]);

  /// Query central status (`0x21 0x24`).
  static Uint8List encodeQueryCentralStatus() => Uint8List.fromList([0x21, 0x24]);

  /// Query locomotive information (`0xE3 0x00 AH AL`).
  static Uint8List encodeQueryLocoInfo(int address) {
    final (ah, al) = encodeAddress(address);
    return Uint8List.fromList([0xE3, 0x00, ah, al]);
  }

  /// Encodes speed & direction for [address] in the given [speedSteps] mode.
  static Uint8List encodeLocoSpeed(
    int address,
    int step,
    LocoDirection direction,
    SpeedSteps speedSteps,
  ) {
    if (step < 0 || step > speedSteps.maxStep) {
      throw RangeError.range(step, 0, speedSteps.maxStep, 'step');
    }
    final (ah, al) = encodeAddress(address);
    final subOpcode = switch (speedSteps) {
      SpeedSteps.steps14 => 0x10,
      SpeedSteps.steps28 => 0x12,
      SpeedSteps.steps128 => 0x13,
    };
    final speedByte = encodeSpeedByte(step, direction, speedSteps);
    return Uint8List.fromList([0xE4, subOpcode, ah, al, speedByte]);
  }

  /// Encodes DCC function group 1 (`F0..F4`, bits `4..0`) for [address].
  static Uint8List encodeLocoFunctionsGroup1(int address, int functionsGroup1) {
    final (ah, al) = encodeAddress(address);
    return Uint8List.fromList([0xE4, 0x20, ah, al, functionsGroup1 & 0x1F]);
  }

  /// Encodes an XpressNet speed byte for [step], [direction], and [speedSteps].
  static int encodeSpeedByte(
    int step,
    LocoDirection direction,
    SpeedSteps speedSteps,
  ) {
    if (step < 0 || step > speedSteps.maxStep) {
      throw RangeError.range(step, 0, speedSteps.maxStep, 'step');
    }
    final dirBit = direction == LocoDirection.forward ? 0x80 : 0x00;
    if (step == 0) {
      return dirBit;
    }

    final speedBits = switch (speedSteps) {
      SpeedSteps.steps14 => step + 1, // 1..14 -> 0x02..0x0F
      SpeedSteps.steps28 => _encode28SpeedStep(step),
      SpeedSteps.steps128 => step + 1, // 1..126 -> 0x02..0x7F
    };
    return dirBit | speedBits;
  }

  static int _encode28SpeedStep(int step) {
    final value = step + 3; // 1..28 -> 4..31
    final lsb = (value & 0x01) << 4;
    final upper4 = value >> 1; // 2..15
    return lsb | upper4;
  }

  /// Decodes an XpressNet speed byte into `(direction, speedStep)`.
  static (LocoDirection direction, int step) decodeSpeedByte(
    int speedByte,
    SpeedSteps speedSteps,
  ) {
    final direction =
        (speedByte & 0x80) != 0 ? LocoDirection.forward : LocoDirection.reverse;

    final step = switch (speedSteps) {
      SpeedSteps.steps14 => _decodeLinearSpeedStep(speedByte & 0x0F, 14),
      SpeedSteps.steps28 => _decode28SpeedStep(speedByte),
      SpeedSteps.steps128 => _decodeLinearSpeedStep(speedByte & 0x7F, 126),
    };

    return (direction, step);
  }

  static int _decodeLinearSpeedStep(int raw, int maxStep) {
    if (raw <= 1) {
      return 0; // 0 = stop, 1 = DCC e-stop
    }
    final step = raw - 1;
    return step > maxStep ? maxStep : step;
  }

  static int _decode28SpeedStep(int speedByte) {
    final upper4 = speedByte & 0x0F;
    if (upper4 <= 1) {
      return 0;
    }
    final lsb = (speedByte >> 4) & 0x01;
    final value = (upper4 << 1) | lsb; // 4..31
    final step = value - 3;
    return step < 0 ? 0 : (step > 28 ? 28 : step);
  }

  /// Decodes a validated XpressNet [payload] (without `0xFF 0xFD` and XOR).
  static XpressNetMessage decodeMessage(Uint8List payload) {
    if (payload.isEmpty) {
      return UnknownXpressNetMessage(payload);
    }

    final header = payload[0];

    if (header == 0x01 && payload.length == 2) {
      final code = payload[1];
      return InterfaceStatusMessage(InterfaceStatus.fromCode(code), code);
    }

    if (header == 0x61 && payload.length == 2) {
      if (payload[1] == 0x00) {
        return const CentralBroadcastMessage(
          trackPowerOn: false,
          emergencyStop: false,
        );
      }
      if (payload[1] == 0x01) {
        return const CentralBroadcastMessage(
          trackPowerOn: true,
          emergencyStop: false,
        );
      }
    }

    if (header == 0x81 && payload.length == 2 && payload[1] == 0x00) {
      return const CentralBroadcastMessage(
        trackPowerOn: true,
        emergencyStop: true,
      );
    }

    if (header == 0x62 && payload.length == 3 && payload[1] == 0x22) {
      final status = payload[2];
      return CentralStatusMessage(
        trackPowerOn: (status & 0x02) == 0,
        emergencyStop: (status & 0x01) != 0,
        rawStatus: status,
      );
    }

    if (header == 0xE4 && payload.length == 5) {
      final speedInfo = payload[1];
      final busy = (speedInfo & 0x08) != 0;
      final speedSteps = switch (speedInfo & 0x07) {
        0 => SpeedSteps.steps14,
        1 || 2 => SpeedSteps.steps28,
        4 => SpeedSteps.steps128,
        _ => SpeedSteps.steps14,
      };
      final (direction, step) = decodeSpeedByte(payload[2], speedSteps);
      return LocoInfoMessage(
        busyByOtherThrottle: busy,
        speedSteps: speedSteps,
        speedStep: step,
        direction: direction,
        functionsGroup1: payload[3] & 0x1F,
        functionsGroup2: payload[4] & 0xFF,
      );
    }

    if (header == 0xE3 && payload.length == 4 && payload[1] == 0x40) {
      return LocoTakenOverMessage(decodeAddress(payload[2], payload[3]));
    }

    return UnknownXpressNetMessage(payload);
  }
}
