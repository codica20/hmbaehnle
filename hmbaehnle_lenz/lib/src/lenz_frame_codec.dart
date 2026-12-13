import 'dart:typed_data';

/// Lenz 23151 TCP/LAN frame codec (`0xFF 0xFE` / `0xFF 0xFD` + XOR checksum).
class LenzFrameCodec {
  const LenzFrameCodec._();

  static const int preambleByte = 0xFF;
  static const int sendMarkerByte = 0xFE;
  static const int receiveMarkerByte = 0xFD;

  /// Computes the bitwise XOR checksum over [bytes].
  static int computeXor(List<int> bytes) {
    var xor = 0;
    for (final byte in bytes) {
      xor ^= byte & 0xFF;
    }
    return xor & 0xFF;
  }

  /// Wraps an XpressNet [payload] (without XOR) into a Lenz 23151 frame:
  /// `[0xFF, 0xFE, ...payload, XOR]`.
  static Uint8List encodeFrame(List<int> payload) {
    if (payload.isEmpty) {
      throw ArgumentError.value(payload, 'payload', 'Payload must not be empty.');
    }
    final expectedDataBytes = payload[0] & 0x0F;
    if (payload.length != expectedDataBytes + 1) {
      throw ArgumentError.value(
        payload.length,
        'payload',
        'Payload length (${payload.length}) does not match header length nibble '
            '($expectedDataBytes + 1).',
      );
    }

    final frame = Uint8List(payload.length + 3);
    frame[0] = preambleByte;
    frame[1] = sendMarkerByte;
    var xor = 0;
    for (var i = 0; i < payload.length; i++) {
      final b = payload[i] & 0xFF;
      frame[2 + i] = b;
      xor ^= b;
    }
    frame[frame.length - 1] = xor & 0xFF;
    return frame;
  }
}

/// Stateful streaming decoder for incoming Lenz 23151 TCP byte chunks.
///
/// Emits XOR-verified XpressNet payloads (without `0xFF 0xFD`/`0xFF 0xFE`
/// preamble and without the trailing XOR byte).
class LenzFrameDecoder {
  LenzFrameDecoder({this.onInvalidFrame});

  /// Optional callback invoked when a frame fails XOR verification or is skipped.
  final void Function(String reason)? onInvalidFrame;

  final List<int> _buffer = <int>[];

  /// Feeds a [chunk] of received bytes and returns all complete, valid payloads.
  List<Uint8List> add(List<int> chunk) {
    for (final b in chunk) {
      _buffer.add(b & 0xFF);
    }

    final payloads = <Uint8List>[];

    while (_buffer.length >= 2) {
      // Discard leading bytes until we see 0xFF followed by 0xFD or 0xFE.
      if (_buffer[0] != LenzFrameCodec.preambleByte) {
        final nextPreamble = _buffer.indexOf(LenzFrameCodec.preambleByte);
        if (nextPreamble == -1) {
          onInvalidFrame?.call(
            'Discarded ${_buffer.length} out-of-sync byte(s) without preamble.',
          );
          _buffer.clear();
          break;
        }
        onInvalidFrame?.call(
          'Discarded $nextPreamble out-of-sync byte(s) before preamble.',
        );
        _buffer.removeRange(0, nextPreamble);
        if (_buffer.length < 2) {
          break;
        }
      }

      final marker = _buffer[1];
      if (marker != LenzFrameCodec.receiveMarkerByte &&
          marker != LenzFrameCodec.sendMarkerByte) {
        // Not a valid frame start; advance past 0xFF and continue scanning.
        onInvalidFrame?.call(
          'Unexpected frame marker 0x${marker.toRadixString(16)} after 0xFF.',
        );
        _buffer.removeAt(0);
        continue;
      }

      // Need at least preamble (2) + header (1) + xor (1) = 4 bytes.
      if (_buffer.length < 4) {
        break;
      }

      final header = _buffer[2];
      final dataLen = header & 0x0F;
      final totalFrameLen = dataLen + 4; // [FF, FD/FE, header, ...dataLen, xor]

      if (_buffer.length < totalFrameLen) {
        break;
      }

      final payloadEnd = 3 + dataLen;
      final payload = Uint8List.fromList(_buffer.sublist(2, payloadEnd));
      final expectedXor = LenzFrameCodec.computeXor(payload);
      final actualXor = _buffer[payloadEnd];

      if (expectedXor == actualXor) {
        payloads.add(payload);
        _buffer.removeRange(0, totalFrameLen);
      } else {
        onInvalidFrame?.call(
          'XOR checksum mismatch (expected 0x${expectedXor.toRadixString(16)}, '
          'got 0x${actualXor.toRadixString(16)}).',
        );
        // Advance by 1 byte to resynchronize in case 0xFF 0xFD appeared in noise.
        _buffer.removeAt(0);
      }
    }

    return payloads;
  }

  /// Clears any buffered incomplete bytes.
  void reset() {
    _buffer.clear();
  }
}
