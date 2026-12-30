import 'dart:async';
import 'dart:io';

import 'package:event_bus/event_bus.dart' as events;
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

/// Normalized representation of a user-configured MQTT broker host.
class NormalizedBrokerHost {
  const NormalizedBrokerHost({
    required this.host,
    required this.literalAddress,
    required this.isIpLiteral,
    required this.isIpv6Literal,
    this.zoneId,
  });

  /// Hostname or IP literal without outer square brackets (`[...]`).
  final String host;

  /// Parsed [InternetAddress] when [host] is an IP literal without zone ID.
  final InternetAddress? literalAddress;

  /// True for IPv4 and IPv6 literals (including scoped IPv6 like `fe80::1%wlan0`).
  final bool isIpLiteral;

  /// True for IPv6 literals (including scoped IPv6).
  final bool isIpv6Literal;

  /// Optional IPv6 zone identifier (e.g. `wlan0` for `fe80::1%wlan0`).
  final String? zoneId;

  /// Host formatted for use inside a URI authority (brackets IPv6 literals per RFC 3986
  /// and escapes zone separators per RFC 6874).
  String get uriHost {
    if (!isIpv6Literal) {
      return host;
    }
    if (zoneId != null && zoneId!.isNotEmpty) {
      final base = host.substring(0, host.indexOf('%'));
      return '[$base%25$zoneId]';
    }
    return '[$host]';
  }

  /// Builds a valid `ws://` or `wss://` URI, bracketing IPv6 literals.
  String buildWebSocketUri({
    required bool useTls,
    required int port,
    required String path,
  }) {
    final scheme = useTls ? 'wss' : 'ws';
    return '$scheme://$uriHost:$port$path';
  }
}

/// Normalizes [rawHost] by trimming whitespace, stripping outer `[...]` brackets,
/// and detecting IPv4/IPv6 literals (including IPv6 zone identifiers).
NormalizedBrokerHost normalizeBrokerHost(String rawHost) {
  var value = rawHost.trim();
  if (value.startsWith('[') && value.endsWith(']') && value.length > 2) {
    value = value.substring(1, value.length - 1).trim();
  }

  final direct = InternetAddress.tryParse(value);
  if (direct != null) {
    return NormalizedBrokerHost(
      host: value,
      literalAddress: direct,
      isIpLiteral: true,
      isIpv6Literal: direct.type == InternetAddressType.IPv6,
    );
  }

  final percentIndex = value.indexOf('%');
  if (percentIndex > 0) {
    final base = value.substring(0, percentIndex);
    final zone = value.substring(percentIndex + 1);
    final parsedBase = InternetAddress.tryParse(base);
    if (parsedBase != null &&
        parsedBase.type == InternetAddressType.IPv6 &&
        zone.isNotEmpty) {
      return NormalizedBrokerHost(
        host: value,
        literalAddress: null,
        isIpLiteral: true,
        isIpv6Literal: true,
        zoneId: zone,
      );
    }
  }

  return NormalizedBrokerHost(
    host: value,
    literalAddress: null,
    isIpLiteral: false,
    isIpv6Literal: false,
  );
}

/// An [MqttClient] connecting to a pre-resolved [targetAddress] while keeping
/// [originalHost] for TLS SNI, certificate hostname verification, and the
/// HTTP `Host` header on WebSocket upgrades.
class TargetMqttServerClient extends MqttClient {
  TargetMqttServerClient({
    required this.targetAddress,
    required this.originalHost,
    required int port,
    required String clientIdentifier,
    this.useWebSocket = false,
    this.webSocketPath = '',
    this.secure = false,
    this.maxConnectionAttempts = 1,
    this.connectionTimeout,
    SecurityContext? securityContext,
    this.onBadCertificate,
    List<RawSocketOption>? socketOptions,
    this.websocketHeaders,
  })  : securityContext = securityContext ?? SecurityContext.defaultContext,
        socketOptions = socketOptions ?? <RawSocketOption>[],
        super.withPort(originalHost, clientIdentifier, port);

  final InternetAddress targetAddress;
  final String originalHost;
  final bool useWebSocket;
  final String webSocketPath;
  final bool secure;
  final int maxConnectionAttempts;
  SecurityContext securityContext;
  bool Function(X509Certificate certificate)? onBadCertificate;
  List<RawSocketOption> socketOptions;
  int? connectionTimeout;
  Map<String, dynamic>? websocketHeaders;

  @override
  Future<MqttClientConnectionStatus?> connect([
    String? username,
    String? password,
  ]) async {
    MqttClientEnvironment.isWebClient = false;
    instantiationCorrect = true;
    clientEventBus = MqttEventBus.fromEventBus(events.EventBus());
    clientEventBus?.on<DisconnectOnNoPingResponse>().listen(
          disconnectOnNoPingResponse,
        );
    clientEventBus?.on<DisconnectOnNoMessageSent>().listen(
          disconnectOnNoMessageSent,
        );

    final handler = _TargetConnectionHandler(
      clientEventBus,
      targetAddress: targetAddress,
      originalHost: originalHost,
      useWebSocket: useWebSocket,
      webSocketPath: webSocketPath,
      useTls: secure,
      maxConnectionAttempts: maxConnectionAttempts,
      reconnectTimePeriod: connectTimeoutPeriod,
      socketOptions: socketOptions,
      socketTimeout:
          socketTimeout != null ? Duration(milliseconds: socketTimeout!) : null,
    )
      ..connectionTimeout = connectionTimeout != null
          ? Duration(milliseconds: connectionTimeout!)
          : null
      ..securityContext = securityContext
      ..websocketHeaders = websocketHeaders
      ..onBadCertificate = onBadCertificate != null
          ? (Object cert) => onBadCertificate!(cert as X509Certificate)
          : null
      ..x509BadCertificateCallback = onBadCertificate;

    connectionHandler = handler;
    return super.connect(username, password);
  }
}

class _TargetConnectionHandler extends SynchronousMqttServerConnectionHandler {
  _TargetConnectionHandler(
    super.clientEventBus, {
    required this.targetAddress,
    required this.originalHost,
    required this.useTls,
    required this.webSocketPath,
    required bool useWebSocket,
    required super.maxConnectionAttempts,
    required super.socketOptions,
    required super.socketTimeout,
    super.reconnectTimePeriod,
  }) {
    this.useWebSocket = useWebSocket;
    secure = useTls && !useWebSocket;
  }

  final InternetAddress targetAddress;
  final String originalHost;
  final bool useTls;
  final String webSocketPath;
  bool Function(X509Certificate certificate)? x509BadCertificateCallback;

  @override
  Future<MqttClientConnectionStatus> internalConnect(
    String hostname,
    int port,
    MqttConnectMessage? connectMessage,
  ) async {
    var connectionAttempts = 0;
    do {
      connectionStatus.state = MqttConnectionState.connecting;
      connectionStatus.returnCode = MqttConnectReturnCode.noneSpecified;

      if (!autoReconnectInProgress) {
        if (useWebSocket) {
          final wsConnection = _TargetWsConnection(
            clientEventBus,
            socketOptions,
            socketTimeout,
            targetAddress: targetAddress,
            originalHost: originalHost,
            useTls: useTls,
            webSocketPath: webSocketPath,
            securityContext: securityContext ?? SecurityContext.defaultContext,
            x509BadCertificateCallback: x509BadCertificateCallback,
          )..connectionTimeout = connectionTimeout;

          final protocols = websocketProtocols;
          if (protocols != null) {
            wsConnection.protocols = protocols;
          }
          final headers = websocketHeaders;
          if (headers != null) {
            wsConnection.headers = headers;
          }
          connection = wsConnection;
        } else if (secure) {
          connection = _TargetSecureConnection(
            securityContext ?? SecurityContext.defaultContext,
            clientEventBus,
            x509BadCertificateCallback,
            socketOptions,
            socketTimeout,
            targetAddress: targetAddress,
            tlsHostname: originalHost,
          )..connectionTimeout = connectionTimeout;
        } else {
          connection = _TargetNormalConnection(
            clientEventBus,
            socketOptions,
            socketTimeout,
            targetAddress: targetAddress,
          )..connectionTimeout = connectionTimeout;
        }
        // ignore: invalid_use_of_internal_member
        connection.onDisconnected = onDisconnected;
      }

      try {
        if (!autoReconnectInProgress) {
          await connection.connect(hostname, port);
        } else {
          await connection.connectAuto(hostname, port);
        }
      } on Exception {
        if (!autoReconnectInProgress) {
          rethrow;
        }
      }

      sendMessage(connectMessage);
      await connectTimer.sleep();
      connectionAttempts++;

      if (connectionStatus.state != MqttConnectionState.connected &&
          !autoReconnectInProgress &&
          onFailedConnectionAttempt != null) {
        onFailedConnectionAttempt!(connectionAttempts);
      }
    } while (connectionStatus.state != MqttConnectionState.connected &&
        connectionAttempts < (maxConnectionAttempts ?? 1));

    if (connectionStatus.state != MqttConnectionState.connected &&
        !autoReconnectInProgress) {
      if (onFailedConnectionAttempt == null) {
        if (connectionStatus.returnCode ==
            MqttConnectReturnCode.noneSpecified) {
          throw NoConnectionException(
            'The maximum allowed connection attempts '
            '({$maxConnectionAttempts}) were exceeded. '
            'The broker is not responding to the connection request message '
            '(Missing Connection Acknowledgement?',
          );
        }
        throw NoConnectionException(
          'The maximum allowed connection attempts '
          '({$maxConnectionAttempts}) were exceeded. '
          'The broker is not responding to the connection request message correctly '
          'The return code is ${connectionStatus.returnCode}',
        );
      }
      connectionStatus.state = MqttConnectionState.faulted;
    }

    initialConnectionComplete = true;
    return connectionStatus;
  }
}

void _applyOptions(Socket socket, List<RawSocketOption> options) {
  for (final option in options) {
    socket.setRawOption(option);
  }
}

bool _isTimeoutError(Object error) {
  if (error is SocketException) {
    final code = error.osError?.errorCode;
    return code == MqttServerConnection.wsaETimedOut ||
        code == MqttServerConnection.eTimedOut;
  }
  return false;
}

Future<S> _guardSocketTimeout<S extends Socket>(
  Future<S> future, {
  required Duration? connectionTimeout,
  required Duration? socketTimeout,
  required String description,
}) {
  final timeout = connectionTimeout;
  if (timeout == null) {
    return future;
  }

  NoConnectionException timedOut() => NoConnectionException(
        'Connection to message broker {$description} timed out after '
        '${timeout.inMilliseconds}ms',
      );

  return future.timeout(
    timeout,
    onTimeout: () {
      unawaited(future.then((s) => s.destroy(), onError: (_) {}));
      throw timedOut();
    },
  ).catchError(
    (_) => throw timedOut(),
    test: (e) => socketTimeout == null && e is SocketException && _isTimeoutError(e),
  );
}

class _TargetNormalConnection extends MqttServerNormalConnection {
  _TargetNormalConnection(
    super.eventBus,
    super.socketOptions,
    super.socketTimeout, {
    required this.targetAddress,
  });

  final InternetAddress targetAddress;

  @override
  Future<MqttClientConnectionStatus?> connect(String server, int port) =>
      _connectToTarget(port);

  @override
  Future<MqttClientConnectionStatus?> connectAuto(String server, int port) =>
      _connectToTarget(port);

  Future<MqttClientConnectionStatus?> _connectToTarget(int port) async {
    final tcpTimeout = socketTimeout ?? connectionTimeout;
    final description = '${targetAddress.address}:$port';
    try {
      final socket = await _guardSocketTimeout(
        Socket.connect(targetAddress, port, timeout: tcpTimeout),
        connectionTimeout: connectionTimeout,
        socketTimeout: socketTimeout,
        description: description,
      );
      _applyOptions(socket, socketOptions);
      client = socket;
      readWrapper = ReadWrapper();
      messageStream = MqttByteBuffer.fromList(const []);
      stopListening();
      listeners.add(onListen());
      return null;
    } on NoConnectionException {
      rethrow;
    } on Exception catch (error) {
      onError(error);
      rethrow;
    }
  }
}

class _TargetSecureConnection extends MqttServerSecureConnection {
  _TargetSecureConnection(
    super.context,
    super.eventBus,
    super.onBadCertificate,
    super.socketOptions,
    super.socketTimeout, {
    required this.targetAddress,
    required this.tlsHostname,
  });

  final InternetAddress targetAddress;
  final String tlsHostname;

  @override
  Future<MqttClientConnectionStatus?> connect(String server, int port) =>
      _connectSecureToTarget(port);

  @override
  Future<MqttClientConnectionStatus?> connectAuto(String server, int port) =>
      _connectSecureToTarget(port);

  Future<MqttClientConnectionStatus?> _connectSecureToTarget(int port) async {
    final tcpTimeout = socketTimeout ?? connectionTimeout;
    final description = '$tlsHostname (${targetAddress.address}):$port';
    try {
      final secureSocketFuture = () async {
        final rawSocket = await Socket.connect(
          targetAddress,
          port,
          timeout: tcpTimeout,
        );
        try {
          return await SecureSocket.secure(
            rawSocket,
            host: tlsHostname,
            context: context,
            onBadCertificate: onBadCertificate,
          );
        } catch (_) {
          rawSocket.destroy();
          rethrow;
        }
      }();

      final socket = await _guardSocketTimeout(
        secureSocketFuture,
        connectionTimeout: connectionTimeout,
        socketTimeout: socketTimeout,
        description: description,
      );
      _applyOptions(socket, socketOptions);
      client = socket;
      readWrapper = ReadWrapper();
      messageStream = MqttByteBuffer.fromList(const []);
      stopListening();
      listeners.add(onListen());
      return null;
    } on NoConnectionException {
      rethrow;
    } on Exception catch (error) {
      onError(error);
      rethrow;
    }
  }
}

class _TargetWsConnection extends MqttServerWsConnection {
  _TargetWsConnection(
    super.eventBus,
    super.socketOptions,
    super.socketTimeout, {
    required this.targetAddress,
    required this.originalHost,
    required this.useTls,
    required this.webSocketPath,
    required this.securityContext,
    this.x509BadCertificateCallback,
  });

  final InternetAddress targetAddress;
  final String originalHost;
  final bool useTls;
  final String webSocketPath;
  final SecurityContext securityContext;
  final bool Function(X509Certificate certificate)? x509BadCertificateCallback;

  @override
  Future<MqttClientConnectionStatus?> connect(String server, int port) =>
      _connectWsToTarget(port);

  @override
  Future<MqttClientConnectionStatus?> connectAuto(String server, int port) =>
      _connectWsToTarget(port);

  Future<MqttClientConnectionStatus?> _connectWsToTarget(int port) async {
    final normalized = normalizeBrokerHost(originalHost);
    final uriString = normalized.buildWebSocketUri(
      useTls: useTls,
      port: port,
      path: webSocketPath,
    );

    final httpClient = HttpClient(context: securityContext);
    if (x509BadCertificateCallback != null) {
      httpClient.badCertificateCallback = (cert, _, __) {
        return x509BadCertificateCallback!(cert);
      };
    }
    if (connectionTimeout != null) {
      httpClient.connectionTimeout = connectionTimeout;
    }

    httpClient.connectionFactory = (uri, proxyHost, proxyPort) async {
      final rawTask = await Socket.startConnect(targetAddress, port);
      var cancelled = false;

      if (uri.scheme != 'https') {
        return ConnectionTask.fromSocket(
          rawTask.socket,
          rawTask.cancel,
        );
      }

      Socket? rawSocket;
      final securedFuture = rawTask.socket.then((socket) async {
        if (cancelled) {
          socket.destroy();
          throw const SocketException('Connection cancelled');
        }
        rawSocket = socket;
        try {
          return await SecureSocket.secure(
            socket,
            host: uri.host,
            context: securityContext,
            onBadCertificate: x509BadCertificateCallback,
          );
        } catch (_) {
          socket.destroy();
          rethrow;
        }
      });

      return ConnectionTask.fromSocket(
        securedFuture,
        () {
          cancelled = true;
          rawTask.cancel();
          rawSocket?.destroy();
        },
      );
    };

    var connected = false;
    try {
      final future = WebSocket.connect(
        uriString,
        protocols: protocols.isNotEmpty ? protocols : null,
        headers: headers,
        customClient: httpClient,
      );

      final timeout = connectionTimeout;
      final webSocket = timeout == null
          ? await future
          : await future.timeout(
              timeout,
              onTimeout: () {
                unawaited(
                  future.then((ws) => ws.close(), onError: (_) {}),
                );
                throw NoConnectionException(
                  'Connection to message broker {$uriString} '
                  '(${targetAddress.address}:$port) timed out after '
                  '${timeout.inMilliseconds}ms',
                );
              },
            );

      connected = true;
      client = webSocket;
      readWrapper = ReadWrapper();
      messageStream = MqttByteBuffer.fromList(const []);
      stopListening();
      listeners.add(onListen());
      return null;
    } on NoConnectionException {
      rethrow;
    } on Exception catch (error) {
      onError(error);
      rethrow;
    } finally {
      httpClient.close(force: !connected);
    }
  }
}
