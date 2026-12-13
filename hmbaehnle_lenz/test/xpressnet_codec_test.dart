import 'dart:typed_data';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:test/test.dart';

void main() {
  group('XpressNetCodec addressing', () {
    test('encodes and decodes short addresses 1..99', () {
      expect(XpressNetCodec.encodeAddress(1), equals((0x00, 0x01)));
      expect(XpressNetCodec.encodeAddress(3), equals((0x00, 0x03)));
      expect(XpressNetCodec.encodeAddress(99), equals((0x00, 0x63)));

      expect(XpressNetCodec.decodeAddress(0x00, 0x03), equals(3));
      expect(XpressNetCodec.decodeAddress(0x00, 0x63), equals(99));
    });

    test('encodes and decodes long addresses 100..9999 with 0xC0 flag', () {
      expect(XpressNetCodec.encodeAddress(100), equals((0xC0, 0x64)));
      expect(XpressNetCodec.encodeAddress(128), equals((0xC0, 0x80)));
      expect(XpressNetCodec.encodeAddress(1024), equals((0xC4, 0x00)));
      expect(XpressNetCodec.encodeAddress(9999), equals((0xE7, 0x0F)));

      expect(XpressNetCodec.decodeAddress(0xC0, 0x64), equals(100));
      expect(XpressNetCodec.decodeAddress(0xC4, 0x00), equals(1024));
      expect(XpressNetCodec.decodeAddress(0xE7, 0x0F), equals(9999));
    });

    test('throws RangeError for invalid addresses', () {
      expect(() => XpressNetCodec.encodeAddress(0), throwsRangeError);
      expect(() => XpressNetCodec.encodeAddress(10000), throwsRangeError);
    });
  });

  group('XpressNetCodec speed step roundtrips', () {
    test('roundtrips all 14 speed steps in both directions', () {
      for (final dir in LocoDirection.values) {
        for (var step = 0; step <= 14; step++) {
          final pkt = XpressNetCodec.encodeLocoSpeed(
            3,
            step,
            dir,
            SpeedSteps.steps14,
          );
          expect(pkt[0], equals(0xE4));
          expect(pkt[1], equals(0x10));
          final (decodedDir, decodedStep) =
              XpressNetCodec.decodeSpeedByte(pkt[4], SpeedSteps.steps14);
          expect(decodedDir, equals(dir));
          expect(decodedStep, equals(step));
        }
      }
    });

    test('roundtrips all 28 speed steps in both directions', () {
      for (final dir in LocoDirection.values) {
        for (var step = 0; step <= 28; step++) {
          final pkt = XpressNetCodec.encodeLocoSpeed(
            42,
            step,
            dir,
            SpeedSteps.steps28,
          );
          expect(pkt[0], equals(0xE4));
          expect(pkt[1], equals(0x12));
          final (decodedDir, decodedStep) =
              XpressNetCodec.decodeSpeedByte(pkt[4], SpeedSteps.steps28);
          expect(decodedDir, equals(dir));
          expect(decodedStep, equals(step));
        }
      }
    });

    test('roundtrips all 126 (128-mode) speed steps in both directions', () {
      for (final dir in LocoDirection.values) {
        for (var step = 0; step <= 126; step++) {
          final pkt = XpressNetCodec.encodeLocoSpeed(
            1234,
            step,
            dir,
            SpeedSteps.steps128,
          );
          expect(pkt[0], equals(0xE4));
          expect(pkt[1], equals(0x13));
          final (decodedDir, decodedStep) =
              XpressNetCodec.decodeSpeedByte(pkt[4], SpeedSteps.steps128);
          expect(decodedDir, equals(dir));
          expect(decodedStep, equals(step));
        }
      }
    });

    test('treats DCC emergency-stop code 1 as step 0', () {
      expect(
        XpressNetCodec.decodeSpeedByte(0x81, SpeedSteps.steps14),
        equals((LocoDirection.forward, 0)),
      );
      expect(
        XpressNetCodec.decodeSpeedByte(0x01, SpeedSteps.steps28),
        equals((LocoDirection.reverse, 0)),
      );
      expect(
        XpressNetCodec.decodeSpeedByte(0x81, SpeedSteps.steps128),
        equals((LocoDirection.forward, 0)),
      );
    });
  });

  group('XpressNetCodec commands and message decoding', () {
    test('encodes central commands and F0 function group 1', () {
      expect(XpressNetCodec.encodeTrackPower(true), equals([0x21, 0x81]));
      expect(XpressNetCodec.encodeTrackPower(false), equals([0x21, 0x80]));
      expect(XpressNetCodec.encodeEmergencyStop(), equals([0x80]));
      expect(XpressNetCodec.encodeQueryCentralStatus(), equals([0x21, 0x24]));
      expect(
        XpressNetCodec.encodeQueryLocoInfo(250),
        equals([0xE3, 0x00, 0xC0, 0xFA]),
      );
      expect(
        XpressNetCodec.encodeLocoFunctionsGroup1(3, 0x15), // F0 + F1 + F3
        equals([0xE4, 0x20, 0x00, 0x03, 0x15]),
      );
    });

    test('decodes central broadcasts and status responses', () {
      final off = XpressNetCodec.decodeMessage(Uint8List.fromList([0x61, 0x00]));
      expect(off, isA<CentralBroadcastMessage>());
      expect((off as CentralBroadcastMessage).trackPowerOn, isFalse);

      final on = XpressNetCodec.decodeMessage(Uint8List.fromList([0x61, 0x01]));
      expect((on as CentralBroadcastMessage).trackPowerOn, isTrue);
      expect(on.emergencyStop, isFalse);

      final estop = XpressNetCodec.decodeMessage(Uint8List.fromList([0x81, 0x00]));
      expect((estop as CentralBroadcastMessage).emergencyStop, isTrue);

      final status = XpressNetCodec.decodeMessage(
        Uint8List.fromList([0x62, 0x22, 0x03]),
      ) as CentralStatusMessage;
      expect(status.trackPowerOn, isFalse);
      expect(status.emergencyStop, isTrue);
    });

    test('decodes loco info response and takeover broadcast', () {
      // busy=1, 128-steps (0x08 | 0x04 = 0x0C), forward step 10 (0x80 | 11 = 0x8B),
      // F0 + F2 active (0x12), F5 active (0x01)
      final info = XpressNetCodec.decodeMessage(
        Uint8List.fromList([0xE4, 0x0C, 0x8B, 0x12, 0x01]),
      ) as LocoInfoMessage;
      expect(info.busyByOtherThrottle, isTrue);
      expect(info.speedSteps, equals(SpeedSteps.steps128));
      expect(info.direction, equals(LocoDirection.forward));
      expect(info.speedStep, equals(10));
      expect(info.lightOn, isTrue);
      expect(info.functionsGroup1, equals(0x12));

      final takeover = XpressNetCodec.decodeMessage(
        Uint8List.fromList([0xE3, 0x40, 0xC0, 0x64]),
      ) as LocoTakenOverMessage;
      expect(takeover.address, equals(100));
    });
  });
}
