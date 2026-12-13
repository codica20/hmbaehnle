import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'lenz_central.dart';
import 'lenz_frame_codec.dart';
import 'models.dart';
import 'xpressnet_codec.dart';

/// Configuration for [LenzTcpClient].
class LenzTcpConfig {
  const LenzTcpConfig({
    required this.host,
    this.port = defaultPort,
    this.connectTimeout = const Duration(seconds: 5),
    this.commandTimeout = const Duration(seconds: 5),
    this.keepAliveInterval = const Duration(seconds: 12),
    this.autoReconnect = true,
    this.reconnectMinDelay = const Duration(seconds: 1),
    this.reconnectMaxDelay = const Duration(seconds: 30),
    this.onLog,
  });

  static const int defaultPort = 5550;

  final String host;
  final int port;
  final Duration connectTimeout;
  final Duration commandTimeout;

  /// Interval of inactivity after which a central status keep-alive is sent.
  /// Set to `Duration.zero` to disable periodic keep-alives.
  final Duration keepAliveInterval;

  final bool autoReconnect;
  final Duration reconnectMinDelay;
  final Duration reconnectMaxDelay;

  /// Optional logger callback for diagnostics and invalid frames.
  final void Function(String message)? onLog;
}

class _PendingCommand {
  _PendingCommand({
    required this.payload,
    required this.onMessage,
    required this.onError,
  });

  final Uint8List payload;

  /// Returns `true` when this message satisfied and completed the command.
  final bool Function(XpressNetMessage message) onMessage;
  final void Function(Object error, StackTrace stackTrace) onError;
  Timer? timeoutTimer;
  bool completed = false;
}

/// TCP implementation of [LenzCentral] for the Lenz 23151 LAN/USB interface.
class LenzTcpClient implements LenzCentral {
  LenzTcpClient(this.config);

  final LenzTcpConfig config;

  final StreamController<CentralState> _centralStateController =
      StreamController<CentralState>.broadcast();
  final StreamController<LocoState> _locoStateController =
      StreamController<LocoState>.broadcast();

  final Map<int, LocoState> _locoCache = <int, LocoState>{};
  final Queue<_PendingCommand> _commandQueue = Queue<_PendingCommand>();

  Socket? _socket;
  StreamSubscription<Uint8List>? _socketSubscription;
  late final LenzFrameDecoder _frameDecoder = LenzFrameDecoder(
    onInvalidFrame: (reason) => _log('Frame warning: $reason'),
  );

  CentralState _centralState = const CentralState();
  _PendingCommand? _activeCommand;
  Future<void>? _connectingFuture;

  Timer? _keepAliveTimer;
  Timer? _reconnectTimer;
  Duration? _currentReconnectDelay;
  bool _manualDisconnect = false;
  bool _disposed = false;

  @override
  CentralState get currentCentralState => _centralState;

  @override
  LocoState? cachedLocoState(int address) => _locoCache[address];

  @override
  Stream<CentralState> get centralStateStream => _centralStateController.stream;

  @override
  Stream<LocoState> get locoStateStream => _locoStateController.stream;

  @override
  Future<void> connect() async {
    if (_disposed) {
      throw StateError('LenzTcpClient has been disposed.');
    }
    if (_socket != null) {
      return;
    }
    if (_connectingFuture != null) {
      return _connectingFuture;
    }

    _manualDisconnect = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    final future = _openSocket();
    _connectingFuture = future;
    try {
      await future;
    } finally {
      _connectingFuture = null;
    }
  }

  Future<void> _openSocket() async {
    _log('Connecting to Lenz 23151 at ${config.host}:${config.port}...');
    final socket = await Socket.connect(
      config.host,
      config.port,
      timeout: config.connectTimeout,
    );
    socket.setOption(SocketOption.tcpNoDelay, true);

    _socket = socket;
    _frameDecoder.reset();
    _currentReconnectDelay = null;

    _socketSubscription = socket.listen(
      _onSocketData,
      onError: _onSocketError,
      onDone: _onSocketDone,
      cancelOnError: false,
    );

    _updateCentralState(_centralState.copyWith(connected: true));
    _resetKeepAliveTimer();
    _log('Connected to Lenz 23151.');
  }

  @override
  Future<void> disconnect() async {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeSocket(
      const LenzConnectionException('Disconnected by client.'),
    );
  }

  /// Releases all resources and closes stream controllers.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await disconnect();
    await _centralStateController.close();
    await _locoStateController.close();
  }

  Future<void> _closeSocket(LenzException reason) async {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;

    final sub = _socketSubscription;
    _socketSubscription = null;
    await sub?.cancel();

    final sock = _socket;
    _socket = null;
    if (sock != null) {
      try {
        await sock.close();
      } catch (_) {
        sock.destroy();
      }
    }

    _frameDecoder.reset();
    _failPendingCommands(reason);

    if (_centralState.connected) {
      _updateCentralState(_centralState.copyWith(connected: false));
    }
  }

  void _failPendingCommands(LenzException error) {
    final active = _activeCommand;
    _activeCommand = null;
    if (active != null && !active.completed) {
      active.timeoutTimer?.cancel();
      active.completed = true;
      active.onError(error, StackTrace.current);
    }

    while (_commandQueue.isNotEmpty) {
      final pending = _commandQueue.removeFirst();
      if (!pending.completed) {
        pending.timeoutTimer?.cancel();
        pending.completed = true;
        pending.onError(error, StackTrace.current);
      }
    }
  }

  @override
  Future<void> setTrackPower(bool on) {
    final payload = XpressNetCodec.encodeTrackPower(on);
    return _enqueue<void>(
      payload: payload,
      handleMessage: (msg, completer) {
        if (msg is InterfaceStatusMessage) {
          if (msg.status == InterfaceStatus.ok) {
            _updateCentralState(
              _centralState.copyWith(
                trackPowerOn: on,
                emergencyStop: on ? false : _centralState.emergencyStop,
              ),
            );
            completer.complete();
          } else {
            completer.completeError(_protocolError(msg));
          }
          return true;
        }
        if (msg is CentralBroadcastMessage &&
            msg.trackPowerOn == on &&
            (!on || !msg.emergencyStop)) {
          completer.complete();
          return true;
        }
        return false;
      },
    );
  }

  @override
  Future<void> emergencyStop() {
    final payload = XpressNetCodec.encodeEmergencyStop();
    return _enqueue<void>(
      payload: payload,
      handleMessage: (msg, completer) {
        if (msg is InterfaceStatusMessage) {
          if (msg.status == InterfaceStatus.ok) {
            _applyEmergencyStopToCache();
            completer.complete();
          } else {
            completer.completeError(_protocolError(msg));
          }
          return true;
        }
        if (msg is CentralBroadcastMessage && msg.emergencyStop) {
          completer.complete();
          return true;
        }
        return false;
      },
    );
  }

  @override
  Future<CentralState> queryCentralStatus() {
    final payload = XpressNetCodec.encodeQueryCentralStatus();
    return _enqueue<CentralState>(
      payload: payload,
      handleMessage: (msg, completer) {
        if (msg is CentralStatusMessage) {
          completer.complete(_centralState);
          return true;
        }
        if (msg is InterfaceStatusMessage && msg.status != InterfaceStatus.ok) {
          completer.completeError(_protocolError(msg));
          return true;
        }
        return false;
      },
    );
  }

  @override
  Future<LocoState> queryLocoInfo(
    int address, {
    SpeedSteps speedSteps = SpeedSteps.steps14,
  }) {
    final payload = XpressNetCodec.encodeQueryLocoInfo(address);
    return _enqueue<LocoState>(
      payload: payload,
      handleMessage: (msg, completer) {
        if (msg is LocoInfoMessage) {
          final state = LocoState(
            address: address,
            speedStep: msg.speedStep,
            speedSteps: msg.speedSteps,
            direction: msg.direction,
            lightOn: msg.lightOn,
            functionsGroup1: msg.functionsGroup1,
            busyByOtherThrottle: msg.busyByOtherThrottle,
          );
          _updateLocoState(state);
          completer.complete(state);
          return true;
        }
        if (msg is InterfaceStatusMessage && msg.status != InterfaceStatus.ok) {
          completer.completeError(_protocolError(msg));
          return true;
        }
        return false;
      },
    );
  }

  @override
  Future<void> setLocoSpeed(
    int address,
    int step,
    LocoDirection direction, {
    SpeedSteps speedSteps = SpeedSteps.steps14,
  }) {
    final clampedStep = step.clamp(0, speedSteps.maxStep);
    final payload = XpressNetCodec.encodeLocoSpeed(
      address,
      clampedStep,
      direction,
      speedSteps,
    );
    return _enqueue<void>(
      payload: payload,
      handleMessage: (msg, completer) {
        if (msg is InterfaceStatusMessage) {
          if (msg.status == InterfaceStatus.ok) {
            final previous = _locoCache[address];
            final next = (previous ?? LocoState(address: address)).copyWith(
              speedStep: clampedStep,
              speedSteps: speedSteps,
              direction: direction,
            );
            _updateLocoState(next);
            if (clampedStep > 0 && _centralState.emergencyStop) {
              _updateCentralState(_centralState.copyWith(emergencyStop: false));
            }
            completer.complete();
          } else {
            completer.completeError(_protocolError(msg));
          }
          return true;
        }
        return false;
      },
    );
  }

  @override
  Future<void> setLocoLight(int address, bool on) {
    final previous = _locoCache[address];
    final currentGroup1 = previous?.functionsGroup1 ?? 0;
    final nextGroup1 =
        on ? (currentGroup1 | 0x10) : (currentGroup1 & ~0x10);
    final payload =
        XpressNetCodec.encodeLocoFunctionsGroup1(address, nextGroup1);

    return _enqueue<void>(
      payload: payload,
      handleMessage: (msg, completer) {
        if (msg is InterfaceStatusMessage) {
          if (msg.status == InterfaceStatus.ok) {
            final latest = _locoCache[address] ?? LocoState(address: address);
            final latestGroup1 = latest.functionsGroup1;
            final updatedGroup1 =
                on ? (latestGroup1 | 0x10) : (latestGroup1 & ~0x10);
            _updateLocoState(
              latest.copyWith(
                lightOn: on,
                functionsGroup1: updatedGroup1,
              ),
            );
            completer.complete();
          } else {
            completer.completeError(_protocolError(msg));
          }
          return true;
        }
        return false;
      },
    );
  }

  Future<T> _enqueue<T>({
    required Uint8List payload,
    required bool Function(XpressNetMessage msg, Completer<T> completer)
        handleMessage,
  }) {
    if (_disposed || _socket == null) {
      return Future<T>.error(
        const LenzConnectionException('Not connected to Lenz 23151 interface.'),
      );
    }

    final completer = Completer<T>();
    final cmd = _PendingCommand(
      payload: payload,
      onMessage: (msg) => handleMessage(msg, completer),
      onError: (err, st) {
        if (!completer.isCompleted) {
          completer.completeError(err, st);
        }
      },
    );

    _commandQueue.addLast(cmd);
    _pumpQueue();
    return completer.future;
  }

  void _pumpQueue() {
    if (_activeCommand != null || _commandQueue.isEmpty || _socket == null) {
      return;
    }

    final next = _commandQueue.removeFirst();
    _activeCommand = next;

    try {
      final frame = LenzFrameCodec.encodeFrame(next.payload);
      _socket!.add(frame);
      _resetKeepAliveTimer();
    } catch (error, stackTrace) {
      _activeCommand = null;
      next.completed = true;
      next.onError(
        LenzConnectionException('Failed to write frame: $error'),
        stackTrace,
      );
      _pumpQueue();
      return;
    }

    next.timeoutTimer = Timer(config.commandTimeout, () {
      if (_activeCommand == next && !next.completed) {
        _activeCommand = null;
        next.completed = true;
        next.onError(
          LenzTimeoutException(
            'Timed out waiting for Lenz 23151 response after '
            '${config.commandTimeout.inMilliseconds} ms.',
          ),
          StackTrace.current,
        );
        _pumpQueue();
      }
    });
  }

  void _onSocketData(Uint8List chunk) {
    _resetKeepAliveTimer();
    final payloads = _frameDecoder.add(chunk);
    for (final payload in payloads) {
      final message = XpressNetCodec.decodeMessage(payload);
      _handleDecodedMessage(message);
    }
  }

  void _handleDecodedMessage(XpressNetMessage message) {
    // Always apply global state updates from broadcasts / status replies first.
    switch (message) {
      case CentralBroadcastMessage():
        _updateCentralState(
          _centralState.copyWith(
            trackPowerOn: message.trackPowerOn,
            emergencyStop: message.emergencyStop,
          ),
        );
        if (message.emergencyStop) {
          _applyEmergencyStopToCache();
        }
      case CentralStatusMessage():
        _updateCentralState(
          _centralState.copyWith(
            trackPowerOn: message.trackPowerOn,
            emergencyStop: message.emergencyStop,
          ),
        );
      case LocoTakenOverMessage():
        _log(
          'Loco ${message.address} taken over by another throttle; refreshing.',
        );
        final cachedSteps =
            _locoCache[message.address]?.speedSteps ?? SpeedSteps.steps14;
        unawaited(
          queryLocoInfo(message.address, speedSteps: cachedSteps).then<void>(
            (_) {},
            onError: (Object err) => _log('Takeover refresh failed: $err'),
          ),
        );
      case InterfaceStatusMessage():
      case LocoInfoMessage():
      case UnknownXpressNetMessage():
        break;
    }

    final active = _activeCommand;
    if (active != null && !active.completed) {
      if (active.onMessage(message)) {
        active.timeoutTimer?.cancel();
        active.completed = true;
        _activeCommand = null;
        _pumpQueue();
      }
    }
  }

  void _applyEmergencyStopToCache() {
    _updateCentralState(_centralState.copyWith(emergencyStop: true));
    for (final address in _locoCache.keys.toList()) {
      final cached = _locoCache[address]!;
      if (cached.speedStep != 0) {
        _updateLocoState(cached.copyWith(speedStep: 0));
      }
    }
  }

  void _onSocketError(Object error, StackTrace stackTrace) {
    _log('Socket error: $error');
    _handleUnexpectedDisconnect(
      LenzConnectionException('Socket error: $error'),
    );
  }

  void _onSocketDone() {
    if (_manualDisconnect) {
      return;
    }
    _log('Socket closed by remote host.');
    _handleUnexpectedDisconnect(
      const LenzConnectionException('Connection closed by Lenz 23151.'),
    );
  }

  void _handleUnexpectedDisconnect(LenzException reason) {
    unawaited(
      _closeSocket(reason).then((_) {
        if (!_manualDisconnect && !_disposed && config.autoReconnect) {
          _scheduleReconnect();
        }
      }),
    );
  }

  void _scheduleReconnect() {
    if (_reconnectTimer != null || _manualDisconnect || _disposed) {
      return;
    }
    final delay = _currentReconnectDelay ?? config.reconnectMinDelay;
    final nextMs = (delay.inMilliseconds * 2).clamp(
      config.reconnectMinDelay.inMilliseconds,
      config.reconnectMaxDelay.inMilliseconds,
    );
    _currentReconnectDelay = Duration(milliseconds: nextMs);

    _log('Scheduling reconnect in ${delay.inMilliseconds} ms...');
    _reconnectTimer = Timer(delay, () async {
      _reconnectTimer = null;
      if (_manualDisconnect || _disposed) {
        return;
      }
      try {
        await connect();
        await queryCentralStatus();
      } catch (error) {
        _log('Reconnect attempt failed: $error');
        if (!_manualDisconnect && !_disposed && config.autoReconnect) {
          _scheduleReconnect();
        }
      }
    });
  }

  void _resetKeepAliveTimer() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    if (config.keepAliveInterval <= Duration.zero || _socket == null || _disposed) {
      return;
    }
    _keepAliveTimer = Timer(config.keepAliveInterval, () {
      if (_socket == null || _disposed || _manualDisconnect) {
        return;
      }
      if (_activeCommand == null && _commandQueue.isEmpty) {
        unawaited(
          queryCentralStatus().then<void>(
            (_) {},
            onError: (Object err) => _log('Keep-alive query failed: $err'),
          ),
        );
      } else {
        _resetKeepAliveTimer();
      }
    });
  }

  void _updateCentralState(CentralState next) {
    if (next == _centralState) {
      return;
    }
    _centralState = next;
    if (!_centralStateController.isClosed) {
      _centralStateController.add(next);
    }
  }

  void _updateLocoState(LocoState next) {
    _locoCache[next.address] = next;
    if (!_locoStateController.isClosed) {
      _locoStateController.add(next);
    }
  }

  LenzProtocolException _protocolError(InterfaceStatusMessage msg) {
    return LenzProtocolException(
      'Lenz 23151 returned error status ${msg.status.name} '
      '(0x${msg.rawCode.toRadixString(16)}).',
      errorCode: msg.rawCode,
    );
  }

  void _log(String message) {
    config.onLog?.call(message);
  }
}
