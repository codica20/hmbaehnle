import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../models/client_settings.dart';
import 'mqtt_client_adapter.dart';
import 'mqtt_gateway.dart';

/// Creates an IO-backed [ClientMqttGateway] (Linux/Android TCP, TLS, WebSocket).
ClientMqttGateway createMqttGateway() {
  return MqttClientAdapter(_buildServerClient);
}

MqttClient _buildServerClient(ClientSettings settings, String clientId) {
  final host = settings.host.trim();
  final port = settings.effectivePort;

  if (settings.transportType == MqttTransportType.webSocket) {
    final scheme = settings.useTls ? 'wss' : 'ws';
    final path = settings.effectiveWebSocketPath;
    final wsUrl = '$scheme://$host:$port$path';
    final client = MqttServerClient.withPort(wsUrl, clientId, port);
    client.useWebSocket = true;
    // TLS for WebSockets is negotiated via the `wss://` URI scheme.
    client.secure = false;
    client.connectionTimeout = 10000;
    return client;
  }

  final client = MqttServerClient.withPort(host, clientId, port);
  client.secure = settings.useTls;
  client.connectionTimeout = 10000;
  return client;
}
