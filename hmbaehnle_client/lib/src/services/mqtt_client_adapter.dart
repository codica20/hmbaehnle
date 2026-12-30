import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:mqtt_client/mqtt_client.dart';

import '../models/client_settings.dart';
import '../models/runtime_state.dart';
import 'mqtt_gateway.dart';

/// Factory signature creating a platform-specific [MqttClient] from [ClientSettings].
typedef MqttClientBuilder = MqttClient Function(
  ClientSettings settings,
  String clientId,
);

/// Shared [ClientMqttGateway] implementation delegating client construction.
class MqttClientAdapter implements ClientMqttGateway {
  MqttClientAdapter(
    this._buildClient, {
    this.enableAutoReconnect = true,
  });

  final MqttClientBuilder _buildClient;
  final bool enableAutoReconnect;

  final StreamController<BrokerConnectionState> _connectionController =
      StreamController<BrokerConnectionState>.broadcast();
  final StreamController<MqttIncomingMessage> _messagesController =
      StreamController<MqttIncomingMessage>.broadcast();

  MqttClient? _client;
  StreamSubscription<List<MqttReceivedMessage<MqttMessage?>>>? _updatesSub;
  BrokerConnectionState _currentState = BrokerConnectionState.disconnected;
  String? _lastError;
  bool _manualDisconnect = false;
  bool _disposed = false;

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

    await disconnect();
    _manualDisconnect = false;
    _lastError = null;
    _setConnectionState(BrokerConnectionState.connecting);

    final clientId = _generateClientId();
    late final MqttClient client;
    try {
      client = _buildClient(settings, clientId);
    } catch (error) {
      _lastError = error.toString();
      _setConnectionState(BrokerConnectionState.error);
      rethrow;
    }

    client.logging(on: false);
    client.setProtocolV311();
    client.keepAlivePeriod = 20;
    client.autoReconnect = enableAutoReconnect;
    client.resubscribeOnAutoReconnect = enableAutoReconnect;

    client.onAutoReconnect = () {
      if (!_manualDisconnect) {
        _setConnectionState(BrokerConnectionState.reconnecting);
      }
    };
    client.onAutoReconnected = () {
      _lastError = null;
      _setConnectionState(BrokerConnectionState.connected);
    };
    client.onDisconnected = () {
      if (_manualDisconnect) {
        _setConnectionState(BrokerConnectionState.disconnected);
      } else if (_currentState != BrokerConnectionState.error &&
          _currentState != BrokerConnectionState.reconnecting) {
        _setConnectionState(BrokerConnectionState.disconnected);
      }
    };

    var connMsg = MqttConnectMessage()
        .withClientIdentifier(clientId)
        .startClean();

    final username = settings.username?.trim();
    if (username != null && username.isNotEmpty) {
      connMsg = connMsg.authenticateAs(username, settings.password ?? '');
    }
    client.connectionMessage = connMsg;

    _client = client;

    try {
      final status = await client.connect();
      if (status?.state != MqttConnectionState.connected) {
        final message =
            'MQTT-Verbindung fehlgeschlagen (${status?.returnCode ?? status?.state})';
        _lastError = message;
        client.disconnect();
        _client = null;
        _setConnectionState(BrokerConnectionState.error);
        throw StateError(message);
      }
    } catch (error) {
      _lastError ??= error.toString();
      if (_client == client) {
        _client = null;
      }
      _setConnectionState(BrokerConnectionState.error);
      rethrow;
    }

    await _updatesSub?.cancel();
    _updatesSub = client.updates?.listen((events) {
      for (final event in events) {
        final msg = event.payload;
        if (msg is MqttPublishMessage) {
          final text = utf8.decode(
            msg.payload.message,
            allowMalformed: true,
          );
          if (!_messagesController.isClosed) {
            _messagesController.add(
              MqttIncomingMessage(topic: event.topic, payload: text),
            );
          }
        }
      }
    });

    _lastError = null;
    _setConnectionState(BrokerConnectionState.connected);
  }

  @override
  Future<void> disconnect() async {
    _manualDisconnect = true;
    await _updatesSub?.cancel();
    _updatesSub = null;
    final client = _client;
    _client = null;
    if (client != null) {
      client.autoReconnect = false;
      client.disconnect();
    }
    if (!_disposed) {
      _setConnectionState(BrokerConnectionState.disconnected);
    }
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
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await disconnect();
    await _connectionController.close();
    await _messagesController.close();
  }

  void _setConnectionState(BrokerConnectionState next) {
    if (_currentState == next || _disposed) {
      return;
    }
    _currentState = next;
    if (!_connectionController.isClosed) {
      _connectionController.add(next);
    }
  }

  static String _generateClientId() {
    final randomPart = Random().nextInt(0xFFFFFF).toRadixString(16);
    final timePart = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    return 'hmbaehnle_client_${timePart}_$randomPart';
  }
}
