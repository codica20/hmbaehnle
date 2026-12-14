import 'dart:async';
import 'dart:io';

import 'package:hmbaehnle_lenz/hmbaehnle_lenz.dart';
import 'package:hmbaehnle_server/hmbaehnle_server.dart';

Future<void> main(List<String> args) async {
  final CliOptions options;
  try {
    options = CliOptions.parse(args);
  } on FormatException catch (e) {
    stderr.writeln('Fehler in den Kommandozeilen-Optionen: ${e.message}');
    stderr.writeln();
    stderr.writeln(CliOptions.usageText());
    exitCode = 64;
    return;
  }

  if (options.help) {
    stdout.writeln(CliOptions.usageText());
    return;
  }

  final ServerConfig config;
  try {
    config = ServerConfig.fromFile(options.configFile, demoMode: options.demo);
  } on ConfigException catch (e) {
    stderr.writeln('Konfigurationsfehler: ${e.message}');
    exitCode = 1;
    return;
  }

  void logVerbose(String msg) {
    if (options.verbose) {
      stdout.writeln('[${DateTime.now().toIso8601String()}] $msg');
    }
  }

  void logInfo(String msg) {
    stdout.writeln('[${DateTime.now().toIso8601String()}] $msg');
  }

  final topics = MqttTopics(
    baseTopic: config.mqtt.baseTopic,
    discoveryPrefix: config.mqtt.discoveryPrefix,
  );

  final DemoLenzCentral? demoCentral = options.demo
      ? DemoLenzCentral(locomotives: config.locomotives)
      : null;
  final LenzTcpClient? tcpClient = options.demo
      ? null
      : LenzTcpClient(
          LenzTcpConfig(
            host: config.lenz.host,
            port: config.lenz.port,
            onLog: logVerbose,
          ),
        );
  final LenzCentral central = demoCentral ?? tcpClient!;

  final mqtt = MqttClientGateway(
    config: config.mqtt,
    availabilityTopic: topics.availability,
    onLog: logVerbose,
  );

  final bridge = ServerBridge(
    config: config,
    central: central,
    mqtt: mqtt,
    onLog: logVerbose,
  );

  try {
    logInfo(
      'Starte hmbaehnle_server (${options.demo ? 'Demo-Modus' : 'Lenz ${config.lenz.host}:${config.lenz.port}'}) '
      'mit ${config.locomotives.length} Lok(s)...',
    );
    await bridge.start();
    logInfo(
      'Bereit. MQTT-Broker ${config.mqtt.host}:${config.mqtt.port}, '
      'Discovery-Präfix "${config.mqtt.discoveryPrefix}".',
    );
  } catch (e) {
    stderr.writeln('Start fehlgeschlagen: $e');
    await mqtt.dispose();
    await demoCentral?.dispose();
    await tcpClient?.dispose();
    exitCode = 1;
    return;
  }

  final shutdownCompleter = Completer<void>();
  StreamSubscription<ProcessSignal>? sigintSub;
  StreamSubscription<ProcessSignal>? sigtermSub;

  void onSignal(ProcessSignal signal) {
    if (!shutdownCompleter.isCompleted) {
      logInfo('Signal ${signal.name} empfangen, fahre herunter...');
      shutdownCompleter.complete();
    }
  }

  sigintSub = ProcessSignal.sigint.watch().listen(onSignal);
  if (!Platform.isWindows) {
    sigtermSub = ProcessSignal.sigterm.watch().listen(onSignal);
  }

  await shutdownCompleter.future;

  await sigintSub.cancel();
  await sigtermSub?.cancel();

  await bridge.stop();
  await mqtt.dispose();
  await demoCentral?.dispose();
  await tcpClient?.dispose();
  logInfo('hmbaehnle_server beendet.');
}
