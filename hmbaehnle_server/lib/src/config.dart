import 'dart:io';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:yaml/yaml.dart';

/// Raised when `hmbaehnle.yaml` is missing, malformed, or invalid.
class ConfigException implements Exception {
  const ConfigException(this.message);

  final String message;

  @override
  String toString() => 'ConfigException: $message';
}

/// Lenz 23151 connection configuration.
class LenzConfig {
  const LenzConfig({
    required this.host,
    this.port = LenzTcpConfig.defaultPort,
  });

  final String host;
  final int port;
}

/// MQTT broker and topic prefix configuration.
class MqttConfig {
  const MqttConfig({
    required this.host,
    this.port = defaultPort,
    this.discoveryPrefix = defaultDiscoveryPrefix,
    this.baseTopic = defaultBaseTopic,
    this.clientId = defaultClientId,
    this.username,
    this.password,
    this.tls = false,
  });

  static const int defaultPort = 1883;
  static const String defaultDiscoveryPrefix = 'homeassistant';
  static const String defaultBaseTopic = 'hmbaehnle';
  static const String defaultClientId = 'hmbaehnle_server';

  final String host;
  final int port;
  final String discoveryPrefix;
  final String baseTopic;
  final String clientId;
  final String? username;
  final String? password;
  final bool tls;
}

/// Configured locomotive entry from `hmbaehnle.yaml`.
class LocoConfig {
  const LocoConfig({
    required this.name,
    required this.address,
    this.speedSteps = SpeedSteps.steps14,
  });

  final String name;
  final int address;
  final SpeedSteps speedSteps;
}

/// Complete validated server configuration.
class ServerConfig {
  const ServerConfig({
    required this.lenz,
    required this.mqtt,
    required this.locomotives,
  });

  final LenzConfig lenz;
  final MqttConfig mqtt;
  final List<LocoConfig> locomotives;

  /// Loads and validates configuration from [path].
  static ServerConfig fromFile(String path, {bool demoMode = false}) {
    final file = File(path);
    if (!file.existsSync()) {
      throw ConfigException('Konfigurationsdatei nicht gefunden: $path');
    }
    try {
      final content = file.readAsStringSync();
      return fromYamlString(content, demoMode: demoMode);
    } on FileSystemException catch (e) {
      throw ConfigException('Konfigurationsdatei konnte nicht gelesen werden: $e');
    }
  }

  /// Parses and validates YAML [yamlContent].
  static ServerConfig fromYamlString(
    String yamlContent, {
    bool demoMode = false,
  }) {
    final dynamic parsed;
    try {
      parsed = loadYaml(yamlContent);
    } on YamlException catch (e) {
      throw ConfigException('Ungültiges YAML: ${e.message}');
    }

    if (parsed is! YamlMap) {
      throw const ConfigException('Konfiguration muss ein YAML-Mapping sein.');
    }

    final lenz = _parseLenz(parsed['lenz'], demoMode: demoMode);
    final mqtt = _parseMqtt(parsed['mqtt']);
    final locomotives = _parseLocomotives(parsed['locomotives']);

    return ServerConfig(
      lenz: lenz,
      mqtt: mqtt,
      locomotives: List<LocoConfig>.unmodifiable(locomotives),
    );
  }

  static LenzConfig _parseLenz(Object? raw, {required bool demoMode}) {
    if (raw == null) {
      if (demoMode) {
        return const LenzConfig(host: 'demo');
      }
      throw const ConfigException('Abschnitt "lenz" fehlt.');
    }
    if (raw is! YamlMap) {
      throw const ConfigException('Abschnitt "lenz" muss ein Mapping sein.');
    }

    final host = _optionalTrimmedString(raw['host'], 'lenz.host');
    if ((host == null || host.isEmpty) && !demoMode) {
      throw const ConfigException('"lenz.host" ist erforderlich.');
    }
    final port = _parsePort(
      raw['port'],
      defaultPort: LenzTcpConfig.defaultPort,
      fieldName: 'lenz.port',
    );

    return LenzConfig(
      host: (host == null || host.isEmpty) ? 'demo' : host,
      port: port,
    );
  }

  static MqttConfig _parseMqtt(Object? raw) {
    if (raw is! YamlMap) {
      throw const ConfigException('Abschnitt "mqtt" fehlt oder ist kein Mapping.');
    }

    final host = _requiredString(raw['host'], 'mqtt.host');
    final port = _parsePort(
      raw['port'],
      defaultPort: MqttConfig.defaultPort,
      fieldName: 'mqtt.port',
    );
    final discoveryPrefix = _nonEmptyOrDefault(
      raw['discovery_prefix'],
      MqttConfig.defaultDiscoveryPrefix,
      'mqtt.discovery_prefix',
    );
    final baseTopic = _nonEmptyOrDefault(
      raw['base_topic'],
      MqttConfig.defaultBaseTopic,
      'mqtt.base_topic',
    );
    final clientId = _nonEmptyOrDefault(
      raw['client_id'],
      MqttConfig.defaultClientId,
      'mqtt.client_id',
    );
    final username = _optionalTrimmedString(raw['username'], 'mqtt.username');
    final password = _optionalRawString(raw['password'], 'mqtt.password');
    final tls = _parseBool(raw['tls'], defaultValue: false, fieldName: 'mqtt.tls');

    return MqttConfig(
      host: host,
      port: port,
      discoveryPrefix: discoveryPrefix,
      baseTopic: baseTopic,
      clientId: clientId,
      username: (username != null && username.isEmpty) ? null : username,
      password: (password != null && password.isEmpty) ? null : password,
      tls: tls,
    );
  }

  static List<LocoConfig> _parseLocomotives(Object? raw) {
    if (raw is! YamlList || raw.isEmpty) {
      throw const ConfigException(
        '"locomotives" muss eine nicht-leere Liste sein.',
      );
    }

    final seenAddresses = <int>{};
    final seenNames = <String>{};
    final locos = <LocoConfig>[];

    for (var i = 0; i < raw.length; i++) {
      final entry = raw[i];
      if (entry is! YamlMap) {
        throw ConfigException('locomotives[$i] muss ein Mapping sein.');
      }

      final name = _requiredString(entry['name'], 'locomotives[$i].name');
      final rawAddress = entry['address'];
      if (rawAddress is! int) {
        throw ConfigException(
          'locomotives[$i].address muss eine Ganzzahl (1..9999) sein.',
        );
      }
      if (rawAddress < XpressNetCodec.minAddress ||
          rawAddress > XpressNetCodec.maxAddress) {
        throw ConfigException(
          'locomotives[$i].address ($rawAddress) muss zwischen 1 und 9999 liegen.',
        );
      }

      if (!seenAddresses.add(rawAddress)) {
        throw ConfigException(
          'Doppelte Decoder-Adresse $rawAddress in "locomotives".',
        );
      }
      if (!seenNames.add(name)) {
        throw ConfigException(
          'Doppelter Lokname "$name" in "locomotives".',
        );
      }

      final rawSpeedSteps = entry['speed_steps'];
      final SpeedSteps speedSteps;
      if (rawSpeedSteps == null) {
        speedSteps = SpeedSteps.steps14;
      } else if (rawSpeedSteps is int &&
          (rawSpeedSteps == 14 || rawSpeedSteps == 28 || rawSpeedSteps == 128)) {
        speedSteps = SpeedSteps.fromConfigValue(rawSpeedSteps);
      } else {
        throw ConfigException(
          'locomotives[$i].speed_steps muss 14, 28 oder 128 sein.',
        );
      }

      locos.add(
        LocoConfig(
          name: name,
          address: rawAddress,
          speedSteps: speedSteps,
        ),
      );
    }

    return locos;
  }

  static String _requiredString(Object? value, String fieldName) {
    if (value is! String || value.trim().isEmpty) {
      throw ConfigException('"$fieldName" muss ein nicht-leerer String sein.');
    }
    return value.trim();
  }

  static String? _optionalTrimmedString(Object? value, String fieldName) {
    if (value == null) {
      return null;
    }
    if (value is! String) {
      throw ConfigException('"$fieldName" muss ein String sein.');
    }
    return value.trim();
  }

  static String? _optionalRawString(Object? value, String fieldName) {
    if (value == null) {
      return null;
    }
    if (value is! String) {
      throw ConfigException('"$fieldName" muss ein String sein.');
    }
    return value;
  }

  static String _nonEmptyOrDefault(
    Object? value,
    String fallback,
    String fieldName,
  ) {
    if (value == null) {
      return fallback;
    }
    if (value is! String || value.trim().isEmpty) {
      throw ConfigException('"$fieldName" muss ein nicht-leerer String sein.');
    }
    return value.trim();
  }

  static int _parsePort(
    Object? value, {
    required int defaultPort,
    required String fieldName,
  }) {
    if (value == null) {
      return defaultPort;
    }
    if (value is! int || value < 1 || value > 65535) {
      throw ConfigException('"$fieldName" muss zwischen 1 und 65535 liegen.');
    }
    return value;
  }

  static bool _parseBool(
    Object? value, {
    required bool defaultValue,
    required String fieldName,
  }) {
    if (value == null) {
      return defaultValue;
    }
    if (value is! bool) {
      throw ConfigException('"$fieldName" muss ein Boolean sein.');
    }
    return value;
  }
}
