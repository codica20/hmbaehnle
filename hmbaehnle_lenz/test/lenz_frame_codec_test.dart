import 'dart:typed_data';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:test/test.dart';

void main() {
  group('LenzFrameCodec', () {
    test('encodes frame with FF FE preamble and XOR checksum', () {
      expect(
        LenzFrameCodec.encodeFrame([0x21, 0x81]),
        equals(Uint8List.fromList([0xFF, 0xFE, 0x21, 0x81, 0xA0])),
      );
      expect(
        LenzFrameCodec.encodeFrame([0x80]),
        equals(Uint8List.fromList([0xFF, 0xFE, 0x80, 0x80])),
      );
      expect(
        LenzFrameCodec.encodeFrame([0xE4, 0x10, 0x00, 0x03, 0x85]),
        equals(Uint8List.fromList([0xFF, 0xFE, 0xE4, 0x10, 0x00, 0x03, 0x85, 0x72])),
      );
    });

    test('rejects empty or mismatched-length payloads', () {
      expect(() => LenzFrameCodec.encodeFrame([]), throwsArgumentError);
      expect(() => LenzFrameCodec.encodeFrame([0x21, 0x81, 0x00]), throwsArgumentError);
    });
  });

  group('LenzFrameDecoder', () {
    test('decodes single FF FD and FF FE frames', () {
      final decoder = LenzFrameDecoder();

      final frames = decoder.add([
        0xFF, 0xFD, 0x01, 0x04, 0x05, // interface OK
        0xFF, 0xFE, 0x61, 0x01, 0x60, // normal operation
      ]);

      expect(frames, hasLength(2));
      expect(frames[0], equals([0x01, 0x04]));
      expect(frames[1], equals([0x61, 0x01]));
    });

    test('reassembles byte-by-byte fragmented frames', () {
      final decoder = LenzFrameDecoder();
      final packet = [0xFF, 0xFD, 0xE4, 0x04, 0x85, 0x12, 0x00, 0x77];

      final collected = <Uint8List>[];
      for (final byte in packet) {
        collected.addAll(decoder.add([byte]));
      }

      expect(collected, hasLength(1));
      expect(collected.single, equals([0xE4, 0x04, 0x85, 0x12, 0x00]));
    });

    test('discards noise, rejects bad XOR, and resynchronizes on valid frame', () {
      final warnings = <String>[];
      final decoder = LenzFrameDecoder(onInvalidFrame: warnings.add);

      final frames = decoder.add([
        0x12, 0x34, // garbage
        0xFF, 0xFD, 0x61, 0x01, 0xFF, // bad XOR (should be 0x60)
        0xFF, 0xFD, 0x81, 0x00, 0x81, // valid emergency stop broadcast
      ]);

      expect(frames, hasLength(1));
      expect(frames.single, equals([0x81, 0x00]));
      expect(warnings, isNotEmpty);
    });

    test('handles payload containing 0xFF byte safely via length nibble', () {
      final decoder = LenzFrameDecoder();
      // 0x62 0x22 0xFF -> XOR = 0x62 ^ 0x22 ^ 0xFF = 0xBF
      final frames = decoder.add([0xFF, 0xFD, 0x62, 0x22, 0xFF, 0xBF]);

      expect(frames, hasLength(1));
      expect(frames.single, equals([0x62, 0x22, 0xFF]));
    });
  });
}
