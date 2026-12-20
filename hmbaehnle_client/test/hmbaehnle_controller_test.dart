import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hmbaehnle_client/src/models/client_settings.dart';
import 'package:hmbaehnle_client/src/models/runtime_state.dart';
import 'package:hmbaehnle_client/src/services/mqtt_gateway.dart';
import 'package:hmbaehnle_client/src/services/settings_repository.dart';
import 'package:hmbaehnle_client/src/state/hmbaehnle_controller.dart';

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

class _PublishedRecord {
  const _PublishedRecord(this.topic, this.payload, this.retain);

  final String topic;
  final String payload;
  final bool retain;
}

class _FakeMqttGateway implements ClientMqttGateway {
  final StreamController<BrokerConnectionState> _connController =
      StreamController<BrokerConnectionState>.broadcast();
  final StreamController<MqttIncomingMessage> _msgController =
      StreamController<MqttIncomingMessage>.broadcast();

  BrokerConnectionState _state = BrokerConnectionState.disconnected;
  final List<String> subscribedTopics = [];
  final List<String> unsubscribedTopics = [];
  final List<_PublishedRecord> published = [];
  ClientSettings? lastConnectSettings;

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
    lastConnectSettings = settings;
    _state = BrokerConnectionState.connected;
    _connController.add(_state);
  }

  @override
  Future<void> disconnect() async {
    _state = BrokerConnectionState.disconnected;
    _connController.add(_state);
  }

  @override
  void subscribe(String topic) {
    subscribedTopics.add(topic);
  }

  @override
  void unsubscribe(String topic) {
    unsubscribedTopics.add(topic);
  }

  void emitConnectionState(BrokerConnectionState state) {
    _state = state;
    _connController.add(state);
  }

  @override
  void publish(String topic, String payload, {bool retain = false}) {
    published.add(_PublishedRecord(topic, payload, retain));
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

Future<void> _publishStandardDiscovery(_FakeMqttGateway mqtt) async {
  mqtt.emitMessage(
    'homeassistant/switch/hmbaehnle/power/config',
    jsonEncode({
      'unique_id': 'hmbaehnle_central_power',
      'command_topic': 'hmbaehnle/layout/power/set',
      'state_topic': 'hmbaehnle/layout/power/state',
      'availability': [
        {
          'topic': 'hmbaehnle/availability',
          'payload_available': 'online',
          'payload_not_available': 'offline',
        }
      ],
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
  mqtt.emitMessage(
    'homeassistant/binary_sensor/hmbaehnle/emergency_stop_state/config',
    jsonEncode({
      'unique_id': 'hmbaehnle_central_emergency_stop_state',
      'state_topic': 'hmbaehnle/layout/emergency_stop/state',
      'device': {
        'identifiers': ['hmbaehnle_central'],
        'manufacturer': 'HmBaehnle',
      },
    }),
  );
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
  mqtt.emitMessage(
    'homeassistant/select/hmbaehnle/loco_3_direction/config',
    jsonEncode({
      'unique_id': 'hmbaehnle_loco_3_direction',
      'command_topic': 'hmbaehnle/loco/3/direction/set',
      'state_topic': 'hmbaehnle/loco/3/direction/state',
      'device': {
        'identifiers': ['hmbaehnle_loco_3'],
        'name': 'BR 218',
        'manufacturer': 'HmBaehnle',
      },
    }),
  );
  mqtt.emitMessage(
    'homeassistant/switch/hmbaehnle/loco_3_light/config',
    jsonEncode({
      'unique_id': 'hmbaehnle_loco_3_light',
      'command_topic': 'hmbaehnle/loco/3/light/set',
      'state_topic': 'hmbaehnle/loco/3/light/state',
      'device': {
        'identifiers': ['hmbaehnle_loco_3'],
        'name': 'BR 218',
        'manufacturer': 'HmBaehnle',
      },
    }),
  );
  await Future<void>.delayed(Duration.zero);
}

void main() {
  test('subscribes to discovery and state topics and handles commands', () async {
    final repo = _FakeSettingsRepository(
      const ClientSettings(host: '127.0.0.1'),
    );
    final mqtt = _FakeMqttGateway();
    final controller = HmBaehnleController(
      settingsRepository: repo,
      mqttGateway: mqtt,
    );
    addTearDown(controller.dispose);

    await controller.initialize();

    expect(
      mqtt.subscribedTopics,
      equals([
        'homeassistant/+/hmbaehnle/+/config',
        'hmbaehnle/availability',
      ]),
    );

    await _publishStandardDiscovery(mqtt);

    expect(
      mqtt.subscribedTopics,
      containsAll([
        'hmbaehnle/layout/power/state',
        'hmbaehnle/layout/emergency_stop/state',
        'hmbaehnle/loco/3/speed/state',
        'hmbaehnle/loco/3/direction/state',
        'hmbaehnle/loco/3/light/state',
      ]),
    );
    expect(controller.selectedLocoAddress, 3);

    // Server goes online & track power is turned on
    mqtt.emitMessage('hmbaehnle/availability', 'online');
    mqtt.emitMessage('hmbaehnle/layout/power/state', 'ON');
    await Future<void>.delayed(Duration.zero);

    expect(controller.canControlLayout, isTrue);
    expect(controller.canControlLocos, isTrue);

    // Step speed forward then back through 0 into reverse
    controller.stepSpeed(1);
    controller.stepSpeed(1);
    expect(controller.selectedLocoState?.speedStep, 2);
    expect(controller.selectedLocoState?.direction, LocoDirection.forward);

    controller.stepSpeed(-1);
    controller.stepSpeed(-1);
    expect(controller.selectedLocoState?.speedStep, 0);
    // Direction remains forward when stopping at 0
    expect(controller.selectedLocoState?.direction, LocoDirection.forward);

    controller.stepSpeed(-1);
    expect(controller.selectedLocoState?.speedStep, -1);
    expect(controller.selectedLocoState?.direction, LocoDirection.reverse);

    // Toggle light and direction
    controller.toggleLight();
    controller.toggleDirection();
    controller.triggerEmergencyStop();
    controller.setTrackPower(false);

    expect(
      mqtt.published.map((e) => '${e.topic}=${e.payload}:${e.retain}'),
      [
        'hmbaehnle/loco/3/speed/set=1:false',
        'hmbaehnle/loco/3/speed/set=2:false',
        'hmbaehnle/loco/3/speed/set=1:false',
        'hmbaehnle/loco/3/speed/set=0:false',
        'hmbaehnle/loco/3/speed/set=-1:false',
        'hmbaehnle/loco/3/light/set=ON:false',
        'hmbaehnle/loco/3/direction/set=forward:false',
        'hmbaehnle/layout/emergency_stop/set=PRESS:false',
        'hmbaehnle/layout/power/set=OFF:false',
      ],
    );
  });

  test('blocks loco commands when track power is off and clamps speed', () async {
    final repo = _FakeSettingsRepository(
      const ClientSettings(host: '127.0.0.1'),
    );
    final mqtt = _FakeMqttGateway();
    final controller = HmBaehnleController(
      settingsRepository: repo,
      mqttGateway: mqtt,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    await _publishStandardDiscovery(mqtt);
    mqtt.emitMessage('hmbaehnle/availability', 'online');
    mqtt.emitMessage('hmbaehnle/layout/power/state', 'OFF');
    await Future<void>.delayed(Duration.zero);

    controller.stepSpeed(1);
    controller.toggleLight();
    expect(mqtt.published, isEmpty);

    // Turn power on and test clamping at +14
    mqtt.emitMessage('hmbaehnle/layout/power/state', 'ON');
    mqtt.emitMessage('hmbaehnle/loco/3/speed/state', '14');
    await Future<void>.delayed(Duration.zero);

    controller.stepSpeed(1);
    expect(mqtt.published, isEmpty);
  });

  test('changing only display mode does not reconnect broker', () async {
    final repo = _FakeSettingsRepository(
      const ClientSettings(host: '127.0.0.1'),
    );
    final mqtt = _FakeMqttGateway();
    final controller = HmBaehnleController(
      settingsRepository: repo,
      mqttGateway: mqtt,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    mqtt.lastConnectSettings = null;

    await controller.updateSettings(
      controller.settings.copyWith(speedDisplayMode: SpeedDisplayMode.step),
    );
    expect(mqtt.lastConnectSettings, isNull);
    expect(controller.settings.speedDisplayMode, SpeedDisplayMode.step);
  });

  test('applies retained layout and emergency stop states on late join', () async {
    final repo = _FakeSettingsRepository(
      const ClientSettings(host: '127.0.0.1'),
    );
    final mqtt = _FakeMqttGateway();
    final controller = HmBaehnleController(
      settingsRepository: repo,
      mqttGateway: mqtt,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    await _publishStandardDiscovery(mqtt);

    // Simulate broker immediately delivering retained messages after subscribe
    mqtt.emitMessage('hmbaehnle/availability', 'online');
    mqtt.emitMessage('hmbaehnle/layout/power/state', 'ON');
    mqtt.emitMessage('hmbaehnle/layout/emergency_stop/state', 'ON');
    await Future<void>.delayed(Duration.zero);

    expect(controller.layoutState.serverOnline, isTrue);
    expect(controller.layoutState.powerOn, isTrue);
    expect(controller.layoutState.emergencyStopActive, isTrue);
    expect(controller.canControlLayout, isTrue);
    expect(controller.canControlLocos, isTrue);
  });

  test('removes locomotive, unsubscribes, and skips removed topics on reconnect', () async {
    final repo = _FakeSettingsRepository(
      const ClientSettings(host: '127.0.0.1'),
    );
    final mqtt = _FakeMqttGateway();
    final controller = HmBaehnleController(
      settingsRepository: repo,
      mqttGateway: mqtt,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    await _publishStandardDiscovery(mqtt);

    // Add a second locomotive (42)
    mqtt.emitMessage(
      'homeassistant/number/hmbaehnle/loco_42_speed/config',
      jsonEncode({
        'unique_id': 'hmbaehnle_loco_42_speed',
        'command_topic': 'hmbaehnle/loco/42/speed/set',
        'state_topic': 'hmbaehnle/loco/42/speed/state',
        'min': -126,
        'max': 126,
        'device': {
          'identifiers': ['hmbaehnle_loco_42'],
          'name': 'ICE 3',
          'manufacturer': 'HmBaehnle',
        },
      }),
    );
    mqtt.emitMessage('hmbaehnle/loco/3/speed/state', '7');
    await Future<void>.delayed(Duration.zero);

    expect(controller.selectedLocoAddress, 3);
    expect(controller.locoStateFor(3).speedStep, 7);

    // Server removes loco 3 by publishing empty retained discovery payloads
    mqtt.emitMessage('homeassistant/number/hmbaehnle/loco_3_speed/config', '');
    mqtt.emitMessage('homeassistant/select/hmbaehnle/loco_3_direction/config', '');
    mqtt.emitMessage('homeassistant/switch/hmbaehnle/loco_3_light/config', '');
    await Future<void>.delayed(Duration.zero);

    expect(controller.locomotives.map((l) => l.address), [42]);
    expect(controller.selectedLocoAddress, 42);
    expect(controller.locoStateFor(3).speedStep, 0);
    expect(
      mqtt.unsubscribedTopics,
      containsAll([
        'hmbaehnle/loco/3/speed/state',
        'hmbaehnle/loco/3/direction/state',
        'hmbaehnle/loco/3/light/state',
      ]),
    );

    // Removed topics must not be resubscribed after reconnect
    mqtt.subscribedTopics.clear();
    mqtt.emitConnectionState(BrokerConnectionState.reconnecting);
    mqtt.emitConnectionState(BrokerConnectionState.connected);
    await Future<void>.delayed(Duration.zero);

    expect(
      mqtt.subscribedTopics,
      isNot(contains('hmbaehnle/loco/3/speed/state')),
    );
    expect(
      mqtt.subscribedTopics,
      contains('hmbaehnle/loco/42/speed/state'),
    );
  });
}
