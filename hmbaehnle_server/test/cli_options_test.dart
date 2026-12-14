import 'package:hmbaehnle_server/hmbaehnle_server.dart';
import 'package:test/test.dart';

void main() {
  group('CliOptions', () {
    test('uses default options when no arguments are passed', () {
      final options = CliOptions.parse([]);
      expect(options.configFile, equals('hmbaehnle.yaml'));
      expect(options.demo, isFalse);
      expect(options.verbose, isFalse);
      expect(options.help, isFalse);
    });

    test('parses short and long options', () {
      final short = CliOptions.parse(['-C', '/etc/hm.yaml', '-v', '-h']);
      expect(short.configFile, equals('/etc/hm.yaml'));
      expect(short.verbose, isTrue);
      expect(short.help, isTrue);

      final long = CliOptions.parse([
        '--config-file',
        'custom.yaml',
        '--demo',
        '--verbose',
      ]);
      expect(long.configFile, equals('custom.yaml'));
      expect(long.demo, isTrue);
      expect(long.verbose, isTrue);
    });

    test('throws FormatException on unknown flag or extra positional arg', () {
      expect(() => CliOptions.parse(['--unknown']), throwsFormatException);
      expect(() => CliOptions.parse(['extra.yaml']), throwsFormatException);
      expect(() => CliOptions.parse(['-C', '   ']), throwsFormatException);
    });
  });
}
