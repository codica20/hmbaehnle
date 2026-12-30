import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:hmbaehnle_mqtt_io/hmbaehnle_mqtt_io.dart';
import 'package:hmbaehnle_server/hmbaehnle_server.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:test/test.dart';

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

class _RejectedMqttClient extends MqttClient {
  _RejectedMqttClient(super.server, super.clientIdentifier);

  @override
  Future<MqttClientConnectionStatus?> connect([
    String? username,
    String? password,
  ]) async {
    return MqttClientConnectionStatus()
      ..state = MqttConnectionState.disconnected
      ..returnCode = MqttConnectReturnCode.badUsernameOrPassword;
  }

  @override
  void disconnect() {}
}

void main() {
  group('MqttClientGateway IPv6 fallback', () {
    test('normalizes bracketed IPv6 host for default client', () async {
      String? seenHost;
      final gateway = MqttClientGateway(
        config: const MqttConfig(host: ' [::1] ', port: 1883),
        availabilityTopic: 'hmbaehnle/availability',
        lookupIpv6: (_) async {
          fail('IPv6 lookup must not run for IP literals');
        },
        buildDefaultClient: (config, host, clientId, timeoutMs) {
          seenHost = host;
          return _FailingMqttClient(
            host,
            clientId,
            const SocketException('Connection refused'),
          );
        },
      );
      addTearDown(gateway.dispose);

      await expectLater(
        gateway.connect(),
        throwsA(isA<SocketException>()),
      );
      expect(seenHost, '::1');
    });

    test('falls back to resolved IPv6 candidate and preserves originalHost',
        () async {
      final broker = await _startFakeTcpBroker();
      addTearDown(broker.close);

      var lookupCalls = 0;
      final triedTargets = <String>[];
      final logs = <String>[];

      final gateway = MqttClientGateway(
        config: MqttConfig(host: 'broker.ipv6.test', port: broker.port),
        availabilityTopic: 'hmbaehnle/availability',
        onLog: logs.add,
        lookupIpv6: (host) async {
          lookupCalls++;
          expect(host, 'broker.ipv6.test');
          return [
            InternetAddress('2001:db8::1'),
            InternetAddress.loopbackIPv6,
          ];
        },
        buildDefaultClient: (config, host, clientId, timeoutMs) =>
            _FailingMqttClient(
          host,
          clientId,
          const SocketException('Host unreachable'),
        ),
        buildResolvedClient: (config, target, originalHost, clientId, timeout) {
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
            port: config.port,
            clientIdentifier: clientId,
            maxConnectionAttempts: 1,
            connectionTimeout: timeout,
          );
        },
      );
      addTearDown(gateway.dispose);

      await gateway.connect();

      expect(lookupCalls, 1);
      expect(triedTargets, [
        '2001:db8::1 (broker.ipv6.test)',
        '::1 (broker.ipv6.test)',
      ]);
      expect(gateway.isConnected, isTrue);
      expect(gateway.isUsingIpv6Fallback, isTrue);
    });

    test('does not fall back on auth/returnCode rejection (StateError)',
        () async {
      var lookupCalled = false;
      final gateway = MqttClientGateway(
        config: const MqttConfig(host: 'broker.auth.test', port: 1883),
        availabilityTopic: 'hmbaehnle/availability',
        lookupIpv6: (_) async {
          lookupCalled = true;
          return [InternetAddress.loopbackIPv6];
        },
        buildDefaultClient: (config, host, clientId, timeoutMs) =>
            _RejectedMqttClient(host, clientId),
      );
      addTearDown(gateway.dispose);

      await expectLater(gateway.connect(), throwsA(isA<StateError>()));
      expect(lookupCalled, isFalse);
    });

    test('re-resolves IPv6 and emits onReconnected after unsolicited drop',
        () async {
      final activeSockets = <Socket>[];
      final broker = await _startFakeTcpBroker(activeSockets: activeSockets);
      addTearDown(broker.close);

      var lookupCalls = 0;
      final reconnected = Completer<void>();

      final gateway = MqttClientGateway(
        config: MqttConfig(host: 'broker.ipv6.test', port: broker.port),
        availabilityTopic: 'hmbaehnle/availability',
        reconnectDelay: const Duration(milliseconds: 50),
        lookupIpv6: (_) async {
          lookupCalls++;
          return [InternetAddress.loopbackIPv6];
        },
        buildDefaultClient: (config, host, clientId, timeoutMs) =>
            _FailingMqttClient(
          host,
          clientId,
          const SocketException('Host unreachable'),
        ),
        buildResolvedClient: (config, target, originalHost, clientId, timeout) =>
            TargetMqttServerClient(
          targetAddress: target,
          originalHost: originalHost,
          port: config.port,
          clientIdentifier: clientId,
          maxConnectionAttempts: 1,
          connectionTimeout: timeout,
        ),
      );
      addTearDown(gateway.dispose);
      gateway.onReconnected.listen((_) {
        if (!reconnected.isCompleted) {
          reconnected.complete();
        }
      });

      await gateway.connect();
      expect(lookupCalls, 1);
      expect(gateway.isConnected, isTrue);

      for (final socket in List<Socket>.from(activeSockets)) {
        socket.destroy();
      }

      await reconnected.future.timeout(const Duration(seconds: 5));
      expect(lookupCalls, greaterThanOrEqualTo(2));
      expect(gateway.isConnected, isTrue);
    });
  });
}
