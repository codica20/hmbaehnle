import '../models/client_settings.dart';
import '../models/runtime_state.dart';

/// Inbound MQTT message delivered by [ClientMqttGateway].
class MqttIncomingMessage {
  const MqttIncomingMessage({
    required this.topic,
    required this.payload,
  });

  final String topic;
  final String payload;
}

/// Abstract MQTT client interface decoupling controller logic from `mqtt_client`.
abstract interface class ClientMqttGateway {
  Stream<BrokerConnectionState> get connectionStates;

  BrokerConnectionState get currentConnectionState;

  Stream<MqttIncomingMessage> get messages;

  String? get lastError;

  Future<void> connect(ClientSettings settings);

  Future<void> disconnect();

  void subscribe(String topic);

  void unsubscribe(String topic);

  void publish(String topic, String payload, {bool retain = false});

  Future<void> dispose();
}
