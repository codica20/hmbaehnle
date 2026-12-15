import 'package:material_ui/material_ui.dart';

import 'src/services/mqtt_transport_factory.dart';
import 'src/services/settings_repository.dart';
import 'src/state/hmbaehnle_controller.dart';
import 'src/ui/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  final controller = HmBaehnleController(
    settingsRepository: SharedPreferencesSettingsRepository(),
    mqttGateway: createMqttGateway(),
  );
  controller.initialize();

  runApp(HmBaehnleApp(controller: controller));
}
