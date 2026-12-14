import 'package:args/args.dart';

/// Parsed command-line options for `hmbaehnle_server`.
class CliOptions {
  const CliOptions({
    required this.configFile,
    required this.demo,
    required this.verbose,
    required this.help,
  });

  static const String defaultConfigFile = 'hmbaehnle.yaml';

  final String configFile;
  final bool demo;
  final bool verbose;
  final bool help;

  static ArgParser buildParser() {
    return ArgParser()
      ..addOption(
        'config-file',
        abbr: 'C',
        defaultsTo: defaultConfigFile,
        valueHelp: 'pfad',
        help: 'Pfad zur YAML-Konfigurationsdatei.',
      )
      ..addFlag(
        'demo',
        negatable: false,
        defaultsTo: false,
        help: 'Startet im Demo-Modus ohne Verbindung zur Lenz-Anlage.',
      )
      ..addFlag(
        'verbose',
        abbr: 'v',
        negatable: false,
        defaultsTo: false,
        help: 'Aktiviert ausführliches Logging.',
      )
      ..addFlag(
        'help',
        abbr: 'h',
        negatable: false,
        defaultsTo: false,
        help: 'Zeigt diese Hilfe an.',
      );
  }

  /// Parses [args] or throws [FormatException] on invalid flags or extra args.
  static CliOptions parse(List<String> args) {
    final parser = buildParser();
    final results = parser.parse(args);
    if (results.rest.isNotEmpty) {
      throw FormatException(
        'Unerwartete Positionsargumente: ${results.rest.join(' ')}',
      );
    }

    final configFile = (results['config-file'] as String).trim();
    if (configFile.isEmpty) {
      throw const FormatException('--config-file darf nicht leer sein.');
    }

    return CliOptions(
      configFile: configFile,
      demo: results['demo'] as bool,
      verbose: results['verbose'] as bool,
      help: results['help'] as bool,
    );
  }

  static String usageText() {
    return 'Verwendung: hmbaehnle_server [Optionen]\n\n'
        '${buildParser().usage}';
  }
}
