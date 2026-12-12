import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

String _read(String name) => File('installer/$name').readAsStringSync();

String _routine(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, isNonNegative, reason: signature);
  final end = source.indexOf('\nend;', start);
  expect(end, greaterThan(start), reason: signature);
  return source.substring(start, end + 5);
}

String _preprocess(
  String source, {
  required bool strict,
  required bool embedded,
}) {
  final active = <bool>[true];
  final output = <String>[];
  for (final line in source.split('\n')) {
    final text = line.trim();
    if (text == '#if PinnedFingerprints != ""') {
      active.add(active.last && strict);
    } else if (text == '#ifdef EmbeddedLibraryIndexParts') {
      active.add(active.last && embedded);
    } else if (text == '#else') {
      final previous = active.removeLast();
      active.add(active.last && !previous);
    } else if (text == '#endif') {
      active.removeLast();
    } else if (active.last) {
      output.add(line);
    }
  }
  expect(active, [true]);
  return output
      .join('\n')
      .replaceAll(
        '{#PinnedFingerprints}',
        strict ? '0123456789ABCDEF0123456789ABCDEF01234567' : '',
      )
      .replaceAll('{#ReleaseTag}', '0.9.98.3+test')
      .replaceAll('{#IndexArchiveName}', 'otzaria-0.9.98-library-index.tar.zst')
      .replaceAll('GetArrayLength(', 'Length(')
      .replaceAll('SetArrayLength(', 'SetLength(');
}

void main() {
  final assistant = _read('download_assistant.iss');
  final deferred = _read('deferred_library_index.iss');
  String? compiler;
  try {
    if (Process.runSync('fpc', ['-iV']).exitCode == 0) compiler = 'fpc';
  } on ProcessException {
    // Free Pascal מריץ את קוד התזמור; המאמת הקריפטוגרפי נבדק בסוויטה שלו.
  }
  final skip = compiler == null
      ? 'נדרש Free Pascal לבדיקת מסלול האינדקס'
      : false;
  late Directory work;
  final probes = <String, String>{};

  setUpAll(() async {
    if (compiler == null) return;
    work = await Directory.systemTemp.createTemp('deferred-index-');
    final template = await File(
      'test/installer/support/deferred_library_index_probe.pas',
    ).readAsString();
    final shared = [
      _read('release_verifier_bundle.iss'),
      for (final name in [
        'JSkipWs',
        'JSkipString',
        'JSkipValue',
        'JRawString',
        'JFind',
        'JArrFirst',
        'JArrNext',
        'JInt',
        'IsSafeName',
        'ReadDeferredIndexCapability',
      ])
        _routine(assistant, 'function $name('),
    ].join('\n\n');
    for (final mode in ['strict', 'unsigned', 'embedded']) {
      String prepare(String source) => _preprocess(
        source,
        strict: mode != 'unsigned',
        embedded: mode == 'embedded',
      );
      final source = template
          .replaceFirst('{SHARED_ROUTINES}', prepare(shared))
          .replaceFirst('{INSTALLER_ROUTINES}', prepare(deferred))
          .replaceFirst(
            '{ASSISTANT_ROUTINES}',
            prepare(_read('download_assistant_deferred_index.iss')),
          );
      final input = File(p.join(work.path, '$mode.pas'));
      await input.writeAsString(source);
      final executable = p.join(
        work.path,
        '$mode${Platform.isWindows ? '.exe' : ''}',
      );
      final result = await Process.run(compiler!, [
        '-o$executable',
        input.path,
      ], workingDirectory: work.path);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      probes[mode] = executable;
    }
  });

  tearDownAll(() async {
    if (compiler != null) await work.delete(recursive: true);
  });

  test('המניפסט המקורי נשמר, ואימות החבילה קודם לדיווח הצלחה', () {
    final parse = _routine(assistant, 'function ParseManifest(');
    expect(
      parse,
      contains("AssetManifest[NA] := JStr(Raw, AssetPos, 'manifestAsset')"),
    );
    final prepare = _routine(assistant, 'function PrepareOutput(');
    expect(
      prepare.indexOf('PrepareDeferredIndexOutput()'),
      lessThan(prepare.indexOf('StrictVerifyOutput()')),
    );
    expect(
      prepare.indexOf('StrictVerifyOutput()'),
      lessThan(prepare.indexOf('ResultText :=')),
    );
    final installer = _routine(deferred, 'function PrepareLibraryIndexParts(');
    expect(
      installer.indexOf('VerifyDeferredIndexManifest('),
      lessThan(installer.indexOf('PrepareSplitArchive(')),
    );
    expect(installer, contains('#ifdef EmbeddedLibraryIndexParts'));
    final main = _routine(
      _read('otzaria.iss'),
      'function PrepareLibraryParts(',
    );
    expect(
      main.indexOf("HasSplitArchiveParts(SourceDir, '{#LibraryArchiveName}')"),
      lessThan(main.indexOf('PrepareLibraryIndexParts(')),
    );
  });

  final scenarios = <String, String>{
    'pins': 'strict',
    'installer-success': 'strict',
    'installer-missing-bundle': 'strict',
    'installer-missing-manifest': 'strict',
    'installer-changed-copy': 'strict',
    'installer-embedded': 'embedded',
    'installer-bad-with-embedded': 'embedded',
    for (final code in [10, 11, 12, 13, 14, 15, 16])
      'installer-reject-$code': 'strict',
    for (final scenario in [
      'success',
      'legacy',
      'books-only',
      'missing-manifest',
      'wrong-repository',
      'wrong-tag',
      'old-installer',
      'unselected-installer',
      'missing-installer',
      'bad-signature',
      'bad-output',
      'network-failure',
    ])
      'assistant-$scenario': 'strict',
    'assistant-unsigned': 'unsigned',
  };
  for (final scenario in scenarios.entries) {
    test('מסלול האינדקס: ${scenario.key}', () async {
      final result = await Process.run(probes[scenario.value]!, [
        scenario.key,
        work.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    }, skip: skip);
  }

  final capabilities = <String, ({Object? value, bool accepted})>{
    'historical': (value: null, accepted: true),
    'valid': (
      value: {
        'schemaVersion': 1,
        'installers': ['otzaria-windows-x64', 'otzaria-windows-arm64'],
      },
      accepted: true,
    ),
    'empty': (
      value: {'schemaVersion': 1, 'installers': <String>[]},
      accepted: false,
    ),
    'future': (
      value: {
        'schemaVersion': 2,
        'installers': ['otzaria-windows-x64'],
      },
      accepted: false,
    ),
    'full': (
      value: {
        'schemaVersion': 1,
        'installers': ['otzaria-windows-full'],
      },
      accepted: false,
    ),
    'duplicate': (
      value: {
        'schemaVersion': 1,
        'installers': ['otzaria-windows-x64', 'otzaria-windows-x64'],
      },
      accepted: false,
    ),
    'nonstring': (
      value: {
        'schemaVersion': 1,
        'installers': [true],
      },
      accepted: false,
    ),
  };
  for (final entry in capabilities.entries) {
    test('יכולת התקנה חתומה: ${entry.key}', () async {
      final fixture = File(p.join(work.path, 'capability-${entry.key}.json'));
      await fixture.writeAsString(
        jsonEncode({
          if (entry.value.value != null)
            'installerCapabilities': {
              'deferredLibraryIndex': entry.value.value,
            },
        }),
      );
      final result = await Process.run(probes['strict']!, [
        'capability',
        work.path,
        fixture.path,
        '${entry.value.accepted}',
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    }, skip: skip);
  }
}
