import 'package:material_ui/material_ui.dart';

import '../state/hmbaehnle_controller.dart';
import 'main_screen.dart';

/// Root Flutter widget for the HmBaehnle desktop/mobile/web client.
class HmBaehnleApp extends StatelessWidget {
  const HmBaehnleApp({
    super.key,
    required this.controller,
  });

  final HmBaehnleController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'HmBaehnle',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: MainScreen(controller: controller),
    );
  }
}
