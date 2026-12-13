import 'models.dart';

/// Abstract interface for controlling a Lenz command station (real or demo).
abstract interface class LenzCentral {
  /// Latest known command station state.
  CentralState get currentCentralState;

  /// Latest cached state for locomotive [address], if known.
  LocoState? cachedLocoState(int address);

  /// Broadcast stream of command station state changes.
  Stream<CentralState> get centralStateStream;

  /// Broadcast stream of locomotive state changes.
  Stream<LocoState> get locoStateStream;

  /// Opens the connection to the command station.
  Future<void> connect();

  /// Closes the connection cleanly.
  Future<void> disconnect();

  /// Turns track power on (`true`, `0x21 0x81`) or off (`false`, `0x21 0x80`).
  Future<void> setTrackPower(bool on);

  /// Sends a global emergency stop (`0x80`) while keeping track power active.
  Future<void> emergencyStop();

  /// Requests the current command station status (`0x21 0x24`).
  Future<CentralState> queryCentralStatus();

  /// Requests current speed, direction, and F0..F4 state for [address].
  Future<LocoState> queryLocoInfo(
    int address, {
    SpeedSteps speedSteps = SpeedSteps.steps14,
  });

  /// Sets speed [step] (`0..speedSteps.maxStep`) and [direction] for [address].
  Future<void> setLocoSpeed(
    int address,
    int step,
    LocoDirection direction, {
    SpeedSteps speedSteps = SpeedSteps.steps14,
  });

  /// Turns headlight F0 [on] or off for [address], preserving F1..F4.
  Future<void> setLocoLight(int address, bool on);
}
