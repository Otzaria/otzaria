import 'dart:io';

import 'package:otzaria_search_engine/src/hook/cargo_build.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  for (final workflow in [
    'installed_plugin_probe_linux.yml',
    'perf_probe_paired.yml',
  ]) {
    test('$workflow exposes its isolated Rust homes to native hooks', () {
      final temp = Directory.systemTemp.createTempSync('native-hook-layout-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final document = loadYaml(
        File('.github/workflows/$workflow').readAsStringSync(),
      ) as YamlMap;
      final preparations = <String>[
        for (final job in (document['jobs'] as YamlMap).values)
          if ((job as YamlMap)['steps'] case final YamlList steps)
            for (final step in steps)
              if ((step as YamlMap)['run'] case final String script)
                if (script.contains('echo "CARGO_HOME=') &&
                    script.contains('echo "RUSTUP_HOME='))
                  script,
      ];
      expect(preparations, hasLength(1));

      String home(String key) {
        final match = RegExp('echo "$key=([^"\\n]+)"')
            .firstMatch(preparations.single)!;
        final path = p.normalize(
          match.group(1)!.replaceAll(r'$RUNNER_TEMP', temp.path),
        );
        expect(
          p.isWithin(temp.path, path),
          isTrue,
          reason: 'The workflow must retain its isolated toolchain.',
        );
        return path;
      }

      final cargoHome = home('CARGO_HOME');
      final rustupHome = home('RUSTUP_HOME');
      final bin = Directory(p.join(cargoHome, 'bin'))
        ..createSync(recursive: true);
      Directory(rustupHome).createSync(recursive: true);
      final suffix = Platform.isWindows ? '.exe' : '';
      File(p.join(bin.path, 'rustup$suffix')).createSync();

      // Flutter's native hook environment omits the configured homes. Exercise
      // the pinned engine's actual recovery contract with the workflow paths.
      expect(
        rustupEnvironment(
          p.join(bin.path, 'cargo$suffix'),
          hostEnvironment: const {},
        ),
        {'CARGO_HOME': cargoHome, 'RUSTUP_HOME': rustupHome},
      );
    });
  }
}
