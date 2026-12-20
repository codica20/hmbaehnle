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
    this.staleCleanupIdleTimeout = const Duration(milliseconds: 300),
    this.staleCleanupMaxWait = const Duration(seconds: 2),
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
  final Duration staleCleanupIdleTimeout;
  final Duration staleCleanupMaxWait;

  final Map<int, LocoConfig> _locosByAddress;
  final Map<int, LocoState> _locoStates = <int, LocoState>{};
  final Map<String, String> _lastPublishedStates = <String, String>{};
  final Set<String> _observedRetainedDiscoveryTopics = <String>{};
  final Set<String> _observedRetainedStateTopics = <String>{};

  late final HaDiscoveryBuilder _discoveryBuilder = HaDiscoveryBuilder(topics);

  CentralState _centralState = const CentralState();
  StreamSubscription<CentralState>? _centralSub;
  StreamSubscription<LocoState>? _locoSub;
  StreamSubscription<MqttIncomingMessage>? _mqttSub;
  StreamSubscription<void>? _reconnectSub;

  Completer<void>? _cleanupCompleter;
  Timer? _cleanupIdleTimer;
  Timer? _cleanupMaxTimer;

  Future<void> _commandQueue = Future<void>.value();
  bool _collectingStaleTopics = false;
  bool _syncInProgress = false;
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
    _reconnectSub = mqtt.onReconnected.listen((_) {
      unawaited(_syncToMqtt());
    });

    await _syncToMqtt();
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

  Future<void> _syncToMqtt() async {
    if (_stopping || _syncInProgress || !mqtt.isConnected) {
      return;
    }
    _syncInProgress = true;
    try {
      mqtt.publish(topics.availability, 'online', retain: true);

      final discoveryEntries = _discoveryBuilder.buildAll(config.locomotives);
      final expectedDiscoveryTopics = {
        for (final entry in discoveryEntries) entry.topic,
      };
      final expectedStateTopics = <String>{
        topics.layoutPowerState,
        topics.layoutEmergencyStopState,
        for (final loco in config.locomotives) ...[
          topics.locoSpeedState(loco.address),
          topics.locoDirectionState(loco.address),
          topics.locoLightState(loco.address),
        ],
      };

      await _cleanupStaleRetainedTopics(
        expectedDiscoveryTopics: expectedDiscoveryTopics,
        expectedStateTopics: expectedStateTopics,
      );

      if (_stopping || !mqtt.isConnected) {
        return;
      }

      for (final entry in discoveryEntries) {
        mqtt.publish(entry.topic, entry.toJsonString(), retain: true);
      }

      _publishCentralStates(_centralState, force: true);
      for (final loco in config.locomotives) {
        final state = _locoStates[loco.address]!;
        _publishLocoStates(state, force: true);
      }

      _subscribeCommandTopics();
    } finally {
      _syncInProgress = false;
    }
  }

  Future<void> _cleanupStaleRetainedTopics({
    required Set<String> expectedDiscoveryTopics,
    required Set<String> expectedStateTopics,
  }) async {
    final discoveryWildcard = '${topics.discoveryPrefix}/+/hmbaehnle/+/config';
    final locoStateWildcard = '${topics.baseTopic}/loco/+/+/state';

    _observedRetainedDiscoveryTopics.clear();
    _observedRetainedStateTopics.clear();
    _collectingStaleTopics = true;
    final completer = Completer<void>();
    _cleanupCompleter = completer;

    _cleanupMaxTimer = Timer(staleCleanupMaxWait, _finishStaleCollection);
    _resetCleanupIdleTimer();

    mqtt.subscribe(discoveryWildcard);
    mqtt.subscribe(locoStateWildcard);

    try {
      await completer.future;
    } finally {
      _cancelCleanupTimers();
      _cleanupCompleter = null;
      _collectingStaleTopics = false;
      if (mqtt.isConnected) {
        mqtt.unsubscribe(discoveryWildcard);
        mqtt.unsubscribe(locoStateWildcard);
      }
    }

    if (_stopping || !mqtt.isConnected) {
      return;
    }

    for (final topic in _observedRetainedDiscoveryTopics) {
      if (!expectedDiscoveryTopics.contains(topic)) {
        onLog?.call('Removing stale retained discovery topic: $topic');
        mqtt.publish(topic, '', retain: true);
      }
    }
    for (final topic in _observedRetainedStateTopics) {
      if (!expectedStateTopics.contains(topic)) {
        onLog?.call('Removing stale retained state topic: $topic');
        _lastPublishedStates.remove(topic);
        mqtt.publish(topic, '', retain: true);
      }
    }
  }

  void _resetCleanupIdleTimer() {
    _cleanupIdleTimer?.cancel();
    _cleanupIdleTimer = Timer(staleCleanupIdleTimeout, _finishStaleCollection);
  }

  void _finishStaleCollection() {
    _cancelCleanupTimers();
    final completer = _cleanupCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  void _cancelCleanupTimers() {
    _cleanupIdleTimer?.cancel();
    _cleanupIdleTimer = null;
    _cleanupMaxTimer?.cancel();
    _cleanupMaxTimer = null;
  }

  bool _isCleanupDiscoveryTopic(String topic) =>
      topic.startsWith('${topics.discoveryPrefix}/') &&
      topic.endsWith('/config');

  bool _isCleanupLocoStateTopic(String topic) =>
      topic.startsWith('${topics.baseTopic}/loco/') &&
      topic.endsWith('/state');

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
    mqtt.publish(topic, payload, retain: true);
  }

  void _onMqttMessage(MqttIncomingMessage message) {
    if (_stopping) {
      return;
    }
    if (_isCleanupDiscoveryTopic(message.topic)) {
      if (_collectingStaleTopics &&
          message.retain &&
          message.payload.isNotEmpty) {
        _observedRetainedDiscoveryTopics.add(message.topic);
        _resetCleanupIdleTimer();
      }
      return;
    }
    if (_isCleanupLocoStateTopic(message.topic)) {
      if (_collectingStaleTopics &&
          message.retain &&
          message.payload.isNotEmpty) {
        _observedRetainedStateTopics.add(message.topic);
        _resetCleanupIdleTimer();
      }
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
    _finishStaleCollection();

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
