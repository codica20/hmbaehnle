import 'package:mqtt_client/mqtt_browser_client.dart';
import 'package:mqtt_client/mqtt_client.dart';

import '../models/client_settings.dart';
import 'mqtt_client_adapter.dart';
import 'mqtt_gateway.dart';

/// Creates a browser-backed [ClientMqttGateway] using MQTT over WebSockets.
ClientMqttGateway createMqttGateway() {
  return MqttClientAdapter(_buildBrowserClient);
}

MqttClient _buildBrowserClient(ClientSettings settings, String clientId) {
  if (settings.transportType != MqttTransportType.webSocket) {
    throw UnsupportedError(
      'Im Web-Browser ist nur MQTT über WebSocket (ws:// / wss://) möglich.',
    );
  }

  final host = settings.host.trim();
  final port = settings.effectivePort;
  final scheme = settings.useTls ? 'wss' : 'ws';
  final path = settings.effectiveWebSocketPath;
  final wsUrl = '$scheme://$host:$port$path';

  return MqttBrowserClient.withPort(wsUrl, clientId, port);
}
