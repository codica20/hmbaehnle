import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:hmbaehnle_mqtt_io/hmbaehnle_mqtt_io.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:test/test.dart';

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

Future<HttpServer> _startFakeWsBroker({
  SecurityContext? securityContext,
  List<String>? seenHostHeaders,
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
    ws.listen(
      (dynamic data) {
        if (data is List<int>) {
          _handleMqttBytes(data, ws.add);
        }
      },
      onError: (_) {},
    );
  });

  return server;
}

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

  group('connectWithIpv6Fallback', () {
    test('returns default result without calling IPv6 lookup on success',
        () async {
      var lookupCalled = false;
      final result = await connectWithIpv6Fallback<String>(
        host: '  broker.local  ',
        connectDefault: (normalized) async => 'default:${normalized.host}',
        connectResolved: (target, originalHost) async => 'resolved',
        lookupIpv6: (_) async {
          lookupCalled = true;
          return [InternetAddress.loopbackIPv6];
        },
      );

      expect(result.value, 'default:broker.local');
      expect(result.usedIpv6Fallback, isFalse);
      expect(lookupCalled, isFalse);
    });

    test('tries resolved IPv6 candidates after primary SocketException',
        () async {
      final attempts = <String>[];
      final result = await connectWithIpv6Fallback<String>(
        host: 'broker.ipv6.test',
        connectDefault: (_) async {
          throw const SocketException('Host unreachable');
        },
        lookupIpv6: (host) async {
          expect(host, 'broker.ipv6.test');
          return [
            InternetAddress('127.0.0.1'), // non-IPv6 entry must be filtered out
            InternetAddress('2001:db8::1'),
            InternetAddress.loopbackIPv6,
          ];
        },
        connectResolved: (target, originalHost) async {
          attempts.add('${target.address}:$originalHost');
          if (attempts.length == 1) {
            throw const SocketException('First IPv6 failed');
          }
          return 'ok:${target.address}:$originalHost';
        },
      );

      expect(result.value, 'ok:::1:broker.ipv6.test');
      expect(result.usedIpv6Fallback, isTrue);
      expect(attempts, [
        '2001:db8::1:broker.ipv6.test',
        '::1:broker.ipv6.test',
      ]);
    });

    test('skips lookup for IP literals and non-network errors', () async {
      var lookupCalled = false;
      await expectLater(
        connectWithIpv6Fallback<String>(
          host: '[2001:db8::1]',
          connectDefault: (normalized) async {
            expect(normalized.host, '2001:db8::1');
            throw const SocketException('Connection refused');
          },
          connectResolved: (_, __) async => 'unused',
          lookupIpv6: (_) async {
            lookupCalled = true;
            return [InternetAddress.loopbackIPv6];
          },
        ),
        throwsA(isA<SocketException>()),
      );
      expect(lookupCalled, isFalse);

      await expectLater(
        connectWithIpv6Fallback<String>(
          host: 'broker.tls.test',
          connectDefault: (_) async {
            throw const HandshakeException('Certificate mismatch');
          },
          connectResolved: (_, __) async => 'unused',
          lookupIpv6: (_) async {
            lookupCalled = true;
            return [InternetAddress.loopbackIPv6];
          },
        ),
        throwsA(isA<HandshakeException>()),
      );
      expect(lookupCalled, isFalse);
    });

    test('rethrows primary error when IPv6 lookup fails or returns empty',
        () async {
      await expectLater(
        connectWithIpv6Fallback<String>(
          host: 'broker.ipv6.test',
          connectDefault: (_) async => throw const SocketException('primary'),
          connectResolved: (_, __) async => 'unused',
          lookupIpv6: (_) async => throw const SocketException('lookup failed'),
        ),
        throwsA(
          isA<SocketException>().having((e) => e.message, 'message', 'primary'),
        ),
      );

      await expectLater(
        connectWithIpv6Fallback<String>(
          host: 'broker.ipv6.test',
          connectDefault: (_) async => throw const SocketException('primary'),
          connectResolved: (_, __) async => 'unused',
          lookupIpv6: (_) async => const [],
        ),
        throwsA(
          isA<SocketException>().having((e) => e.message, 'message', 'primary'),
        ),
      );
    });

    test('throws FallbackCancelledException when cancelled during lookup',
        () async {
      var cancelled = false;
      await expectLater(
        connectWithIpv6Fallback<String>(
          host: 'broker.ipv6.test',
          isCancelled: () => cancelled,
          connectDefault: (_) async => throw const SocketException('primary'),
          connectResolved: (_, __) async => 'unused',
          lookupIpv6: (_) async {
            cancelled = true;
            return [InternetAddress.loopbackIPv6];
          },
        ),
        throwsA(isA<FallbackCancelledException>()),
      );
    });
  });

  group('TargetMqttServerClient over IPv6 loopback (::1)', () {
    test('TLS verifies certificate against originalHost (accepts valid, rejects wrong)',
        () async {
      final tls = await _createSelfSignedCert('mqtt.ipv6.test');
      addTearDown(() => tls.dir.delete(recursive: true));

      final broker = await _startFakeTlsBroker(tls.serverCtx);
      addTearDown(broker.close);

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
