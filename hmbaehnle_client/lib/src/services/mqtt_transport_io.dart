import 'dart:async';
import 'dart:io';

import 'package:hmbaehnle_mqtt_io/hmbaehnle_mqtt_io.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../models/client_settings.dart';
import '../models/runtime_state.dart';
import 'mqtt_client_adapter.dart';
import 'mqtt_gateway.dart';

export 'package:hmbaehnle_mqtt_io/hmbaehnle_mqtt_io.dart' show Ipv6Lookup;

/// Signature for constructing the default [MqttClient] for a hostname/IP.
typedef MqttClientFactory = MqttClient Function(
  ClientSettings settings,
  String clientId,
);

/// Signature for constructing an [MqttClient] targeting a resolved [InternetAddress]
/// while preserving [originalHost] for TLS SNI, cert verification, and HTTP `Host`.
typedef ResolvedMqttClientFactory = MqttClient Function(
  ClientSettings settings,
  String clientId,
  InternetAddress target,
  String originalHost,
);

/// Creates an IO-backed [ClientMqttGateway] (Linux/Android TCP, TLS, WebSocket)
/// with automatic IPv6 „Fallback on Failure“ resolution.
ClientMqttGateway createMqttGateway() {
  return FallbackMqttGateway();
}

/// IO-backed [ClientMqttGateway] that tries the standard hostname connection first
/// and, on resolution/reachability failures, falls back to explicit IPv6 lookup.
///
/// When connected via the IPv6 fallback, reconnects re-run full resolution
/// instead of reusing a potentially stale IPv6 literal.
class FallbackMqttGateway implements ClientMqttGateway {
  FallbackMqttGateway({
    Ipv6Lookup? lookupIpv6,
    MqttClientFactory? buildDefaultClient,
    ResolvedMqttClientFactory? buildResolvedClient,
    this.reconnectDelay = const Duration(seconds: 3),
  })  : _lookupIpv6 = lookupIpv6,
        _buildDefaultClient = buildDefaultClient ?? _buildServerClient,
        _buildResolvedClient = buildResolvedClient ?? _buildTargetServerClient;

  final Ipv6Lookup? _lookupIpv6;
  final MqttClientFactory _buildDefaultClient;
  final ResolvedMqttClientFactory _buildResolvedClient;
  final Duration reconnectDelay;

  final StreamController<BrokerConnectionState> _connectionController =
      StreamController<BrokerConnectionState>.broadcast();
  final StreamController<MqttIncomingMessage> _messagesController =
      StreamController<MqttIncomingMessage>.broadcast();

  MqttClientAdapter? _activeAdapter;
  StreamSubscription<BrokerConnectionState>? _stateSub;
  StreamSubscription<MqttIncomingMessage>? _messageSub;
  Timer? _reconnectTimer;

  ClientSettings? _lastSettings;
  BrokerConnectionState _currentState = BrokerConnectionState.disconnected;
  String? _lastError;
  bool _usingFallback = false;
  bool _manualDisconnect = false;
  bool _disposed = false;
  int _sessionId = 0;

  @override
  Stream<BrokerConnectionState> get connectionStates =>
      _connectionController.stream;

  @override
  BrokerConnectionState get currentConnectionState => _currentState;

  @override
  Stream<MqttIncomingMessage> get messages => _messagesController.stream;

  @override
  String? get lastError => _lastError;

  @override
  Future<void> connect(ClientSettings settings) async {
    if (_disposed) {
      throw StateError('ClientMqttGateway wurde bereits beendet.');
    }
    if (!settings.hasValidBrokerHost) {
      throw ArgumentError('Broker-Host darf nicht leer sein.');
    }

    final sessionId = ++_sessionId;
    _cancelReconnectTimer();
    _manualDisconnect = false;
    _usingFallback = false;
    _lastSettings = settings;
    _lastError = null;
    await _detachActiveAdapter();

    if (!_isActiveSession(sessionId)) {
      return;
    }
    _setConnectionState(BrokerConnectionState.connecting);

    await _establishConnection(settings, sessionId, isReconnect: false);
  }

  Future<void> _establishConnection(
    ClientSettings settings,
    int sessionId, {
    required bool isReconnect,
  }) async {
    try {
      final result = await connectWithIpv6Fallback<MqttClientAdapter>(
        host: settings.host,
        lookupIpv6: _lookupIpv6,
        isCancelled: () => !_isActiveSession(sessionId),
        connectDefault: (_) async {
          final adapter = MqttClientAdapter(
            (s, id) => _buildDefaultClient(s, id),
            enableAutoReconnect: true,
          );
          try {
            await adapter.connect(settings);
            return adapter;
          } catch (_) {
            await adapter.dispose();
            rethrow;
          }
        },
        connectResolved: (target, originalHost) async {
          final adapter = MqttClientAdapter(
            (s, id) => _buildResolvedClient(s, id, target, originalHost),
            // Disable mqtt_client's cached-IP autoReconnect so drops re-resolve DNS.
            enableAutoReconnect: false,
          );
          try {
            await adapter.connect(settings);
            return adapter;
          } catch (_) {
            await adapter.dispose();
            rethrow;
          }
        },
      );

      if (!_isActiveSession(sessionId)) {
        await result.value.dispose();
        return;
      }

      _usingFallback = result.usedIpv6Fallback;
      _attachAdapter(
        result.value,
        sessionId,
        managedFallback: result.usedIpv6Fallback,
      );
      _lastError = null;
      _setConnectionState(BrokerConnectionState.connected);
    } on FallbackCancelledException {
      return;
    } catch (error, stackTrace) {
      if (!_isActiveSession(sessionId)) {
        return;
      }
      _failOrScheduleReconnect(
        error,
        stackTrace,
        isReconnect: isReconnect,
        sessionId: sessionId,
      );
    }
  }

  void _failOrScheduleReconnect(
    Object error,
    StackTrace stackTrace, {
    required bool isReconnect,
    required int sessionId,
  }) {
    _lastError = error.toString();
    if (isReconnect) {
      _setConnectionState(BrokerConnectionState.reconnecting);
      _scheduleReconnect(sessionId);
      return;
    }
    _setConnectionState(BrokerConnectionState.error);
    Error.throwWithStackTrace(error, stackTrace);
  }

  void _attachAdapter(
    MqttClientAdapter adapter,
    int sessionId, {
    required bool managedFallback,
  }) {
    _activeAdapter = adapter;
    _messageSub = adapter.messages.listen((message) {
      if (!_disposed && !_messagesController.isClosed) {
        _messagesController.add(message);
      }
    });
    _stateSub = adapter.connectionStates.listen((next) {
      if (!_isActiveSession(sessionId)) {
        return;
      }
      if (managedFallback) {
        if (next == BrokerConnectionState.disconnected ||
            next == BrokerConnectionState.error) {
          if (_manualDisconnect) {
            _setConnectionState(BrokerConnectionState.disconnected);
            return;
          }
          _setConnectionState(BrokerConnectionState.reconnecting);
          unawaited(_restartWithFreshResolution(sessionId));
        } else if (next == BrokerConnectionState.connected) {
          _lastError = null;
          _setConnectionState(BrokerConnectionState.connected);
        }
        return;
      }

      if (next == BrokerConnectionState.error) {
        _lastError = adapter.lastError;
      } else if (next == BrokerConnectionState.connected) {
        _lastError = null;
      }
      _setConnectionState(next);
    });
  }

  Future<void> _restartWithFreshResolution(int sessionId) async {
    await _detachActiveAdapter();
    if (!_isActiveSession(sessionId) || _manualDisconnect) {
      return;
    }
    _scheduleReconnect(sessionId);
  }

  void _scheduleReconnect(int sessionId) {
    _cancelReconnectTimer();
    final settings = _lastSettings;
    if (settings == null || !_isActiveSession(sessionId) || _manualDisconnect) {
      return;
    }
    _reconnectTimer = Timer(reconnectDelay, () {
      if (!_isActiveSession(sessionId) || _manualDisconnect) {
        return;
      }
      unawaited(
        _establishConnection(settings, sessionId, isReconnect: true),
      );
    });
  }

  void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  Future<void> _detachActiveAdapter() async {
    await _stateSub?.cancel();
    _stateSub = null;
    await _messageSub?.cancel();
    _messageSub = null;
    final adapter = _activeAdapter;
    _activeAdapter = null;
    if (adapter != null) {
      await adapter.dispose();
    }
  }

  @override
  Future<void> disconnect() async {
    _sessionId++;
    _manualDisconnect = true;
    _usingFallback = false;
    _cancelReconnectTimer();
    await _detachActiveAdapter();
    if (!_disposed) {
      _setConnectionState(BrokerConnectionState.disconnected);
    }
  }

  @override
  void subscribe(String topic) {
    _activeAdapter?.subscribe(topic);
  }

  @override
  void unsubscribe(String topic) {
    _activeAdapter?.unsubscribe(topic);
  }

  @override
  void publish(String topic, String payload, {bool retain = false}) {
    _activeAdapter?.publish(topic, payload, retain: retain);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await disconnect();
    await _connectionController.close();
    await _messagesController.close();
  }

  /// Exposed for diagnostics/testing: whether the active connection uses IPv6 fallback.
  bool get isUsingIpv6Fallback => _usingFallback;

  bool _isActiveSession(int sessionId) =>
      !_disposed && !_manualDisconnect && sessionId == _sessionId;

  void _setConnectionState(BrokerConnectionState next) {
    if (_currentState == next || _disposed) {
      return;
    }
    _currentState = next;
    if (!_connectionController.isClosed) {
      _connectionController.add(next);
    }
  }
}

MqttClient _buildServerClient(ClientSettings settings, String clientId) {
  final normalized = normalizeBrokerHost(settings.host);
  final port = settings.effectivePort;

  if (settings.transportType == MqttTransportType.webSocket) {
    final wsUrl = normalized.buildWebSocketUri(
      useTls: settings.useTls,
      port: port,
      path: settings.effectiveWebSocketPath,
    );
    final client = MqttServerClient.withPort(wsUrl, clientId, port);
    client.useWebSocket = true;
    // TLS for WebSockets is negotiated via the `wss://` URI scheme.
    client.secure = false;
    client.connectionTimeout = 10000;
    return client;
  }

  final client = MqttServerClient.withPort(normalized.host, clientId, port);
  client.secure = settings.useTls;
  client.connectionTimeout = 10000;
  return client;
}

MqttClient _buildTargetServerClient(
  ClientSettings settings,
  String clientId,
  InternetAddress target,
  String originalHost,
) {
  return TargetMqttServerClient(
    targetAddress: target,
    originalHost: originalHost,
    port: settings.effectivePort,
    clientIdentifier: clientId,
    useWebSocket: settings.transportType == MqttTransportType.webSocket,
    webSocketPath: settings.effectiveWebSocketPath,
    secure: settings.useTls,
    maxConnectionAttempts: 1,
    connectionTimeout: 10000,
  );
}
