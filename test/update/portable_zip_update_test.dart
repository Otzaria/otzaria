import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/differential/swap_plan.dart';
import 'package:otzaria/update/differential/update_engine.dart';
import 'package:otzaria/update/my_update_widget.dart';
import 'package:otzaria/update/signature/release_verification.dart';
import 'package:otzaria/update/verified_artifact.dart';
import 'package:path/path.dart' as p;

import '../../tool/updater/updater_swap.dart';

void main() {
  group('עדכון נייד ב-Windows מחבילת zip (issue #2009)', () {
    late Directory root;
    late Directory install;
    late Directory staging;
    late Directory work;

    void write(Directory dir, String path, String content) {
      final file = File(p.join(dir.path, path));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
    }

    String read(Directory dir, String path) =>
        File(p.join(dir.path, path)).readAsStringSync();

    setUp(() {
      root = Directory.systemTemp.createTempSync('otzaria_portable_2009_');
      install = Directory(p.join(root.path, 'Otzaria Portable'));
      staging = Directory(p.join(root.path, 'otzaria_update', 'otzaria'));
      work = Directory(p.join(root.path, 'otzaria_small_update'));

      write(install, 'otzaria.exe', 'old app');
      write(install, 'crashpad_handler.exe', 'old crashpad');
      write(install, 'data/app.so', 'old app.so');
      write(install, 'old_only.dll', 'old only');
      write(install, 'flutter_windows.dll', 'same engine');
      write(install, 'portable.marker', 'user marker');
      write(install, 'otzaria_data/notes.json', 'user notes');

      write(staging, 'otzaria.exe', 'new app');
      write(staging, 'crashpad_handler.exe', 'new crashpad');
      write(staging, 'otzaria_updater.exe', 'new updater');
      write(staging, 'zstd.exe', 'new zstd');
      write(staging, 'data/app.so', 'new app.so');
      write(staging, 'flutter_windows.dll', 'same engine');
      write(staging, 'portable.marker', '');
      write(staging, 'otzaria_data/notes.json', 'fresh empty data');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    Future<SwapPlan> buildPlan({
      String architecture = 'x64',
      Map<String, String>? signedFileHashes,
    }) => fullPackageSwapPlan(
      installRoot: install,
      stagingRoot: staging,
      backupRoot: Directory(p.join(work.path, kSwapBackupDirName)),
      platform: 'windows',
      architecture: architecture,
      fromReleaseTag: '0.9.97',
      toReleaseTag: '0.9.98',
      relaunchExecutable: p.join(install.path, 'otzaria.exe'),
      waitForPid: 4242,
      signedFileHashes: signedFileHashes,
    );

    test(
      'ARM64 portable update retains its signed file list for retry',
      () async {
        final url = pickWindowsAssetUrl(
          [
            for (final name in [
              'otzaria-windows.zip',
              'otzaria-windows_arm64.zip',
            ])
              {
                'name': name,
                'browser_download_url': 'https://example.com/$name',
              },
          ],
          preferredFormat: 'zip',
          isArmMachine: true,
        )!;
        final entries = [
          for (final path in [
            'otzaria.exe',
            'crashpad_handler.exe',
            'otzaria_updater.exe',
            'zstd.exe',
            'data/app.so',
            'flutter_windows.dll',
          ])
            {
              'path': path,
              'sha256': await sha256Hex(File(p.join(staging.path, path))),
            },
        ];
        final verifier = _PortableManifestVerifier(
          Uint8List.fromList(utf8.encode(jsonEncode({'files': entries}))),
        );
        final prepared = await prepareWindowsPortableUpdate(
          verifier,
          Uri.parse(url).pathSegments.last,
        );
        expect(prepared.signedFileHashes, isNotNull);

        for (var attempt = 0; attempt < 2; attempt++) {
          final plan = await buildPlan(
            architecture: prepared.architecture,
            signedFileHashes: prepared.signedFileHashes,
          );
          expect(plan.architecture, 'arm64');
          expect(plan.files.map((file) => file.path), contains('otzaria.exe'));
        }
        expect(verifier.fetches, 1);
      },
    );

    test('an unsigned x64 fallback keeps the legacy portable path', () async {
      final verifier = ReleaseVerifier(
        releaseTag: '0.9.98',
        releaseAssets: [],
        fetch: (_, {required maxBytes}) => fail('unexpected download'),
        pinnedFingerprints: [],
      );
      final prepared = await prepareWindowsPortableUpdate(
        verifier,
        'otzaria-windows.zip',
      );
      expect(prepared.architecture, 'x64');
      expect(prepared.signedFileHashes, isNull);
    });

    test('התוכנית כוללת רק קובצי אפליקציה שהשתנו, בלי נתוני משתמש '
        '(issue #2009)', () async {
      final plan = await buildPlan();

      expect(
        [for (final file in plan.files) file.path],
        [
          'crashpad_handler.exe',
          'data/app.so',
          'otzaria.exe',
          'otzaria_updater.exe',
          'zstd.exe',
        ],
      );
      expect(plan.removals, isEmpty);
      expect(plan.installRoot, install.absolute.path);
      expect(plan.stagingRoot, staging.absolute.path);
      expect(plan.relaunchExecutable, p.join(install.path, 'otzaria.exe'));
      expect(plan.waitForPid, 4242);
    });

    test('ההחלפה מעדכנת את התיקייה הניידת במקום ושומרת את נתוני המשתמש '
        '(issue #2009)', () async {
      final planFile = await writeSwapPlanFile(await buildPlan(), work);
      expect(
        p.equals(planFile.path, p.join(work.path, kSwapPlanFileName)),
        isTrue,
      );

      final result = applySwapPlan(
        SwapPlan.decode(planFile.readAsStringSync()),
      );

      expect(result.outcome, SwapOutcome.succeeded);
      expect(read(install, 'otzaria.exe'), 'new app');
      expect(read(install, 'crashpad_handler.exe'), 'new crashpad');
      expect(read(install, 'otzaria_updater.exe'), 'new updater');
      expect(read(install, 'data/app.so'), 'new app.so');
      expect(read(install, 'portable.marker'), 'user marker');
      expect(read(install, 'otzaria_data/notes.json'), 'user notes');
      expect(read(install, 'old_only.dll'), 'old only');
      expect(read(install, 'flutter_windows.dll'), 'same engine');
    });
  });
}

class _PortableManifestVerifier extends ReleaseVerifier {
  _PortableManifestVerifier(this.bytes)
    : super(
        releaseTag: '0.9.98',
        releaseAssets: [],
        fetch: (_, {required maxBytes}) => fail('unexpected download'),
      );

  final Uint8List bytes;
  int fetches = 0;

  @override
  Future<Uint8List?> fetchVerifiedAsset(
    String name, {
    required int maxBytes,
    Iterable<String>? platforms,
    Iterable<String>? architectures,
  }) async {
    expect(name, 'otzaria-app-files-windows-arm64.json');
    expect(platforms, ['windows']);
    expect(architectures, ['arm64']);
    fetches++;
    return bytes;
  }
}
