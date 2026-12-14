import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:hmbaehnle_server/hmbaehnle_server.dart';
import 'package:test/test.dart';

void main() {
  group('DemoLenzCentral', () {
    test('initializes configured locos and supports speed, light, power, estop', () async {
      final central = DemoLenzCentral(
        locomotives: const [
          LocoConfig(name: 'BR 218', address: 3, speedSteps: SpeedSteps.steps14),
          LocoConfig(name: 'ICE 3', address: 42, speedSteps: SpeedSteps.steps128),
        ],
      );
      addTearDown(central.dispose);

      await central.connect();
      expect(central.currentCentralState.connected, isTrue);
      expect(central.currentCentralState.trackPowerOn, isTrue);
      expect(central.currentCentralState.emergencyStop, isFalse);

      final info = await central.queryLocoInfo(3);
      expect(info.speedStep, equals(0));
      expect(info.direction, equals(LocoDirection.forward));
      expect(info.lightOn, isFalse);

      await central.setLocoLight(3, true);
      await central.setLocoSpeed(
        3,
        8,
        LocoDirection.reverse,
        speedSteps: SpeedSteps.steps14,
      );
      expect(central.cachedLocoState(3)?.speedStep, equals(8));
      expect(central.cachedLocoState(3)?.direction, equals(LocoDirection.reverse));
      expect(central.cachedLocoState(3)?.lightOn, isTrue);

      await central.emergencyStop();
      expect(central.currentCentralState.emergencyStop, isTrue);
      expect(central.currentCentralState.trackPowerOn, isTrue);
      expect(central.cachedLocoState(3)?.speedStep, equals(0));
      expect(central.cachedLocoState(3)?.direction, equals(LocoDirection.reverse));
      expect(central.cachedLocoState(3)?.lightOn, isTrue);

      await central.setTrackPower(false);
      expect(central.currentCentralState.trackPowerOn, isFalse);
      await central.setTrackPower(true);
      expect(central.currentCentralState.trackPowerOn, isTrue);
      expect(central.currentCentralState.emergencyStop, isFalse);
    });
  });
}
