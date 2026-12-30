import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hmbaehnle_mqtt_io/hmbaehnle_mqtt_io.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import 'config.dart';

/// Signature for building the default [MqttClient] for a normalized host/IP.
typedef ServerMqttClientFactory = MqttClient Function(
  MqttConfig config,
  String host,
  String clientId,
  int connectionTimeoutMs,
);

/// Signature for building an [MqttClient] targeting a pre-resolved [InternetAddress]
/// while preserving [originalHost] for TLS SNI and certificate verification.
typedef ServerResolvedMqttClientFactory = MqttClient Function(
  MqttConfig config,
  InternetAddress target,
  String originalHost,
  String clientId,
  int connectionTimeoutMs,
);

/// Decoded inbound MQTT message.
class MqttIncomingMessage {
  const MqttIncomingMessage({
    required this.topic,
    required this.payload,
    this.retain = false,
  });

  final String topic;
  final String payload;
  final bool retain;
}

/// Abstract MQTT client interface to decouple [ServerBridge] from `mqtt_client`.
abstract interface class MqttGateway {
  bool get isConnected;

  Stream<MqttIncomingMessage> get messages;

  /// Emits whenever the gateway successfully reconnects after a drop.
  Stream<void> get onReconnected;

  Future<void> connect();

  Future<void> disconnect();

  void publish(String topic, String payload, {bool retain = false});

  void subscribe(String topic);

  void unsubscribe(String topic);
}

/// Production [MqttGateway] backed by `package:mqtt_client` with host
/// normalization and IPv6 „Fallback on Failure“ resolution.
class MqttClientGateway implements MqttGateway {
  MqttClientGateway({
    required this.config,
    required this.availabilityTopic,
    this.onLog,
    Ipv6Lookup? lookupIpv6,
    ServerMqttClientFactory? buildDefaultClient,
    ServerResolvedMqttClientFactory? buildResolvedClient,
    this.reconnectDelay = const Duration(seconds: 3),
    this.connectionTimeoutMs = 10000,
  })  : _lookupIpv6 = lookupIpv6,
        _buildDefaultClient = buildDefaultClient ?? _defaultBuildServerClient,
        _buildResolvedClient =
            buildResolvedClient ?? _defaultBuildTargetServerClient;

  final MqttConfig config;
  final String availabilityTopic;
  final void Function(String message)? onLog;
  final Duration reconnectDelay;
  final int connectionTimeoutMs;

  final Ipv6Lookup? _lookupIpv6;
  final ServerMqttClientFactory _buildDefaultClient;
  final ServerResolvedMqttClientFactory _buildResolvedClient;

  final StreamController<MqttIncomingMessage> _messagesController =
      StreamController<MqttIncomingMessage>.broadcast();
  final StreamController<void> _reconnectedController =
      StreamController<void>.broadcast();

  MqttClient? _client;
  StreamSubscription<List<MqttReceivedMessage<MqttMessage?>>>? _updatesSub;
  Timer? _reconnectTimer;
  bool _usingFallback = false;
  bool _manualDisconnect = false;
  bool _disposed = false;
  int _sessionId = 0;

  @override
  bool get isConnected =>
      _client?.connectionStatus?.state == MqttConnectionState.connected;

  /// Exposed for diagnostics/testing: whether the active connection uses IPv6 fallback.
  bool get isUsingIpv6Fallback => _usingFallback;

  @override
  Stream<MqttIncomingMessage> get messages => _messagesController.stream;

  @override
  Stream<void> get onReconnected => _reconnectedController.stream;

  @override
  Future<void> connect() async {
    if (_disposed) {
      throw StateError('MqttClientGateway has been disposed.');
    }

    final sessionId = ++_sessionId;
    _cancelReconnectTimer();
    _manualDisconnect = false;
    _usingFallback = false;
    await _detachActiveClient();

    if (!_isActiveSession(sessionId)) {
      return;
    }

    await _establishConnection(sessionId, isReconnect: false);
  }

  Future<void> _establishConnection(
    int sessionId, {
    required bool isReconnect,
  }) async {
    onLog?.call(
      'Connecting to MQTT broker ${config.host}:${config.port} '
      '(tls: ${config.tls})...',
    );

    try {
      final result = await connectWithIpv6Fallback<MqttClient>(
        host: config.host,
        lookupIpv6: _lookupIpv6,
        isCancelled: () => !_isActiveSession(sessionId),
        onLog: onLog,
        connectDefault: (normalized) async {
          final client = _buildDefaultClient(
            config,
            normalized.host,
            config.clientId,
            connectionTimeoutMs,
          );
          return _connectCandidate(client, autoReconnect: true);
        },
        connectResolved: (target, originalHost) async {
          final client = _buildResolvedClient(
            config,
            target,
            originalHost,
            config.clientId,
            connectionTimeoutMs,
          );
          return _connectCandidate(client, autoReconnect: false);
        },
      );

      if (!_isActiveSession(sessionId)) {
        _safeDisconnect(result.value);
        return;
      }

      _usingFallback = result.usedIpv6Fallback;
      await _attachClient(
        result.value,
        sessionId,
        managedFallback: result.usedIpv6Fallback,
      );

      if (isReconnect) {
        onLog?.call('MQTT reconnected.');
        if (!_reconnectedController.isClosed) {
          _reconnectedController.add(null);
        }
      } else {
        onLog?.call(
          'Connected to MQTT broker'
          '${result.usedIpv6Fallback ? ' (via IPv6 fallback)' : ''}.',
        );
      }
    } on FallbackCancelledException {
      return;
    } catch (error) {
      if (!_isActiveSession(sessionId)) {
        return;
      }
      if (isReconnect) {
        onLog?.call(
          'MQTT reconnect failed ($error); retrying in '
          '${reconnectDelay.inMilliseconds}ms...',
        );
        _scheduleReconnect(sessionId);
        return;
      }
      rethrow;
    }
  }

  Future<MqttClient> _connectCandidate(
    MqttClient client, {
    required bool autoReconnect,
  }) async {
    client.logging(on: false);
    client.setProtocolV311();
    client.keepAlivePeriod = 20;
    client.autoReconnect = autoReconnect;
    client.resubscribeOnAutoReconnect = false;
    client.connectionMessage = _buildConnectMessage();

    try {
      final status = await client.connect();
      if (status?.state != MqttConnectionState.connected) {
        _safeDisconnect(client);
        throw StateError(
          'MQTT connection failed: ${status?.state} (${status?.returnCode})',
        );
      }
      return client;
    } catch (_) {
      _safeDisconnect(client);
      rethrow;
    }
  }

  MqttConnectMessage _buildConnectMessage() {
    var connMsg = MqttConnectMessage()
        .withClientIdentifier(config.clientId)
        .startClean()
        .withWillTopic(availabilityTopic)
        .withWillMessage('offline')
        .withWillQos(MqttQos.atLeastOnce)
        .withWillRetain();

    if (config.username != null) {
      connMsg = connMsg.authenticateAs(
        config.username!,
        config.password ?? '',
      );
    }
    return connMsg;
  }

  Future<void> _attachClient(
    MqttClient client,
    int sessionId, {
    required bool managedFallback,
  }) async {
    _client = client;

    if (managedFallback) {
      client.onDisconnected = () {
        if (!_isActiveSession(sessionId)) {
          return;
        }
        onLog?.call(
          'MQTT connection lost (IPv6 fallback); '
          're-resolving and reconnecting...',
        );
        unawaited(_restartWithFreshResolution(sessionId));
      };
    } else {
      client.onAutoReconnect = () {
        onLog?.call('MQTT connection lost; attempting auto-reconnect...');
      };
      client.onAutoReconnected = () {
        onLog?.call('MQTT auto-reconnected.');
        if (!_reconnectedController.isClosed) {
          _reconnectedController.add(null);
        }
      };
      client.onDisconnected = () {
        onLog?.call('MQTT disconnected.');
      };
    }

    await _updatesSub?.cancel();
    _updatesSub = client.updates?.listen((events) {
      for (final event in events) {
        final message = event.payload;
        if (message is MqttPublishMessage) {
          final text = utf8.decode(
            message.payload.message,
            allowMalformed: true,
          );
          if (!_messagesController.isClosed) {
            _messagesController.add(
              MqttIncomingMessage(
                topic: event.topic,
                payload: text,
                retain: message.header?.retain ?? false,
              ),
            );
          }
        }
      }
    });
  }

  Future<void> _restartWithFreshResolution(int sessionId) async {
    await _detachActiveClient();
    if (!_isActiveSession(sessionId)) {
      return;
    }
    _scheduleReconnect(sessionId);
  }

  void _scheduleReconnect(int sessionId) {
    _cancelReconnectTimer();
    if (!_isActiveSession(sessionId)) {
      return;
    }
    _reconnectTimer = Timer(reconnectDelay, () {
      if (!_isActiveSession(sessionId)) {
        return;
      }
      unawaited(_establishConnection(sessionId, isReconnect: true));
    });
  }

  void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  Future<void> _detachActiveClient() async {
    await _updatesSub?.cancel();
    _updatesSub = null;
    final client = _client;
    _client = null;
    if (client != null) {
      client.autoReconnect = false;
      client.onDisconnected = null;
      client.onAutoReconnect = null;
      client.onAutoReconnected = null;
      _safeDisconnect(client);
    }
  }

  @override
  Future<void> disconnect() async {
    _sessionId++;
    _manualDisconnect = true;
    _usingFallback = false;
    _cancelReconnectTimer();
    await _detachActiveClient();
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await disconnect();
    await _messagesController.close();
    await _reconnectedController.close();
  }

  @override
  void publish(String topic, String payload, {bool retain = false}) {
    final client = _client;
    if (client == null ||
        client.connectionStatus?.state != MqttConnectionState.connected) {
      return;
    }
    final builder = MqttClientPayloadBuilder()..addUTF8String(payload);
    client.publishMessage(
      topic,
      MqttQos.atLeastOnce,
      builder.payload!,
      retain: retain,
    );
  }

  @override
  void subscribe(String topic) {
    final client = _client;
    if (client == null ||
        client.connectionStatus?.state != MqttConnectionState.connected) {
      return;
    }
    client.subscribe(topic, MqttQos.atLeastOnce);
  }

  @override
  void unsubscribe(String topic) {
    final client = _client;
    if (client == null ||
        client.connectionStatus?.state != MqttConnectionState.connected) {
      return;
    }
    client.unsubscribe(topic);
  }

  bool _isActiveSession(int sessionId) =>
      !_disposed && !_manualDisconnect && sessionId == _sessionId;

  static void _safeDisconnect(MqttClient client) {
    try {
      if (client.connectionStatus?.state == MqttConnectionState.connected) {
        client.disconnect();
      }
    } catch (_) {
      // Ignore secondary errors while tearing down a failed/dropped client.
    }
  }
}

MqttClient _defaultBuildServerClient(
  MqttConfig config,
  String host,
  String clientId,
  int connectionTimeoutMs,
) {
  return MqttServerClient.withPort(host, clientId, config.port)
    ..secure = config.tls
    ..connectionTimeout = connectionTimeoutMs;
}

MqttClient _defaultBuildTargetServerClient(
  MqttConfig config,
  InternetAddress target,
  String originalHost,
  String clientId,
  int connectionTimeoutMs,
) {
  return TargetMqttServerClient(
    targetAddress: target,
    originalHost: originalHost,
    port: config.port,
    clientIdentifier: clientId,
    secure: config.tls,
    maxConnectionAttempts: 1,
    connectionTimeout: connectionTimeoutMs,
  );
}
