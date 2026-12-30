import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/client_settings.dart';
import 'package:hmbaehnle_client/src/models/runtime_state.dart';
import 'package:hmbaehnle_client/src/services/mqtt_transport_io.dart';
import 'package:hmbaehnle_mqtt_io/hmbaehnle_mqtt_io.dart';
import 'package:mqtt_client/mqtt_client.dart';

/// Minimal fake MQTT 3.1.1 broker responder supporting CONNECT -> CONNACK,
/// SUBSCRIBE -> SUBACK, and PINGREQ -> PINGRESP.
void _handleMqttBytes(
  List<int> incoming,
  void Function(List<int> bytes) send,
) {
  if (incoming.isEmpty) {
    return;
  }
  final packetType = incoming[0] >> 4;
  switch (packetType) {
    case 1: // CONNECT -> CONNACK (accepted)
      send(const [0x20, 0x02, 0x00, 0x00]);
    case 8: // SUBSCRIBE -> SUBACK (QoS 1)
      if (incoming.length >= 4) {
        send([0x90, 0x03, incoming[2], incoming[3], 0x01]);
      }
    case 12: // PINGREQ -> PINGRESP
      send(const [0xD0, 0x00]);
    default:
      break;
  }
}

/// Starts a minimal fake MQTT broker on IPv6 loopback (`::1`) over plain TCP.
Future<ServerSocket> _startFakeTcpBroker({
  List<Socket>? activeSockets,
}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv6, 0);
  server.listen((socket) {
    activeSockets?.add(socket);
    socket.listen(
      (Uint8List data) => _handleMqttBytes(data, socket.add),
      onError: (_) {},
      onDone: () => activeSockets?.remove(socket),
    );
  });
  return server;
}

/// Simple client that fails immediately on `connect()` with [error].
class _FailingMqttClient extends MqttClient {
  _FailingMqttClient(super.server, super.clientIdentifier, this.error);

  final Object error;

  @override
  Future<MqttClientConnectionStatus?> connect([
    String? username,
    String? password,
  ]) async {
    throw error;
  }

  @override
  void disconnect() {}
}

void main() {
  group('FallbackMqttGateway (IPv6 fallback & reconnect)', () {
    test('falls back to second IPv6 candidate when default and first fail',
        () async {
      final broker = await _startFakeTcpBroker();
      addTearDown(broker.close);

      var lookupCalls = 0;
      final triedTargets = <String>[];
      final states = <BrokerConnectionState>[];

      final gateway = FallbackMqttGateway(
        lookupIpv6: (host) async {
          lookupCalls++;
          expect(host, 'broker.ipv6.test');
          return [
            InternetAddress('::1'), // will fail via first candidate stub
            InternetAddress.loopbackIPv6, // succeeds against local fake broker
          ];
        },
        buildDefaultClient: (settings, clientId) => _FailingMqttClient(
          settings.host,
          clientId,
          const SocketException('Host unreachable'),
        ),
        buildResolvedClient: (settings, clientId, target, originalHost) {
          triedTargets.add('${target.address} ($originalHost)');
          if (triedTargets.length == 1) {
            return _FailingMqttClient(
              originalHost,
              clientId,
              const SocketException('First IPv6 failed'),
            );
          }
          return TargetMqttServerClient(
            targetAddress: target,
            originalHost: originalHost,
            port: settings.effectivePort,
            clientIdentifier: clientId,
            connectionTimeout: 5000,
          );
        },
      );
      addTearDown(gateway.dispose);
      gateway.connectionStates.listen(states.add);

      await gateway.connect(
        ClientSettings(host: 'broker.ipv6.test', port: broker.port),
      );

      expect(lookupCalls, 1);
      expect(triedTargets, [
        '::1 (broker.ipv6.test)',
        '::1 (broker.ipv6.test)',
      ]);
      expect(gateway.isUsingIpv6Fallback, isTrue);
      expect(gateway.currentConnectionState, BrokerConnectionState.connected);
      await Future<void>.delayed(Duration.zero);
      expect(states, [
        BrokerConnectionState.connecting,
        BrokerConnectionState.connected,
      ]);
    });

    test('does not invoke IPv6 lookup for IP literals', () async {
      var lookupCalled = false;
      final gateway = FallbackMqttGateway(
        lookupIpv6: (_) async {
          lookupCalled = true;
          return [InternetAddress.loopbackIPv6];
        },
        buildDefaultClient: (settings, clientId) => _FailingMqttClient(
          settings.host,
          clientId,
          const SocketException('Connection refused'),
        ),
      );
      addTearDown(gateway.dispose);

      await expectLater(
        gateway.connect(const ClientSettings(host: '2001:db8::1', port: 1883)),
        throwsA(isA<SocketException>()),
      );
      expect(lookupCalled, isFalse);
      expect(gateway.currentConnectionState, BrokerConnectionState.error);
    });

    test('does not invoke IPv6 lookup on non-network errors', () async {
      var lookupCalled = false;
      final gateway = FallbackMqttGateway(
        lookupIpv6: (_) async {
          lookupCalled = true;
          return [InternetAddress.loopbackIPv6];
        },
        buildDefaultClient: (settings, clientId) => _FailingMqttClient(
          settings.host,
          clientId,
          const HandshakeException('Certificate mismatch'),
        ),
      );
      addTearDown(gateway.dispose);

      await expectLater(
        gateway.connect(
          const ClientSettings(host: 'broker.tls.test', port: 8883, useTls: true),
        ),
        throwsA(isA<HandshakeException>()),
      );
      expect(lookupCalled, isFalse);
    });

    test('re-resolves IPv6 on unsolicited disconnect after fallback', () async {
      final activeSockets = <Socket>[];
      final broker = await _startFakeTcpBroker(activeSockets: activeSockets);
      addTearDown(broker.close);

      var lookupCalls = 0;
      final reconnected = Completer<void>();

      final gateway = FallbackMqttGateway(
        reconnectDelay: const Duration(milliseconds: 50),
        lookupIpv6: (_) async {
          lookupCalls++;
          return [InternetAddress.loopbackIPv6];
        },
        buildDefaultClient: (settings, clientId) => _FailingMqttClient(
          settings.host,
          clientId,
          const SocketException('Host unreachable'),
        ),
        buildResolvedClient: (settings, clientId, target, originalHost) =>
            TargetMqttServerClient(
          targetAddress: target,
          originalHost: originalHost,
          port: settings.effectivePort,
          clientIdentifier: clientId,
          connectionTimeout: 5000,
        ),
      );
      addTearDown(gateway.dispose);

      final states = <BrokerConnectionState>[];
      gateway.connectionStates.listen((state) {
        states.add(state);
        if (state == BrokerConnectionState.connected && lookupCalls >= 2) {
          if (!reconnected.isCompleted) {
            reconnected.complete();
          }
        }
      });

      await gateway.connect(
        ClientSettings(host: 'broker.ipv6.test', port: broker.port),
      );
      expect(lookupCalls, 1);

      // Force drop from the broker side.
      for (final s in List<Socket>.from(activeSockets)) {
        s.destroy();
      }

      await reconnected.future.timeout(const Duration(seconds: 5));
      expect(lookupCalls, greaterThanOrEqualTo(2));
      expect(states, contains(BrokerConnectionState.reconnecting));
      expect(gateway.currentConnectionState, BrokerConnectionState.connected);
    });
  });
}
