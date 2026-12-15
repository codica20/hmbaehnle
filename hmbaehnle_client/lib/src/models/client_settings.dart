/// Supported MQTT transport protocols.
enum MqttTransportType {
  tcp,
  webSocket,
}

/// Display modes for locomotive speed in the UI.
enum SpeedDisplayMode {
  percent,
  step,
}

const Object _unset = Object();

/// Persisted user configuration for the MQTT broker and UI preferences.
class ClientSettings {
  const ClientSettings({
    this.host = '',
    this.port,
    this.transportType = MqttTransportType.tcp,
    this.webSocketPath,
    this.useTls = false,
    this.username,
    this.password,
    this.discoveryPrefix = defaultDiscoveryPrefix,
    this.speedDisplayMode = SpeedDisplayMode.percent,
  });

  static const int defaultTcpPort = 1883;
  static const int defaultWebSocketPort = 9001;
  static const String defaultDiscoveryPrefix = 'homeassistant';

  final String host;
  final int? port;
  final MqttTransportType transportType;
  final String? webSocketPath;
  final bool useTls;
  final String? username;
  final String? password;
  final String discoveryPrefix;
  final SpeedDisplayMode speedDisplayMode;

  /// Effective broker port, falling back to the protocol default when omitted.
  int get effectivePort =>
      port ??
      (transportType == MqttTransportType.webSocket
          ? defaultWebSocketPort
          : defaultTcpPort);

  /// Normalized discovery prefix without leading/trailing slashes or whitespace.
  String get effectiveDiscoveryPrefix {
    final trimmed = discoveryPrefix.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    return trimmed.isEmpty ? defaultDiscoveryPrefix : trimmed;
  }

  /// Normalized WebSocket path starting with `/` when provided.
  String get effectiveWebSocketPath {
    final raw = webSocketPath?.trim() ?? '';
    if (raw.isEmpty) {
      return '';
    }
    return raw.startsWith('/') ? raw : '/$raw';
  }

  bool get hasValidBrokerHost => host.trim().isNotEmpty;

  /// Whether two settings objects share the same MQTT connection parameters.
  bool hasSameBrokerConnection(ClientSettings other) {
    return host.trim() == other.host.trim() &&
        effectivePort == other.effectivePort &&
        transportType == other.transportType &&
        effectiveWebSocketPath == other.effectiveWebSocketPath &&
        useTls == other.useTls &&
        (username ?? '') == (other.username ?? '') &&
        (password ?? '') == (other.password ?? '') &&
        effectiveDiscoveryPrefix == other.effectiveDiscoveryPrefix;
  }

  ClientSettings copyWith({
    String? host,
    Object? port = _unset,
    MqttTransportType? transportType,
    Object? webSocketPath = _unset,
    bool? useTls,
    Object? username = _unset,
    Object? password = _unset,
    String? discoveryPrefix,
    SpeedDisplayMode? speedDisplayMode,
  }) {
    return ClientSettings(
      host: host ?? this.host,
      port: identical(port, _unset) ? this.port : port as int?,
      transportType: transportType ?? this.transportType,
      webSocketPath: identical(webSocketPath, _unset)
          ? this.webSocketPath
          : webSocketPath as String?,
      useTls: useTls ?? this.useTls,
      username:
          identical(username, _unset) ? this.username : username as String?,
      password:
          identical(password, _unset) ? this.password : password as String?,
      discoveryPrefix: discoveryPrefix ?? this.discoveryPrefix,
      speedDisplayMode: speedDisplayMode ?? this.speedDisplayMode,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClientSettings &&
            host == other.host &&
            port == other.port &&
            transportType == other.transportType &&
            webSocketPath == other.webSocketPath &&
            useTls == other.useTls &&
            username == other.username &&
            password == other.password &&
            discoveryPrefix == other.discoveryPrefix &&
            speedDisplayMode == other.speedDisplayMode;
  }

  @override
  int get hashCode => Object.hash(
        host,
        port,
        transportType,
        webSocketPath,
        useTls,
        username,
        password,
        discoveryPrefix,
        speedDisplayMode,
      );
}
