import 'dart:async';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';

import 'config.dart';
import 'ha_discovery.dart';
import 'mqtt_gateway.dart';
import 'mqtt_topics.dart';

/// Bridges [LenzCentral] and [MqttGateway] according to `mqtt_protocoll.adoc`.
class ServerBridge {
  ServerBridge({
    required this.config,
    required this.central,
    required this.mqtt,
    this.onLog,
  })  : topics = MqttTopics(
          baseTopic: config.mqtt.baseTopic,
          discoveryPrefix: config.mqtt.discoveryPrefix,
        ),
        _locosByAddress = {
          for (final loco in config.locomotives) loco.address: loco,
        } {
    for (final loco in config.locomotives) {
      _locoStates[loco.address] = LocoState(
        address: loco.address,
        speedSteps: loco.speedSteps,
      );
    }
  }

  final ServerConfig config;
  final LenzCentral central;
  final MqttGateway mqtt;
  final MqttTopics topics;
  final void Function(String message)? onLog;

  final Map<int, LocoConfig> _locosByAddress;
  final Map<int, LocoState> _locoStates = <int, LocoState>{};
  final Map<String, String> _lastPublishedStates = <String, String>{};

  late final HaDiscoveryBuilder _discoveryBuilder = HaDiscoveryBuilder(topics);

  CentralState _centralState = const CentralState();
  StreamSubscription<CentralState>? _centralSub;
  StreamSubscription<LocoState>? _locoSub;
  StreamSubscription<MqttIncomingMessage>? _mqttSub;
  StreamSubscription<void>? _reconnectSub;

  Future<void> _commandQueue = Future<void>.value();
  bool _running = false;
  bool _stopping = false;

  /// Connects to the Lenz central and MQTT broker, publishes discovery and
  /// initial states, and starts bidirectional synchronization.
  Future<void> start() async {
    if (_running) {
      return;
    }
    _stopping = false;

    await central.connect();
    _centralState = await _queryInitialCentralState();
    for (final loco in config.locomotives) {
      await _queryInitialLocoState(loco);
    }

    _centralSub = central.centralStateStream.listen(_onCentralStateChanged);
    _locoSub = central.locoStateStream.listen(_onLocoStateChanged);

    await mqtt.connect();

    _mqttSub = mqtt.messages.listen(_onMqttMessage);
    _reconnectSub = mqtt.onReconnected.listen((_) => _syncToMqtt());

    _syncToMqtt();
    _running = true;
  }

  Future<CentralState> _queryInitialCentralState() async {
    try {
      return await central.queryCentralStatus();
    } catch (error) {
      onLog?.call('Initial central status query failed: $error');
      return central.currentCentralState;
    }
  }

  Future<void> _queryInitialLocoState(LocoConfig loco) async {
    try {
      final queried = await central.queryLocoInfo(
        loco.address,
        speedSteps: loco.speedSteps,
      );
      _locoStates[loco.address] = queried.copyWith(speedSteps: loco.speedSteps);
    } catch (error) {
      onLog?.call(
        'Initial loco info query for ${loco.name} (${loco.address}) failed: $error',
      );
    }
  }

  void _syncToMqtt() {
    mqtt.publish(topics.availability, 'online', retain: true);

    for (final entry in _discoveryBuilder.buildAll(config.locomotives)) {
      mqtt.publish(entry.topic, entry.toJsonString(), retain: true);
    }

    _publishCentralStates(_centralState, force: true);
    for (final loco in config.locomotives) {
      final state = _locoStates[loco.address]!;
      _publishLocoStates(state, force: true);
    }

    _subscribeCommandTopics();
  }

  void _subscribeCommandTopics() {
    mqtt.subscribe(topics.layoutPowerSet);
    mqtt.subscribe(topics.layoutEmergencyStopSet);
    for (final loco in config.locomotives) {
      mqtt.subscribe(topics.locoSpeedSet(loco.address));
      mqtt.subscribe(topics.locoDirectionSet(loco.address));
      mqtt.subscribe(topics.locoLightSet(loco.address));
    }
  }

  void _onCentralStateChanged(CentralState state) {
    _centralState = state;
    if (mqtt.isConnected) {
      _publishCentralStates(state, force: false);
    }
  }

  void _onLocoStateChanged(LocoState state) {
    final locoConfig = _locosByAddress[state.address];
    if (locoConfig == null) {
      return;
    }
    final normalized = state.copyWith(speedSteps: locoConfig.speedSteps);
    _locoStates[state.address] = normalized;
    if (mqtt.isConnected) {
      _publishLocoStates(normalized, force: false);
    }
  }

  void _publishCentralStates(CentralState state, {required bool force}) {
    _publishState(
      topics.layoutPowerState,
      state.trackPowerOn ? 'ON' : 'OFF',
      force: force,
    );
    _publishState(
      topics.layoutEmergencyStopState,
      state.emergencyStop ? 'ON' : 'OFF',
      force: force,
    );
  }

  void _publishLocoStates(LocoState state, {required bool force}) {
    final signedSpeed = state.speedStep == 0
        ? 0
        : (state.direction == LocoDirection.forward
            ? state.speedStep
            : -state.speedStep);
    final directionStr =
        state.direction == LocoDirection.forward ? 'forward' : 'reverse';

    _publishState(
      topics.locoSpeedState(state.address),
      signedSpeed.toString(),
      force: force,
    );
    _publishState(
      topics.locoDirectionState(state.address),
      directionStr,
      force: force,
    );
    _publishState(
      topics.locoLightState(state.address),
      state.lightOn ? 'ON' : 'OFF',
      force: force,
    );
  }

  void _publishState(String topic, String payload, {required bool force}) {
    if (!force && _lastPublishedStates[topic] == payload) {
      return;
    }
    _lastPublishedStates[topic] = payload;
    mqtt.publish(topic, payload, retain: false);
  }

  void _onMqttMessage(MqttIncomingMessage message) {
    if (_stopping) {
      return;
    }
    _commandQueue = _commandQueue.then((_) => _handleMqttCommand(message)).catchError(
      (Object error, StackTrace st) {
        onLog?.call(
          'Failed to process MQTT command on ${message.topic}: $error',
        );
      },
    );
  }

  Future<void> _handleMqttCommand(MqttIncomingMessage message) async {
    final topic = message.topic;
    final payload = message.payload.trim();
    onLog?.call('MQTT <- $topic: $payload');

    if (topic == topics.layoutPowerSet) {
      if (payload == 'ON') {
        await central.setTrackPower(true);
      } else if (payload == 'OFF') {
        await central.setTrackPower(false);
      } else {
        onLog?.call('Ignored invalid power payload "$payload".');
      }
      return;
    }

    if (topic == topics.layoutEmergencyStopSet) {
      if (payload == 'PRESS') {
        await central.emergencyStop();
      } else {
        onLog?.call('Ignored invalid emergency_stop payload "$payload".');
      }
      return;
    }

    for (final loco in config.locomotives) {
      final addr = loco.address;

      if (topic == topics.locoSpeedSet(addr)) {
        final parsed = int.tryParse(payload);
        if (parsed == null) {
          onLog?.call('Ignored invalid speed payload "$payload" for loco $addr.');
          return;
        }
        final maxStep = loco.speedSteps.maxStep;
        final clamped = parsed.clamp(-maxStep, maxStep);
        final current = _locoStates[addr]!;
        final direction = switch (clamped) {
          > 0 => LocoDirection.forward,
          < 0 => LocoDirection.reverse,
          _ => current.direction,
        };
        await central.setLocoSpeed(
          addr,
          clamped.abs(),
          direction,
          speedSteps: loco.speedSteps,
        );
        return;
      }

      if (topic == topics.locoDirectionSet(addr)) {
        final LocoDirection direction;
        if (payload == 'forward') {
          direction = LocoDirection.forward;
        } else if (payload == 'reverse') {
          direction = LocoDirection.reverse;
        } else {
          onLog?.call(
            'Ignored invalid direction payload "$payload" for loco $addr.',
          );
          return;
        }
        final current = _locoStates[addr]!;
        await central.setLocoSpeed(
          addr,
          current.speedStep,
          direction,
          speedSteps: loco.speedSteps,
        );
        return;
      }

      if (topic == topics.locoLightSet(addr)) {
        if (payload == 'ON') {
          await central.setLocoLight(addr, true);
        } else if (payload == 'OFF') {
          await central.setLocoLight(addr, false);
        } else {
          onLog?.call('Ignored invalid light payload "$payload" for loco $addr.');
        }
        return;
      }
    }

    onLog?.call('Ignored unhandled MQTT topic "$topic".');
  }

  /// Publishes `offline` availability and closes MQTT and Lenz connections.
  Future<void> stop() async {
    if (_stopping) {
      return;
    }
    _stopping = true;
    _running = false;

    await _commandQueue;
    await _reconnectSub?.cancel();
    await _mqttSub?.cancel();
    await _centralSub?.cancel();
    await _locoSub?.cancel();

    if (mqtt.isConnected) {
      mqtt.publish(topics.availability, 'offline', retain: true);
    }
    await mqtt.disconnect();
    await central.disconnect();
  }
}
