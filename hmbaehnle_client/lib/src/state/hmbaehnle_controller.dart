import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/client_settings.dart';
import '../models/discovery_models.dart';
import '../models/runtime_state.dart';
import '../services/discovery_parser.dart';
import '../services/mqtt_gateway.dart';
import '../services/settings_repository.dart';

/// Application state controller coordinating settings, MQTT discovery, and commands.
class HmBaehnleController extends ChangeNotifier {
  HmBaehnleController({
    required SettingsRepository settingsRepository,
    required ClientMqttGateway mqttGateway,
  })  : _settingsRepository = settingsRepository,
        _mqttGateway = mqttGateway {
    _connectionSub = _mqttGateway.connectionStates
        .listen(_onConnectionState);
    _messagesSub =
        _mqttGateway.messages.listen(_onMqttMessage);
  }

  final SettingsRepository _settingsRepository;
  final ClientMqttGateway _mqttGateway;
  final DiscoveryAggregator _discovery =
      DiscoveryAggregator();

  StreamSubscription<BrokerConnectionState>? _connectionSub;
  StreamSubscription<MqttIncomingMessage>? _messagesSub;

  ClientSettings _settings = const ClientSettings();
  BrokerConnectionState _connectionState =
      BrokerConnectionState.disconnected;
  LayoutRuntimeState _layoutState =
      const LayoutRuntimeState();
  final Map<int, LocoRuntimeState> _locoStates = {};
  final Set<String> _subscribedTopics = {};

  int? _selectedLocoAddress;
  String? _errorMessage;
  bool _initialized = false;
  bool _disposed = false;

  ClientSettings get settings => _settings;
  BrokerConnectionState get connectionState =>
      _connectionState;
  LayoutRuntimeState get layoutState => _layoutState;
  CentralDeviceConfig get centralConfig =>
      _discovery.central;
  List<LocomotiveConfig> get locomotives =>
      _discovery.locomotives;
  int? get selectedLocoAddress => _selectedLocoAddress;
  String? get errorMessage => _errorMessage;
  bool get initialized => _initialized;

  bool get isConnected =>
      _connectionState == BrokerConnectionState.connected;

  bool get canControlLayout =>
      isConnected && _layoutState.serverOnline;

  bool get canControlLocos =>
      canControlLayout && _layoutState.powerOn;

  LocomotiveConfig? get selectedLocomotive {
    final addr = _selectedLocoAddress;
    if (addr == null) {
      return null;
    }
    for (final loco in locomotives) {
      if (loco.address == addr) {
        return loco;
      }
    }
    return null;
  }

  LocoRuntimeState locoStateFor(int address) {
    return _locoStates[address] ?? const LocoRuntimeState();
  }

  LocoRuntimeState? get selectedLocoState {
    final addr = _selectedLocoAddress;
    if (addr == null) {
      return null;
    }
    return locoStateFor(addr);
  }

  /// Loads persisted settings and connects automatically when a host is set.
  Future<void> initialize() async {
    _settings = await _settingsRepository.load();
    _initialized = true;
    _notify();
    if (_settings.hasValidBrokerHost) {
      await connect();
    }
  }

  /// Connects (or reconnects) to the configured MQTT broker and starts discovery.
  Future<void> connect() async {
    if (!_settings.hasValidBrokerHost) {
      _errorMessage =
          'Bitte zuerst einen MQTT-Broker-Host konfigurieren.';
      _notify();
      return;
    }

    _errorMessage = null;
    _resetRuntimeData();
    _notify();

    try {
      await _mqttGateway.connect(_settings);
    } catch (error) {
      _errorMessage = 'Verbindung fehlgeschlagen: $error';
      _notify();
      return;
    }

    _subscribeInitialTopics();
  }

  /// Disconnects from the MQTT broker and clears active runtime state.
  Future<void> disconnect() async {
    await _mqttGateway.disconnect();
    _resetRuntimeData();
    _errorMessage = null;
    _notify();
  }

  /// Persists updated settings and reconnects if broker parameters changed.
  Future<void> updateSettings(
      ClientSettings nextSettings) async {
    final previous = _settings;
    await _settingsRepository.save(nextSettings);
    _settings = nextSettings;
    _notify();

    final connectionChanged =
        !previous.hasSameBrokerConnection(nextSettings);
    if (connectionChanged) {
      if (nextSettings.hasValidBrokerHost) {
        await connect();
      } else {
        await disconnect();
      }
    } else if (!isConnected &&
        nextSettings.hasValidBrokerHost) {
      await connect();
    }
  }

  void selectLoco(int address) {
    if (_selectedLocoAddress == address) {
      return;
    }
    if (locomotives.any((l) => l.address == address)) {
      _selectedLocoAddress = address;
      _notify();
    }
  }

  void setTrackPower(bool on) {
    if (!canControlLayout) {
      return;
    }
    final power = _discovery.central.power;
    if (power == null) {
      return;
    }
    _mqttGateway.publish(
      power.commandTopic,
      on ? power.payloadOn : power.payloadOff,
      retain: false,
    );
  }

  void triggerEmergencyStop() {
    if (!canControlLayout) {
      return;
    }
    final emergencyStop = _discovery.central.emergencyStop;
    if (emergencyStop == null) {
      return;
    }
    _mqttGateway.publish(
      emergencyStop.commandTopic,
      emergencyStop.payloadPress,
      retain: false,
    );
  }

  /// Changes the selected locomotive's speed step by [delta] (`+1` or `-1`).
  void stepSpeed(int delta) {
    if (!canControlLocos) {
      return;
    }
    final loco = selectedLocomotive;
    final speed = loco?.speed;
    if (loco == null || speed == null) {
      return;
    }

    final current = locoStateFor(loco.address);
    final nextStep = (current.speedStep + delta)
        .clamp(loco.minStep, loco.maxStep);
    if (nextStep == current.speedStep) {
      return;
    }

    final nextDirection = nextStep > 0
        ? LocoDirection.forward
        : nextStep < 0
            ? LocoDirection.reverse
            : current.direction;

    // Update target immediately so 100 ms auto-repeat steps smoothly despite broker latency.
    _locoStates[loco.address] = current.copyWith(
      speedStep: nextStep,
      direction: nextDirection,
    );
    _mqttGateway.publish(
      speed.commandTopic,
      '$nextStep',
      retain: false,
    );
    _notify();
  }

  void toggleLight() {
    if (!canControlLocos) {
      return;
    }
    final loco = selectedLocomotive;
    final light = loco?.light;
    if (loco == null || light == null) {
      return;
    }

    final current = locoStateFor(loco.address);
    final nextLightOn = !current.lightOn;
    _mqttGateway.publish(
      light.commandTopic,
      nextLightOn ? light.payloadOn : light.payloadOff,
      retain: false,
    );
  }

  void toggleDirection() {
    if (!canControlLocos) {
      return;
    }
    final loco = selectedLocomotive;
    final direction = loco?.direction;
    if (loco == null || direction == null) {
      return;
    }

    final current = locoStateFor(loco.address);
    final nextDir =
        current.direction == LocoDirection.forward
            ? LocoDirection.reverse
            : LocoDirection.forward;
    final payload = nextDir == LocoDirection.forward
        ? 'forward'
        : 'reverse';
    _mqttGateway.publish(
      direction.commandTopic,
      payload,
      retain: false,
    );
  }

  void _subscribeInitialTopics() {
    final prefix = _settings.effectiveDiscoveryPrefix;
    _subscribeOnce('$prefix/+/hmbaehnle/+/config');
    _subscribeOnce(_discovery.central.availabilityTopic);
  }

  void _subscribeOnce(String topic) {
    if (topic.isEmpty || !_subscribedTopics.add(topic)) {
      return;
    }
    _mqttGateway.subscribe(topic);
  }

  void _unsubscribeTopic(String topic) {
    if (topic.isEmpty || !_subscribedTopics.remove(topic)) {
      return;
    }
    _mqttGateway.unsubscribe(topic);
  }

  void _onConnectionState(BrokerConnectionState next) {
    final previous = _connectionState;
    _connectionState = next;

    if (next == BrokerConnectionState.connected) {
      _errorMessage = null;
      if (previous == BrokerConnectionState.reconnecting) {
        for (final topic in _subscribedTopics) {
          _mqttGateway.subscribe(topic);
        }
      }
    } else if (next == BrokerConnectionState.error) {
      _layoutState =
          _layoutState.copyWith(serverOnline: false);
      _errorMessage = _mqttGateway.lastError ??
          'Verbindungsfehler zum Broker';
    } else if (next == BrokerConnectionState.disconnected) {
      _layoutState =
          _layoutState.copyWith(serverOnline: false);
    }

    _notify();
  }

  void _onMqttMessage(MqttIncomingMessage message) {
    final prefix = _settings.effectiveDiscoveryPrefix;
    final topic = message.topic;
    final payload = message.payload;

    if (topic.startsWith('$prefix/') &&
        topic.endsWith('/config')) {
      final result =
          _discovery.processMessage(topic, payload);
      if (result.availabilityTopic != null) {
        _subscribeOnce(result.availabilityTopic!);
      }
      for (final stateTopic in result.newStateTopics) {
        _subscribeOnce(stateTopic);
      }
      for (final stateTopic in result.removedStateTopics) {
        _unsubscribeTopic(stateTopic);
      }
      for (final addr in result.removedLocoAddresses) {
        _locoStates.remove(addr);
      }
      if (result.changed) {
        for (final loco in _discovery.locomotives) {
          _locoStates.putIfAbsent(
              loco.address, () => const LocoRuntimeState());
        }
        _ensureValidSelection();
        _notify();
      }
      return;
    }

    final central = _discovery.central;
    final availability = central.effectiveAvailability;
    if (topic == availability.topic) {
      final online =
          payload.trim() == availability.payloadAvailable;
      if (_layoutState.serverOnline != online) {
        _layoutState =
            _layoutState.copyWith(serverOnline: online);
        _notify();
      }
      return;
    }

    if (central.power != null &&
        topic == central.power!.stateTopic) {
      final trimmed = payload.trim();
      final powerOn = trimmed == central.power!.stateOn
          ? true
          : trimmed == central.power!.stateOff
              ? false
              : _layoutState.powerOn;
      if (_layoutState.powerOn != powerOn) {
        _layoutState =
            _layoutState.copyWith(powerOn: powerOn);
        _notify();
      }
      return;
    }

    if (central.emergencyStopState != null &&
        topic == central.emergencyStopState!.stateTopic) {
      final trimmed = payload.trim();
      final active =
          trimmed == central.emergencyStopState!.payloadOn
              ? true
              : trimmed ==
                      central.emergencyStopState!.payloadOff
                  ? false
                  : _layoutState.emergencyStopActive;
      if (_layoutState.emergencyStopActive != active) {
        _layoutState = _layoutState.copyWith(
            emergencyStopActive: active);
        _notify();
      }
      return;
    }

    for (final loco in _discovery.locomotives) {
      if (_applyLocoStateUpdate(loco, topic, payload)) {
        _notify();
        return;
      }
    }
  }

  bool _applyLocoStateUpdate(
    LocomotiveConfig loco,
    String topic,
    String payload,
  ) {
    final current = locoStateFor(loco.address);
    final trimmed = payload.trim();

    if (loco.speed != null &&
        topic == loco.speed!.stateTopic) {
      final parsed = int.tryParse(trimmed);
      if (parsed == null) {
        return false;
      }
      final clamped =
          parsed.clamp(loco.minStep, loco.maxStep);
      final nextDirection = clamped > 0
          ? LocoDirection.forward
          : clamped < 0
              ? LocoDirection.reverse
              : current.direction;
      final next = current.copyWith(
        speedStep: clamped,
        direction: nextDirection,
      );
      if (next == current) {
        return false;
      }
      _locoStates[loco.address] = next;
      return true;
    }

    if (loco.direction != null &&
        topic == loco.direction!.stateTopic) {
      final nextDir = trimmed == 'forward'
          ? LocoDirection.forward
          : trimmed == 'reverse'
              ? LocoDirection.reverse
              : null;
      if (nextDir == null || nextDir == current.direction) {
        return false;
      }
      _locoStates[loco.address] =
          current.copyWith(direction: nextDir);
      return true;
    }

    if (loco.light != null &&
        topic == loco.light!.stateTopic) {
      final nextLight = trimmed == loco.light!.stateOn
          ? true
          : trimmed == loco.light!.stateOff
              ? false
              : null;
      if (nextLight == null ||
          nextLight == current.lightOn) {
        return false;
      }
      _locoStates[loco.address] =
          current.copyWith(lightOn: nextLight);
      return true;
    }

    return false;
  }

  void _ensureValidSelection() {
    final list = _discovery.locomotives;
    if (list.isEmpty) {
      _selectedLocoAddress = null;
      return;
    }
    if (_selectedLocoAddress == null ||
        !list.any((loco) =>
            loco.address == _selectedLocoAddress)) {
      _selectedLocoAddress = list.first.address;
    }
  }

  void _resetRuntimeData() {
    _discovery.clear();
    _locoStates.clear();
    _subscribedTopics.clear();
    _selectedLocoAddress = null;
    _layoutState = const LayoutRuntimeState();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _connectionSub?.cancel();
    await _messagesSub?.cancel();
    await _mqttGateway.dispose();
    super.dispose();
  }
}
