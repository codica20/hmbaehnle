import 'mqtt_gateway.dart';

/// Fallback stub when neither `dart:io` nor web libraries are available.
ClientMqttGateway createMqttGateway() {
  throw UnsupportedError('MQTT wird auf dieser Plattform nicht unterstützt.');
}
