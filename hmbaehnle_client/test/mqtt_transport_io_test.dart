import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/client_settings.dart';
import 'package:hmbaehnle_client/src/models/runtime_state.dart';
import 'package:hmbaehnle_client/src/services/mqtt_ipv6_connections.dart';
import 'package:hmbaehnle_client/src/services/mqtt_transport_io.dart';
import 'package:mqtt_client/mqtt_client.dart';

/// Minimal fake MQTT 3.1.1 broker responder supporting CONNECT -> CONNACK,
/// SUBSCRIBE -> SUBACK, PUBLISH forwarding, and DISCONNECT.
void _handleMqttBytes(
  List<int> incoming,
  void Function(List<int> bytes) send,
) {
  final buffer = <int>[];
  buffer.addAll(incoming);
  if (buffer.isEmpty) {
    return;
  }
  final packetType = buffer[0] >> 4;
  switch (packetType) {
    case 1: // CONNECT -> CONNACK (accepted)
      send(const [0x20, 0x02, 0x00, 0x00]);
    case 8: // SUBSCRIBE -> SUBACK (QoS 1)
      if (buffer.length >= 4) {
        send([0x90, 0x03, buffer[2], buffer[3], 0x01]);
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

/// Starts a minimal fake MQTT broker on IPv6 loopback (`::1`) over TLS TCP.
Future<SecureServerSocket> _startFakeTlsBroker(
  SecurityContext securityContext,
) async {
  final server = await SecureServerSocket.bind(
    InternetAddress.loopbackIPv6,
    0,
    securityContext,
  );
  server.listen((socket) {
    socket.listen(
      (Uint8List data) => _handleMqttBytes(data, socket.add),
      onError: (_) {},
    );
  });
  return server;
}

/// Starts a minimal fake MQTT broker on IPv6 loopback (`::1`) over WS/WSS.
Future<HttpServer> _startFakeWsBroker({
  SecurityContext? securityContext,
  List<String>? seenHostHeaders,
  List<WebSocket>? activeSockets,
}) async {
  final server = securityContext == null
      ? await HttpServer.bind(InternetAddress.loopbackIPv6, 0)
      : await HttpServer.bindSecure(
          InternetAddress.loopbackIPv6,
          0,
          securityContext,
        );

  server.listen((request) async {
    final hostHeader = request.headers.value(HttpHeaders.hostHeader);
    if (hostHeader != null) {
      seenHostHeaders?.add(hostHeader);
    }
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final ws = await WebSocketTransformer.upgrade(request);
    activeSockets?.add(ws);
    ws.listen(
      (dynamic data) {
        if (data is List<int>) {
          _handleMqttBytes(data, ws.add);
        }
      },
      onError: (_) {},
      onDone: () => activeSockets?.remove(ws),
    );
  });

  return server;
}

/// Generates a self-signed TLS certificate for `CN=dnsName` / `SAN=DNS:dnsName`.
Future<({Directory dir, SecurityContext serverCtx, SecurityContext clientCtx})>
    _createSelfSignedCert(String dnsName) async {
  final dir = await Directory.systemTemp.createTemp('hmbaehnle_tls_test_');
  final certPath = '${dir.path}/cert.pem';
  final keyPath = '${dir.path}/key.pem';

  final result = await Process.run('openssl', [
    'req',
    '-x509',
    '-newkey',
    'rsa:2048',
    '-keyout',
    keyPath,
    '-out',
    certPath,
    '-days',
    '1',
    '-nodes',
    '-subj',
    '/CN=$dnsName',
    '-addext',
    'subjectAltName=DNS:$dnsName',
  ]);
  if (result.exitCode != 0) {
    await dir.delete(recursive: true);
    throw StateError('openssl failed: ${result.stderr}');
  }

  final serverCtx = SecurityContext()
    ..useCertificateChain(certPath)
    ..usePrivateKey(keyPath);
  final clientCtx = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificates(certPath);

  return (dir: dir, serverCtx: serverCtx, clientCtx: clientCtx);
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
  group('normalizeBrokerHost', () {
    test('normalizes hostnames, IPv4, and IPv6 literals', () {
      final hostname = normalizeBrokerHost('  broker.local  ');
      expect(hostname.host, 'broker.local');
      expect(hostname.isIpLiteral, isFalse);
      expect(hostname.isIpv6Literal, isFalse);
      expect(hostname.uriHost, 'broker.local');

      final ipv4 = normalizeBrokerHost('192.168.0.10');
      expect(ipv4.host, '192.168.0.10');
      expect(ipv4.isIpLiteral, isTrue);
      expect(ipv4.isIpv6Literal, isFalse);
      expect(ipv4.uriHost, '192.168.0.10');

      final ipv6 = normalizeBrokerHost('2001:db8::1');
      expect(ipv6.host, '2001:db8::1');
      expect(ipv6.isIpLiteral, isTrue);
      expect(ipv6.isIpv6Literal, isTrue);
      expect(ipv6.uriHost, '[2001:db8::1]');
      expect(
        ipv6.buildWebSocketUri(useTls: false, port: 9001, path: '/mqtt'),
        'ws://[2001:db8::1]:9001/mqtt',
      );
      expect(
        ipv6.buildWebSocketUri(useTls: true, port: 9443, path: ''),
        'wss://[2001:db8::1]:9443',
      );

      final bracketed = normalizeBrokerHost('[2001:db8::42]');
      expect(bracketed.host, '2001:db8::42');
      expect(bracketed.isIpLiteral, isTrue);
      expect(bracketed.isIpv6Literal, isTrue);
      expect(bracketed.uriHost, '[2001:db8::42]');
    });

    test('handles scoped link-local IPv6 literals per RFC 6874', () {
      final scoped = normalizeBrokerHost('[fe80::1%wlan0]');
      expect(scoped.host, 'fe80::1%wlan0');
      expect(scoped.isIpLiteral, isTrue);
      expect(scoped.isIpv6Literal, isTrue);
      expect(scoped.zoneId, 'wlan0');
      expect(scoped.uriHost, '[fe80::1%25wlan0]');
      expect(
        scoped.buildWebSocketUri(useTls: false, port: 9001, path: '/mqtt'),
        'ws://[fe80::1%25wlan0]:9001/mqtt',
      );
    });
  });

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

  group('TargetMqttServerClient over IPv6 loopback (::1)', () {
    test('TLS verifies certificate against originalHost (accepts valid, rejects wrong)',
        () async {
      final tls = await _createSelfSignedCert('mqtt.ipv6.test');
      addTearDown(() => tls.dir.delete(recursive: true));

      final broker = await _startFakeTlsBroker(tls.serverCtx);
      addTearDown(broker.close);

      // Valid hostname -> succeeds without onBadCertificate bypass.
      final validClient = TargetMqttServerClient(
        targetAddress: InternetAddress.loopbackIPv6,
        originalHost: 'mqtt.ipv6.test',
        port: broker.port,
        clientIdentifier: 'test_tls_ok',
        secure: true,
        securityContext: tls.clientCtx,
        connectionTimeout: 5000,
      );
      addTearDown(validClient.disconnect);
      final status = await validClient.connect();
      expect(status?.state, MqttConnectionState.connected);

      // Wrong hostname -> must fail TLS hostname verification.
      final wrongHostClient = TargetMqttServerClient(
        targetAddress: InternetAddress.loopbackIPv6,
        originalHost: 'wrong.ipv6.test',
        port: broker.port,
        clientIdentifier: 'test_tls_bad',
        secure: true,
        securityContext: tls.clientCtx,
        connectionTimeout: 5000,
      );
      addTearDown(wrongHostClient.disconnect);
      await expectLater(
        wrongHostClient.connect(),
        throwsA(isA<HandshakeException>()),
      );
    });

    test('ws:// connects via IPv6 target and preserves HTTP Host header',
        () async {
      final seenHosts = <String>[];
      final broker = await _startFakeWsBroker(seenHostHeaders: seenHosts);
      addTearDown(() => broker.close(force: true));

      final client = TargetMqttServerClient(
        targetAddress: InternetAddress.loopbackIPv6,
        originalHost: 'ws.ipv6.test',
        port: broker.port,
        clientIdentifier: 'test_ws_ok',
        useWebSocket: true,
        webSocketPath: '/mqtt',
        connectionTimeout: 5000,
      );
      addTearDown(client.disconnect);

      final status = await client.connect();
      expect(status?.state, MqttConnectionState.connected);
      expect(seenHosts, ['ws.ipv6.test:${broker.port}']);
    });

    test('wss:// verifies cert against originalHost and preserves HTTP Host header',
        () async {
      final tls = await _createSelfSignedCert('wss.ipv6.test');
      addTearDown(() => tls.dir.delete(recursive: true));

      final seenHosts = <String>[];
      final broker = await _startFakeWsBroker(
        securityContext: tls.serverCtx,
        seenHostHeaders: seenHosts,
      );
      addTearDown(() => broker.close(force: true));

      final validClient = TargetMqttServerClient(
        targetAddress: InternetAddress.loopbackIPv6,
        originalHost: 'wss.ipv6.test',
        port: broker.port,
        clientIdentifier: 'test_wss_ok',
        useWebSocket: true,
        webSocketPath: '/mqtt',
        secure: true,
        securityContext: tls.clientCtx,
        connectionTimeout: 5000,
      );
      addTearDown(validClient.disconnect);

      final status = await validClient.connect();
      expect(status?.state, MqttConnectionState.connected);
      expect(seenHosts, ['wss.ipv6.test:${broker.port}']);

      final wrongHostClient = TargetMqttServerClient(
        targetAddress: InternetAddress.loopbackIPv6,
        originalHost: 'other.ipv6.test',
        port: broker.port,
        clientIdentifier: 'test_wss_bad',
        useWebSocket: true,
        webSocketPath: '/mqtt',
        secure: true,
        securityContext: tls.clientCtx,
        connectionTimeout: 5000,
      );
      addTearDown(wrongHostClient.disconnect);

      await expectLater(
        wrongHostClient.connect(),
        throwsA(isA<HandshakeException>()),
      );
    });
  });
}
