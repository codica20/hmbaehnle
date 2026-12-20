import 'dart:async';
import 'dart:convert';

import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import 'config.dart';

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

/// Production [MqttGateway] backed by `package:mqtt_client`.
class MqttClientGateway implements MqttGateway {
  MqttClientGateway({
    required this.config,
    required this.availabilityTopic,
    this.onLog,
  }) : _client = MqttServerClient.withPort(
          config.host,
          config.clientId,
          config.port,
        );

  final MqttConfig config;
  final String availabilityTopic;
  final void Function(String message)? onLog;

  final MqttServerClient _client;
  final StreamController<MqttIncomingMessage> _messagesController =
      StreamController<MqttIncomingMessage>.broadcast();
  final StreamController<void> _reconnectedController =
      StreamController<void>.broadcast();

  StreamSubscription<List<MqttReceivedMessage<MqttMessage?>>>? _updatesSub;
  bool _disposed = false;

  @override
  bool get isConnected =>
      _client.connectionStatus?.state == MqttConnectionState.connected;

  @override
  Stream<MqttIncomingMessage> get messages => _messagesController.stream;

  @override
  Stream<void> get onReconnected => _reconnectedController.stream;

  @override
  Future<void> connect() async {
    if (_disposed) {
      throw StateError('MqttClientGateway has been disposed.');
    }

    _client.logging(on: false);
    _client.setProtocolV311();
    _client.keepAlivePeriod = 20;
    _client.autoReconnect = true;
    _client.resubscribeOnAutoReconnect = false;
    _client.secure = config.tls;

    _client.onAutoReconnect = () {
      onLog?.call('MQTT connection lost; attempting auto-reconnect...');
    };
    _client.onAutoReconnected = () {
      onLog?.call('MQTT auto-reconnected.');
      if (!_reconnectedController.isClosed) {
        _reconnectedController.add(null);
      }
    };
    _client.onDisconnected = () {
      onLog?.call('MQTT disconnected.');
    };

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
    _client.connectionMessage = connMsg;

    onLog?.call(
      'Connecting to MQTT broker ${config.host}:${config.port} '
      '(tls: ${config.tls})...',
    );

    final status = await _client.connect();
    if (status?.state != MqttConnectionState.connected) {
      _client.disconnect();
      throw StateError(
        'MQTT connection failed: ${status?.state} (${status?.returnCode})',
      );
    }

    await _updatesSub?.cancel();
    _updatesSub = _client.updates?.listen((events) {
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

    onLog?.call('Connected to MQTT broker.');
  }

  @override
  Future<void> disconnect() async {
    await _updatesSub?.cancel();
    _updatesSub = null;
    if (isConnected) {
      _client.disconnect();
    }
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
    final builder = MqttClientPayloadBuilder()..addUTF8String(payload);
    _client.publishMessage(
      topic,
      MqttQos.atLeastOnce,
      builder.payload!,
      retain: retain,
    );
  }

  @override
  void subscribe(String topic) {
    _client.subscribe(topic, MqttQos.atLeastOnce);
  }

  @override
  void unsubscribe(String topic) {
    _client.unsubscribe(topic);
  }
}
