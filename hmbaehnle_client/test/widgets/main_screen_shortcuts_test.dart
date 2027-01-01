import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/client_settings.dart';
import 'package:hmbaehnle_client/src/models/runtime_state.dart';
import 'package:hmbaehnle_client/src/services/mqtt_gateway.dart';
import 'package:hmbaehnle_client/src/services/settings_repository.dart';
import 'package:hmbaehnle_client/src/state/hmbaehnle_controller.dart';
import 'package:hmbaehnle_client/src/ui/main_screen.dart';
import 'package:material_ui/material_ui.dart';

class _FakeSettingsRepository implements SettingsRepository {
  _FakeSettingsRepository(this._settings);

  ClientSettings _settings;

  @override
  Future<ClientSettings> load() async => _settings;

  @override
  Future<void> save(ClientSettings settings) async {
    _settings = settings;
  }
}

class _PublishedMessage {
  const _PublishedMessage(this.topic, this.payload);

  final String topic;
  final String payload;
}

class _FakeMqttGateway implements ClientMqttGateway {
  final StreamController<BrokerConnectionState> _connController =
      StreamController<BrokerConnectionState>.broadcast();
  final StreamController<MqttIncomingMessage> _msgController =
      StreamController<MqttIncomingMessage>.broadcast();

  BrokerConnectionState _state = BrokerConnectionState.disconnected;
  final List<_PublishedMessage> published = [];

  @override
  Stream<BrokerConnectionState> get connectionStates => _connController.stream;

  @override
  BrokerConnectionState get currentConnectionState => _state;

  @override
  Stream<MqttIncomingMessage> get messages => _msgController.stream;

  @override
  String? get lastError => null;

  @override
  Future<void> connect(ClientSettings settings) async {
    _state = BrokerConnectionState.connected;
    _connController.add(_state);
  }

  @override
  Future<void> disconnect() async {
    _state = BrokerConnectionState.disconnected;
    _connController.add(_state);
  }

  @override
  void subscribe(String topic) {}

  @override
  void unsubscribe(String topic) {}

  @override
  void publish(String topic, String payload, {bool retain = false}) {
    published.add(_PublishedMessage(topic, payload));
  }

  void emitMessage(String topic, String payload) {
    _msgController.add(MqttIncomingMessage(topic: topic, payload: payload));
  }

  @override
  Future<void> dispose() async {
    await _connController.close();
    await _msgController.close();
  }
}

void _emitDiscovery(
  _FakeMqttGateway mqtt, {
  bool includeLoco = true,
}) {
  mqtt.emitMessage(
    'homeassistant/switch/hmbaehnle/power/config',
    jsonEncode({
      'unique_id': 'hmbaehnle_central_power',
      'command_topic': 'hmbaehnle/layout/power/set',
      'state_topic': 'hmbaehnle/layout/power/state',
      'device': {
        'identifiers': ['hmbaehnle_central'],
        'manufacturer': 'HmBaehnle',
      },
    }),
  );
  mqtt.emitMessage(
    'homeassistant/button/hmbaehnle/emergency_stop/config',
    jsonEncode({
      'unique_id': 'hmbaehnle_central_emergency_stop',
      'command_topic': 'hmbaehnle/layout/emergency_stop/set',
      'payload_press': 'PRESS',
      'device': {
        'identifiers': ['hmbaehnle_central'],
        'manufacturer': 'HmBaehnle',
      },
    }),
  );
  if (includeLoco) {
    mqtt.emitMessage(
      'homeassistant/number/hmbaehnle/loco_3_speed/config',
      jsonEncode({
        'unique_id': 'hmbaehnle_loco_3_speed',
        'command_topic': 'hmbaehnle/loco/3/speed/set',
        'state_topic': 'hmbaehnle/loco/3/speed/state',
        'min': -14,
        'max': 14,
        'device': {
          'identifiers': ['hmbaehnle_loco_3'],
          'name': 'BR 218',
          'manufacturer': 'HmBaehnle',
        },
      }),
    );
  }
}

void main() {
  testWidgets('handles +, -, numpad keys, and space for emergency stop', (
    tester,
  ) async {
    final mqtt = _FakeMqttGateway();
    final controller = HmBaehnleController(
      settingsRepository:
          _FakeSettingsRepository(const ClientSettings(host: '127.0.0.1')),
      mqttGateway: mqtt,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    _emitDiscovery(mqtt);
    mqtt.emitMessage('hmbaehnle/availability', 'online');
    mqtt.emitMessage('hmbaehnle/layout/power/state', 'ON');
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(home: MainScreen(controller: controller)),
    );
    await tester.pump();

    // + (main keyboard) and numpad +
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.add,
      physicalKey: PhysicalKeyboardKey.equal,
    );
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.add,
      physicalKey: PhysicalKeyboardKey.equal,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.numpadAdd);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.numpadAdd);

    // - (main keyboard) and numpad -
    await tester.sendKeyDownEvent(LogicalKeyboardKey.minus);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.minus);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.numpadSubtract);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.numpadSubtract);

    // Space triggers emergency stop once (repeat ignored)
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);

    expect(
      mqtt.published.map((m) => '${m.topic}=${m.payload}'),
      equals([
        'hmbaehnle/loco/3/speed/set=1',
        'hmbaehnle/loco/3/speed/set=2',
        'hmbaehnle/loco/3/speed/set=1',
        'hmbaehnle/loco/3/speed/set=0',
        'hmbaehnle/layout/emergency_stop/set=PRESS',
      ]),
    );
  });

  testWidgets('space triggers emergency stop without selected locomotive', (
    tester,
  ) async {
    final mqtt = _FakeMqttGateway();
    final controller = HmBaehnleController(
      settingsRepository:
          _FakeSettingsRepository(const ClientSettings(host: '127.0.0.1')),
      mqttGateway: mqtt,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    _emitDiscovery(mqtt, includeLoco: false);
    mqtt.emitMessage('hmbaehnle/availability', 'online');
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(home: MainScreen(controller: controller)),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);

    expect(
      mqtt.published.map((m) => '${m.topic}=${m.payload}'),
      equals(['hmbaehnle/layout/emergency_stop/set=PRESS']),
    );
  });

  testWidgets('ignores shortcuts when controls are locked or settings dialog is open', (
    tester,
  ) async {
    final mqtt = _FakeMqttGateway();
    final controller = HmBaehnleController(
      settingsRepository:
          _FakeSettingsRepository(const ClientSettings(host: '127.0.0.1')),
      mqttGateway: mqtt,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    _emitDiscovery(mqtt);
    mqtt.emitMessage('hmbaehnle/availability', 'online');
    mqtt.emitMessage('hmbaehnle/layout/power/state', 'OFF');
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(home: MainScreen(controller: controller)),
    );
    await tester.pump();

    // Locked power -> +/- ignored
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.add,
      physicalKey: PhysicalKeyboardKey.equal,
    );
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.add,
      physicalKey: PhysicalKeyboardKey.equal,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.minus);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.minus);
    expect(mqtt.published, isEmpty);

    // Open settings dialog -> space, +, - must not trigger layout/loco commands
    mqtt.emitMessage('hmbaehnle/layout/power/state', 'ON');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('open-settings-button')));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.add,
      physicalKey: PhysicalKeyboardKey.equal,
    );
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.add,
      physicalKey: PhysicalKeyboardKey.equal,
    );
    expect(mqtt.published, isEmpty);
  });
}
