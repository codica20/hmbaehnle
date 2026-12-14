import 'dart:async';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';

import 'config.dart';

/// In-memory implementation of [LenzCentral] used in `--demo` mode and tests.
class DemoLenzCentral implements LenzCentral {
  DemoLenzCentral({List<LocoConfig> locomotives = const []}) {
    for (final loco in locomotives) {
      _locoCache[loco.address] = LocoState(
        address: loco.address,
        speedStep: 0,
        speedSteps: loco.speedSteps,
        direction: LocoDirection.forward,
        lightOn: false,
      );
    }
  }

  final StreamController<CentralState> _centralStateController =
      StreamController<CentralState>.broadcast();
  final StreamController<LocoState> _locoStateController =
      StreamController<LocoState>.broadcast();

  final Map<int, LocoState> _locoCache = <int, LocoState>{};
  CentralState _centralState = const CentralState();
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
      throw StateError('DemoLenzCentral has been disposed.');
    }
    _emitCentral(
      const CentralState(
        connected: true,
        trackPowerOn: true,
        emergencyStop: false,
      ),
    );
  }

  @override
  Future<void> disconnect() async {
    _emitCentral(_centralState.copyWith(connected: false));
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await disconnect();
    await _centralStateController.close();
    await _locoStateController.close();
  }

  @override
  Future<void> setTrackPower(bool on) async {
    _requireConnected();
    _emitCentral(
      _centralState.copyWith(
        trackPowerOn: on,
        emergencyStop: on ? false : _centralState.emergencyStop,
      ),
    );
  }

  @override
  Future<void> emergencyStop() async {
    _requireConnected();
    _emitCentral(_centralState.copyWith(emergencyStop: true));
    for (final address in _locoCache.keys.toList()) {
      final cached = _locoCache[address]!;
      if (cached.speedStep != 0) {
        _emitLoco(cached.copyWith(speedStep: 0));
      }
    }
  }

  @override
  Future<CentralState> queryCentralStatus() async {
    _requireConnected();
    return _centralState;
  }

  @override
  Future<LocoState> queryLocoInfo(
    int address, {
    SpeedSteps speedSteps = SpeedSteps.steps14,
  }) async {
    _requireConnected();
    final existing = _locoCache[address];
    if (existing != null) {
      return existing;
    }
    final created = LocoState(address: address, speedSteps: speedSteps);
    _emitLoco(created);
    return created;
  }

  @override
  Future<void> setLocoSpeed(
    int address,
    int step,
    LocoDirection direction, {
    SpeedSteps speedSteps = SpeedSteps.steps14,
  }) async {
    _requireConnected();
    final clamped = step.clamp(0, speedSteps.maxStep);
    final previous =
        _locoCache[address] ?? LocoState(address: address, speedSteps: speedSteps);
    final next = previous.copyWith(
      speedStep: clamped,
      speedSteps: speedSteps,
      direction: direction,
    );
    _emitLoco(next);
    if (clamped > 0 && _centralState.emergencyStop) {
      _emitCentral(_centralState.copyWith(emergencyStop: false));
    }
  }

  @override
  Future<void> setLocoLight(int address, bool on) async {
    _requireConnected();
    final previous = _locoCache[address] ?? LocoState(address: address);
    final nextGroup1 =
        on ? (previous.functionsGroup1 | 0x10) : (previous.functionsGroup1 & ~0x10);
    _emitLoco(
      previous.copyWith(
        lightOn: on,
        functionsGroup1: nextGroup1,
      ),
    );
  }

  void _requireConnected() {
    if (!_centralState.connected) {
      throw const LenzConnectionException('DemoLenzCentral is not connected.');
    }
  }

  void _emitCentral(CentralState next) {
    if (next == _centralState) {
      return;
    }
    _centralState = next;
    if (!_centralStateController.isClosed) {
      _centralStateController.add(next);
    }
  }

  void _emitLoco(LocoState next) {
    _locoCache[next.address] = next;
    if (!_locoStateController.isClosed) {
      _locoStateController.add(next);
    }
  }
}
