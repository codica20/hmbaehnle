import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:test/test.dart';

class _MockLenzServer {
  _MockLenzServer(this.serverSocket) {
    serverSocket.listen((socket) {
      clients.add(socket);
      final decoder = LenzFrameDecoder();
      socket.listen((chunk) {
        final payloads = decoder.add(chunk);
        for (final payload in payloads) {
          receivedPayloads.add(payload);
          onPayload?.call(socket, payload);
        }
      });
    });
  }

  static Future<_MockLenzServer> start() async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    return _MockLenzServer(server);
  }

  final ServerSocket serverSocket;
  final List<Socket> clients = <Socket>[];
  final List<Uint8List> receivedPayloads = <Uint8List>[];
  void Function(Socket client, Uint8List payload)? onPayload;

  int get port => serverSocket.port;

  void sendFrame(Socket client, List<int> payload, {int marker = 0xFD}) {
    final frame = Uint8List(payload.length + 3);
    frame[0] = 0xFF;
    frame[1] = marker;
    for (var i = 0; i < payload.length; i++) {
      frame[2 + i] = payload[i];
    }
    frame[frame.length - 1] = LenzFrameCodec.computeXor(payload);
    client.add(frame);
  }

  Future<void> close() async {
    for (final c in clients) {
      await c.close();
    }
    await serverSocket.close();
  }
}

void main() {
  group('LenzTcpClient', () {
    test('serializes concurrent commands and preserves F1..F4 when toggling F0', () async {
      final server = await _MockLenzServer.start();
      addTearDown(server.close);

      var inFlight = 0;
      var maxInFlight = 0;
      server.onPayload = (client, payload) {
        inFlight++;
        if (inFlight > maxInFlight) {
          maxInFlight = inFlight;
        }
        Future<void>.delayed(const Duration(milliseconds: 20), () {
          inFlight--;
          if (payload[0] == 0xE3 && payload[1] == 0x00) {
            // 14 steps, forward step 5, F0=off, F1+F3=on (0x05)
            server.sendFrame(client, [0xE4, 0x00, 0x86, 0x05, 0x00]);
          } else {
            server.sendFrame(client, [0x01, 0x04]); // Interface OK
          }
        });
      };

      final client = LenzTcpClient(
        LenzTcpConfig(
          host: '127.0.0.1',
          port: server.port,
          keepAliveInterval: Duration.zero,
          autoReconnect: false,
        ),
      );
      addTearDown(client.dispose);

      await client.connect();
      expect(client.currentCentralState.connected, isTrue);

      final infoFuture = client.queryLocoInfo(3);
      final speedFuture = client.setLocoSpeed(
        3,
        7,
        LocoDirection.reverse,
        speedSteps: SpeedSteps.steps14,
      );

      final info = await infoFuture;
      await speedFuture;

      expect(maxInFlight, equals(1));
      expect(info.speedStep, equals(5));
      expect(info.functionsGroup1, equals(0x05));

      // Now toggle F0 ON; F1+F3 (0x05) must remain set -> 0x15.
      await client.setLocoLight(3, true);

      final lastPayload = server.receivedPayloads.last;
      expect(lastPayload, equals([0xE4, 0x20, 0x00, 0x03, 0x15]));
      expect(client.cachedLocoState(3)?.lightOn, isTrue);
      expect(client.cachedLocoState(3)?.functionsGroup1, equals(0x15));
    });

    test('handles spontaneous broadcasts and takeover refresh', () async {
      final server = await _MockLenzServer.start();
      addTearDown(server.close);

      final queryTriggered = Completer<void>();
      server.onPayload = (client, payload) {
        if (payload[0] == 0xE3 && payload[1] == 0x00) {
          if (!queryTriggered.isCompleted) {
            queryTriggered.complete();
          }
          // Report step 9 forward, F0 on
          server.sendFrame(client, [0xE4, 0x00, 0x8A, 0x10, 0x00]);
        } else {
          server.sendFrame(client, [0x01, 0x04]);
        }
      };

      final client = LenzTcpClient(
        LenzTcpConfig(
          host: '127.0.0.1',
          port: server.port,
          keepAliveInterval: Duration.zero,
          autoReconnect: false,
        ),
      );
      addTearDown(client.dispose);

      final centralStates = <CentralState>[];
      final locoStates = <LocoState>[];
      client.centralStateStream.listen(centralStates.add);
      client.locoStateStream.listen(locoStates.add);

      await client.connect();
      await client.setLocoSpeed(3, 4, LocoDirection.forward);

      final socket = server.clients.single;
      // Broadcast: Emergency Stop
      server.sendFrame(socket, [0x81, 0x00]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(client.currentCentralState.emergencyStop, isTrue);
      expect(client.cachedLocoState(3)?.speedStep, equals(0));

      // Broadcast: Track Power Off
      server.sendFrame(socket, [0x61, 0x00]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(client.currentCentralState.trackPowerOn, isFalse);

      // Broadcast: Loco 3 taken over -> triggers automatic queryLocoInfo(3)
      server.sendFrame(socket, [0xE3, 0x40, 0x00, 0x03]);
      await queryTriggered.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(client.cachedLocoState(3)?.speedStep, equals(9));
      expect(client.cachedLocoState(3)?.lightOn, isTrue);
      expect(centralStates, isNotEmpty);
      expect(locoStates, isNotEmpty);
    });

    test('throws LenzTimeoutException on command timeout and LenzProtocolException on error', () async {
      final server = await _MockLenzServer.start();
      addTearDown(server.close);

      var mode = 'timeout';
      server.onPayload = (client, payload) {
        if (mode == 'error') {
          server.sendFrame(client, [0x01, 0x02]); // 23151 -> central timeout
        }
      };

      final client = LenzTcpClient(
        LenzTcpConfig(
          host: '127.0.0.1',
          port: server.port,
          commandTimeout: const Duration(milliseconds: 80),
          keepAliveInterval: Duration.zero,
          autoReconnect: false,
        ),
      );
      addTearDown(client.dispose);

      await client.connect();

      await expectLater(
        client.setTrackPower(true),
        throwsA(isA<LenzTimeoutException>()),
      );

      mode = 'error';
      await expectLater(
        client.setTrackPower(true),
        throwsA(
          isA<LenzProtocolException>().having((e) => e.errorCode, 'errorCode', 0x02),
        ),
      );
    });

    test('reconnects automatically after unexpected socket drop', () async {
      final server = await _MockLenzServer.start();
      addTearDown(server.close);

      server.onPayload = (client, payload) {
        if (payload[0] == 0x21 && payload[1] == 0x24) {
          server.sendFrame(client, [0x62, 0x22, 0x00]); // power on, no estop
        }
      };

      final client = LenzTcpClient(
        LenzTcpConfig(
          host: '127.0.0.1',
          port: server.port,
          keepAliveInterval: Duration.zero,
          autoReconnect: true,
          reconnectMinDelay: const Duration(milliseconds: 40),
          reconnectMaxDelay: const Duration(milliseconds: 100),
        ),
      );
      addTearDown(client.dispose);

      final reconnected = Completer<void>();
      var sawDisconnect = false;
      client.centralStateStream.listen((state) {
        if (!state.connected) {
          sawDisconnect = true;
        } else if (sawDisconnect &&
            state.connected &&
            state.trackPowerOn &&
            !reconnected.isCompleted) {
          reconnected.complete();
        }
      });

      await client.connect();
      expect(server.clients, hasLength(1));

      // Drop the first connection from the server side.
      server.clients.first.destroy();

      await reconnected.future.timeout(const Duration(seconds: 2));
      expect(server.clients.length, greaterThanOrEqualTo(2));
      expect(client.currentCentralState.connected, isTrue);
      expect(client.currentCentralState.trackPowerOn, isTrue);
    });
  });
}
