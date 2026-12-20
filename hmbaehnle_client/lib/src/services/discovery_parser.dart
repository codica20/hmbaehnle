import 'dart:convert';

import '../models/discovery_models.dart';

/// Result returned when processing a discovery config message.
class DiscoveryUpdateResult {
  const DiscoveryUpdateResult({
    this.changed = false,
    this.newStateTopics = const [],
    this.removedStateTopics = const [],
    this.removedLocoAddresses = const [],
    this.availabilityTopic,
  });

  final bool changed;
  final List<String> newStateTopics;
  final List<String> removedStateTopics;
  final List<int> removedLocoAddresses;
  final String? availabilityTopic;
}

class _DiscoveredEntityRef {
  const _DiscoveredEntityRef({
    required this.isCentral,
    required this.role,
    this.locoAddress,
    this.stateTopic,
  });

  final bool isCentral;
  final String role;
  final int? locoAddress;
  final String? stateTopic;
}

/// Parses and aggregates Home Assistant MQTT Discovery payloads for `HmBaehnle`.
class DiscoveryAggregator {
  static const String expectedManufacturer = 'HmBaehnle';
  static const String centralIdentifier = 'hmbaehnle_central';
  static final RegExp _locoIdentifierPattern =
      RegExp(r'^hmbaehnle_loco_(\d+)$');

  CentralDeviceConfig _central = const CentralDeviceConfig();
  final Map<int, LocomotiveConfig> _locomotives = {};
  final Set<String> _knownStateTopics = {};
  final Map<String, _DiscoveredEntityRef> _topicToEntity = {};

  CentralDeviceConfig get central => _central;

  List<LocomotiveConfig> get locomotives {
    final list = _locomotives.values.toList()
      ..sort((a, b) => a.address.compareTo(b.address));
    return List.unmodifiable(list);
  }

  void clear() {
    _central = const CentralDeviceConfig();
    _locomotives.clear();
    _knownStateTopics.clear();
    _topicToEntity.clear();
  }

  /// Processes a single retained or live discovery config payload.
  DiscoveryUpdateResult processMessage(String topic, String payload) {
    final trimmed = payload.trim();
    if (trimmed.isEmpty) {
      return _removeEntityByTopic(topic);
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return const DiscoveryUpdateResult();
    }

    if (decoded is! Map<String, dynamic>) {
      return const DiscoveryUpdateResult();
    }

    final device = decoded['device'];
    if (device is! Map<String, dynamic>) {
      return const DiscoveryUpdateResult();
    }
    if (device['manufacturer'] != expectedManufacturer) {
      return const DiscoveryUpdateResult();
    }

    final identifiers = _extractIdentifiers(device['identifiers']);
    final availability = _parseAvailability(decoded);
    final objectId = _extractObjectIdFromTopic(topic);
    final uniqueId = _stringOrNull(decoded['unique_id']) ?? '';

    final newStateTopics = <String>[];
    String? availabilityTopic = availability?.topic;

    if (identifiers.contains(centralIdentifier)) {
      final updated = _applyCentralEntity(
        topic,
        decoded,
        uniqueId: uniqueId,
        objectId: objectId,
        availability: availability,
        newStateTopics: newStateTopics,
      );
      return DiscoveryUpdateResult(
        changed: updated,
        newStateTopics: newStateTopics,
        availabilityTopic: availabilityTopic,
      );
    }

    final locoAddress = _extractLocoAddress(identifiers);
    if (locoAddress != null) {
      final locoName =
          _stringOrNull(device['name']) ?? 'Lok $locoAddress';
      final updated = _applyLocoEntity(
        topic,
        decoded,
        address: locoAddress,
        locoName: locoName,
        uniqueId: uniqueId,
        objectId: objectId,
        availability: availability,
        newStateTopics: newStateTopics,
      );
      return DiscoveryUpdateResult(
        changed: updated,
        newStateTopics: newStateTopics,
        availabilityTopic: availabilityTopic,
      );
    }

    return const DiscoveryUpdateResult();
  }

  DiscoveryUpdateResult _removeEntityByTopic(String topic) {
    final ref = _topicToEntity.remove(topic);
    if (ref == null) {
      return const DiscoveryUpdateResult();
    }

    final removedLocoAddresses = <int>[];
    if (ref.isCentral) {
      switch (ref.role) {
        case 'power':
          _central = _central.copyWith(clearPower: true);
        case 'emergency_stop':
          _central = _central.copyWith(clearEmergencyStop: true);
        case 'emergency_stop_state':
          _central = _central.copyWith(clearEmergencyStopState: true);
      }
    } else if (ref.locoAddress != null) {
      final address = ref.locoAddress!;
      final existing = _locomotives[address];
      if (existing != null) {
        final updated = switch (ref.role) {
          'speed' => existing.copyWith(clearSpeed: true),
          'direction' => existing.copyWith(clearDirection: true),
          'light' => existing.copyWith(clearLight: true),
          _ => existing,
        };
        if (updated.isEmpty) {
          _locomotives.remove(address);
          removedLocoAddresses.add(address);
        } else {
          _locomotives[address] = updated;
        }
      }
    }

    final removedStateTopics = <String>[];
    final stateTopic = ref.stateTopic;
    if (stateTopic != null &&
        stateTopic.isNotEmpty &&
        !_isStateTopicStillUsed(stateTopic)) {
      _knownStateTopics.remove(stateTopic);
      removedStateTopics.add(stateTopic);
    }

    return DiscoveryUpdateResult(
      changed: true,
      removedStateTopics: removedStateTopics,
      removedLocoAddresses: removedLocoAddresses,
    );
  }

  bool _isStateTopicStillUsed(String topic) {
    if (_central.stateTopics.contains(topic)) {
      return true;
    }
    for (final loco in _locomotives.values) {
      if (loco.stateTopics.contains(topic)) {
        return true;
      }
    }
    return false;
  }

  bool _applyCentralEntity(
    String topic,
    Map<String, dynamic> json, {
    required String uniqueId,
    required String? objectId,
    required AvailabilityConfig? availability,
    required List<String> newStateTopics,
  }) {
    if (_matchesRole(uniqueId, objectId, 'power')) {
      final entity = _parseSwitch(json, availability);
      if (entity == null) return false;
      _central = _central.copyWith(power: entity);
      _topicToEntity[topic] = _DiscoveredEntityRef(
        isCentral: true,
        role: 'power',
        stateTopic: entity.stateTopic,
      );
      _recordTopic(entity.stateTopic, newStateTopics);
      return true;
    }

    if (_matchesRole(uniqueId, objectId, 'emergency_stop')) {
      final entity = _parseButton(json, availability);
      if (entity == null) return false;
      _central = _central.copyWith(emergencyStop: entity);
      _topicToEntity[topic] = const _DiscoveredEntityRef(
        isCentral: true,
        role: 'emergency_stop',
      );
      return true;
    }

    if (_matchesRole(uniqueId, objectId, 'emergency_stop_state')) {
      final entity = _parseBinarySensor(json, availability);
      if (entity == null) return false;
      _central = _central.copyWith(emergencyStopState: entity);
      _topicToEntity[topic] = _DiscoveredEntityRef(
        isCentral: true,
        role: 'emergency_stop_state',
        stateTopic: entity.stateTopic,
      );
      _recordTopic(entity.stateTopic, newStateTopics);
      return true;
    }

    return false;
  }

  bool _applyLocoEntity(
    String topic,
    Map<String, dynamic> json, {
    required int address,
    required String locoName,
    required String uniqueId,
    required String? objectId,
    required AvailabilityConfig? availability,
    required List<String> newStateTopics,
  }) {
    final existing = _locomotives[address] ??
        LocomotiveConfig(address: address, name: locoName);

    if (_matchesRole(uniqueId, objectId, 'speed')) {
      final entity = _parseNumber(json, availability);
      if (entity == null) return false;
      _locomotives[address] = existing.copyWith(name: locoName, speed: entity);
      _topicToEntity[topic] = _DiscoveredEntityRef(
        isCentral: false,
        role: 'speed',
        locoAddress: address,
        stateTopic: entity.stateTopic,
      );
      _recordTopic(entity.stateTopic, newStateTopics);
      return true;
    }

    if (_matchesRole(uniqueId, objectId, 'direction')) {
      final entity = _parseSelect(json, availability);
      if (entity == null) return false;
      _locomotives[address] =
          existing.copyWith(name: locoName, direction: entity);
      _topicToEntity[topic] = _DiscoveredEntityRef(
        isCentral: false,
        role: 'direction',
        locoAddress: address,
        stateTopic: entity.stateTopic,
      );
      _recordTopic(entity.stateTopic, newStateTopics);
      return true;
    }

    if (_matchesRole(uniqueId, objectId, 'light')) {
      final entity = _parseSwitch(json, availability);
      if (entity == null) return false;
      _locomotives[address] = existing.copyWith(name: locoName, light: entity);
      _topicToEntity[topic] = _DiscoveredEntityRef(
        isCentral: false,
        role: 'light',
        locoAddress: address,
        stateTopic: entity.stateTopic,
      );
      _recordTopic(entity.stateTopic, newStateTopics);
      return true;
    }

    return false;
  }

  void _recordTopic(String topic, List<String> newStateTopics) {
    if (topic.isNotEmpty && _knownStateTopics.add(topic)) {
      newStateTopics.add(topic);
    }
  }

  static bool _matchesRole(String uniqueId, String? objectId, String role) {
    return objectId == role || uniqueId.endsWith('_$role');
  }

  static String? _extractObjectIdFromTopic(String topic) {
    final parts = topic.split('/');
    // Format: <discovery_prefix>/<component>/<node_id>/<object_id>/config
    if (parts.length >= 5 && parts.last == 'config') {
      return parts[parts.length - 2];
    }
    return null;
  }

  static List<String> _extractIdentifiers(Object? raw) {
    if (raw is List) {
      return raw.whereType<String>().toList();
    }
    if (raw is String) {
      return [raw];
    }
    return const [];
  }

  static int? _extractLocoAddress(List<String> identifiers) {
    for (final id in identifiers) {
      final match = _locoIdentifierPattern.firstMatch(id);
      if (match != null) {
        return int.tryParse(match.group(1)!);
      }
    }
    return null;
  }

  static AvailabilityConfig? _parseAvailability(Map<String, dynamic> json) {
    final list = json['availability'];
    if (list is List && list.isNotEmpty && list.first is Map<String, dynamic>) {
      final first = list.first as Map<String, dynamic>;
      final topic = _stringOrNull(first['topic']);
      if (topic != null) {
        return AvailabilityConfig(
          topic: topic,
          payloadAvailable: _stringOrNull(first['payload_available']) ?? 'online',
          payloadNotAvailable:
              _stringOrNull(first['payload_not_available']) ?? 'offline',
        );
      }
    }
    final singleTopic = _stringOrNull(json['availability_topic']);
    if (singleTopic != null) {
      return AvailabilityConfig(
        topic: singleTopic,
        payloadAvailable: _stringOrNull(json['payload_available']) ?? 'online',
        payloadNotAvailable:
            _stringOrNull(json['payload_not_available']) ?? 'offline',
      );
    }
    return null;
  }

  static SwitchEntityConfig? _parseSwitch(
    Map<String, dynamic> json,
    AvailabilityConfig? availability,
  ) {
    final commandTopic = _stringOrNull(json['command_topic']);
    final stateTopic = _stringOrNull(json['state_topic']);
    if (commandTopic == null || stateTopic == null) {
      return null;
    }
    return SwitchEntityConfig(
      name: _stringOrNull(json['name']) ?? '',
      uniqueId: _stringOrNull(json['unique_id']) ?? '',
      commandTopic: commandTopic,
      stateTopic: stateTopic,
      payloadOn: _stringOrNull(json['payload_on']) ?? 'ON',
      payloadOff: _stringOrNull(json['payload_off']) ?? 'OFF',
      stateOn: _stringOrNull(json['state_on']) ?? 'ON',
      stateOff: _stringOrNull(json['state_off']) ?? 'OFF',
      availability: availability,
    );
  }

  static ButtonEntityConfig? _parseButton(
    Map<String, dynamic> json,
    AvailabilityConfig? availability,
  ) {
    final commandTopic = _stringOrNull(json['command_topic']);
    if (commandTopic == null) {
      return null;
    }
    return ButtonEntityConfig(
      name: _stringOrNull(json['name']) ?? '',
      uniqueId: _stringOrNull(json['unique_id']) ?? '',
      commandTopic: commandTopic,
      payloadPress: _stringOrNull(json['payload_press']) ?? 'PRESS',
      availability: availability,
    );
  }

  static BinarySensorEntityConfig? _parseBinarySensor(
    Map<String, dynamic> json,
    AvailabilityConfig? availability,
  ) {
    final stateTopic = _stringOrNull(json['state_topic']);
    if (stateTopic == null) {
      return null;
    }
    return BinarySensorEntityConfig(
      name: _stringOrNull(json['name']) ?? '',
      uniqueId: _stringOrNull(json['unique_id']) ?? '',
      stateTopic: stateTopic,
      payloadOn: _stringOrNull(json['payload_on']) ?? 'ON',
      payloadOff: _stringOrNull(json['payload_off']) ?? 'OFF',
      availability: availability,
    );
  }

  static NumberEntityConfig? _parseNumber(
    Map<String, dynamic> json,
    AvailabilityConfig? availability,
  ) {
    final commandTopic = _stringOrNull(json['command_topic']);
    final stateTopic = _stringOrNull(json['state_topic']);
    if (commandTopic == null || stateTopic == null) {
      return null;
    }
    return NumberEntityConfig(
      name: _stringOrNull(json['name']) ?? 'Fahrstufe',
      uniqueId: _stringOrNull(json['unique_id']) ?? '',
      commandTopic: commandTopic,
      stateTopic: stateTopic,
      min: _intOrNull(json['min']) ?? -14,
      max: _intOrNull(json['max']) ?? 14,
      step: _intOrNull(json['step']) ?? 1,
      availability: availability,
    );
  }

  static SelectEntityConfig? _parseSelect(
    Map<String, dynamic> json,
    AvailabilityConfig? availability,
  ) {
    final commandTopic = _stringOrNull(json['command_topic']);
    final stateTopic = _stringOrNull(json['state_topic']);
    if (commandTopic == null || stateTopic == null) {
      return null;
    }
    final rawOptions = json['options'];
    final options = rawOptions is List
        ? rawOptions.whereType<String>().toList()
        : const ['forward', 'reverse'];
    return SelectEntityConfig(
      name: _stringOrNull(json['name']) ?? 'Richtung',
      uniqueId: _stringOrNull(json['unique_id']) ?? '',
      commandTopic: commandTopic,
      stateTopic: stateTopic,
      options: options.isEmpty ? const ['forward', 'reverse'] : options,
      availability: availability,
    );
  }

  static String? _stringOrNull(Object? value) {
    if (value is String && value.isNotEmpty) {
      return value;
    }
    return null;
  }

  static int? _intOrNull(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value);
    }
    return null;
  }
}
