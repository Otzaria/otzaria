import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/differential/swap_plan.dart';
import 'package:otzaria/update/differential/update_engine.dart';
import 'package:otzaria/update/linux_installer.dart';
import 'package:otzaria/update/macos_installer.dart';
import 'package:otzaria/update/my_update_widget.dart'
    show downloadReleaseFile, releaseAssetConstraints;
import 'package:otzaria/update/signature/release_verification.dart';
import 'package:otzaria/update/signed_app_files.dart';
import 'package:otzaria/update/verified_artifact.dart';
import 'package:path/path.dart' as p;

String _sha(List<int> bytes) => crypto.sha256.convert(bytes).toString();

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('verified_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('private directory', () {
    test('is unpredictable, empty and owner-only', () async {
      final a = await createPrivateDirectory(tmp);
      final b = await createPrivateDirectory(tmp);
      expect(a.path, isNot(b.path));
      expect(a.listSync(), isEmpty);
      expect(await isPrivateDirectory(a), isTrue);
      if (!Platform.isWindows) {
        expect(
          (a.statSync().mode & 0x1ff),
          448,
          reason: 'exactly 0700: full rights for the owner, none for others',
        );
      }
    });

    test('a world-accessible directory is not private', () async {
      final dir = Directory(p.join(tmp.path, 'open'))..createSync();
      await Process.run('chmod', ['777', dir.path]);
      expect(await isPrivateDirectory(dir), isFalse);
    }, skip: Platform.isWindows ? 'POSIX permissions' : null);
  });

  test(
    'a 0700 directory that cannot be written is not private (foreign owner)',
    () async {
      final dir = Directory(p.join(tmp.path, 'foreign'))..createSync();
      await Process.run('chmod', ['500', dir.path]);
      addTearDown(() => Process.run('chmod', ['700', dir.path]));
      expect(await isPrivateDirectory(dir), isFalse);
    },
    skip: Platform.isWindows || Platform.environment['USER'] == 'root'
        ? 'POSIX permissions, not root'
        : null,
  );

  group('VerifiedArtifact (TOCTOU)', () {
    late File file;
    late VerifiedArtifact artifact;
    setUp(() {
      final bytes = utf8.encode('the installer bytes that were verified');
      file = File(p.join(tmp.path, 'installer.exe'))..writeAsBytesSync(bytes);
      artifact = VerifiedArtifact(
        file,
        VerifiedFile(
          name: 'installer.exe',
          sha256: _sha(bytes),
          size: bytes.length,
        ),
      );
    });

    test('an untouched file passes and the action runs', () async {
      var ran = false;
      await artifact.runVerified((f) async => ran = true);
      expect(ran, isTrue);
    });

    test(
      'modified between verification and execution: refused, never run',
      () async {
        var ran = false;
        await expectLater(
          artifact.runVerified(
            (f) async => ran = true,
            // the injected change happens after verification, before the launcher's check
            beforeCheck: (f) async => f.writeAsBytesSync(
              utf8.encode('the installer bytes that were TAMPERED!'),
            ),
          ),
          throwsA(
            isA<ReleaseVerificationException>().having(
              (e) => e.code,
              'code',
              ReleaseVerificationFailure.mismatch,
            ),
          ),
        );
        expect(ran, isFalse);
      },
    );

    test('same length, one byte flipped', () async {
      final bytes = Uint8List.fromList(file.readAsBytesSync());
      bytes[3] ^= 1;
      file.writeAsBytesSync(bytes);
      await expectLater(
        artifact.assertUnchanged(),
        throwsA(isA<ReleaseVerificationException>()),
      );
    });

    test('truncated, deleted, replaced by a directory', () async {
      file.writeAsBytesSync([1, 2, 3]);
      await expectLater(
        artifact.assertUnchanged(),
        throwsA(isA<ReleaseVerificationException>()),
      );
      file.deleteSync();
      await expectLater(
        artifact.assertUnchanged(),
        throwsA(isA<ReleaseVerificationException>()),
      );
      Directory(file.path).createSync();
      await expectLater(
        artifact.assertUnchanged(),
        throwsA(isA<ReleaseVerificationException>()),
      );
    });
  });

  group('downloadReleaseFile re-checks the file it extracts', () {
    late HttpServer server;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response.add(utf8.encode('not really a zip'));
        request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    test(
      'a zip changed after the first verification is deleted, not extracted',
      () async {
        final target = File(p.join(tmp.path, 'a.zip'));
        var calls = 0;
        await expectLater(
          downloadReleaseFile(
            target,
            'http://127.0.0.1:${server.port}/a.zip',
            'extracted',
            verify: (file) async {
              calls++;
              if (calls == 2) {
                throw ReleaseVerificationException(
                  ReleaseVerificationFailure.mismatch,
                  'changed',
                );
              }
            },
          ),
          throwsA(isA<ReleaseVerificationException>()),
        );
        expect(
          calls,
          2,
          reason: 'verified once for the download, once before extraction',
        );
        expect(target.existsSync(), isFalse);
        expect(Directory(p.join(tmp.path, 'extracted')).existsSync(), isFalse);
      },
      skip: Platform.isMacOS ? 'macOS does not extract in Dart' : null,
    );
  });

  group('installer scripts check the signed digest at the boundary', () {
    final sha = _sha(utf8.encode('package'));

    test(
      'linux: root installs a private COPY after re-checking the digest',
      () {
        final cmd = buildLinuxInstallCommand(
          packageManager: 'apt',
          packagePath: "/tmp/o'zaria update/otzaria.deb",
          expectedSha256: sha,
        );
        expect(cmd, contains('sha256sum -c'));
        expect(cmd, contains('mktemp -d'));
        expect(cmd, contains(sha));
        expect(
          buildLinuxInstallCommand(
            packageManager: 'apt',
            packagePath: '/tmp/x.deb',
          ),
          "apt install -y '/tmp/x.deb'",
          reason: 'without a signed digest the command is unchanged',
        );
        expect(
          () => buildLinuxInstallCommand(
            packageManager: 'apt',
            packagePath: '/x.deb',
            expectedSha256: "abc'; rm -rf /",
          ),
          throwsArgumentError,
        );
      },
    );

    test(
      'linux: a package changed after verification is not installed',
      () async {
        final bin = Directory(p.join(tmp.path, 'bin'))..createSync();
        final marker = File(p.join(tmp.path, 'apt-called'));
        File(p.join(bin.path, 'apt')).writeAsStringSync(
          '#!/bin/sh\necho "\$@" > "${marker.path}"\n',
        );
        await Process.run('chmod', ['+x', p.join(bin.path, 'apt')]);
        final pkg = File(p.join(tmp.path, 'otzaria.deb'))
          ..writeAsStringSync('package');
        final cmd = buildLinuxInstallCommand(
          packageManager: 'apt',
          packagePath: pkg.path,
          expectedSha256: sha,
        );
        Future<ProcessResult> run() => Process.run(
          'bash',
          [
            '-c',
            cmd,
          ],
          environment: {'PATH': '${bin.path}:${Platform.environment['PATH']}'},
        );

        var result = await run();
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(marker.existsSync(), isTrue);
        marker.deleteSync();

        pkg.writeAsStringSync('TAMPERED');
        result = await run();
        expect(result.exitCode, isNot(0));
        expect(marker.existsSync(), isFalse, reason: 'apt must never see it');
      },
      skip: Platform.isLinux ? null : 'needs GNU sha256sum (Linux CI)',
    );

    test(
      'macOS: the script copies, hashes the copy and extracts the copy',
      () async {
        final script = buildMacUpdateScript(
          zipPath: '/tmp/otzaria.zip',
          appBundlePath: '/Applications/Otzaria.app',
          appPid: 42,
          relaunchApp: false,
          expectedSha256: sha,
        );
        expect(script, contains('shasum -a 256'));
        expect(script, contains(sha));
        expect(script, contains('ditto -x -k "\$WORK/update.zip"'));
        final file = File(p.join(tmp.path, 'u.command'))
          ..writeAsStringSync(script);
        if (!Platform.isWindows) {
          // (on Windows runners `bash` may be WSL, which cannot read the path)
          final syntax = await Process.run('bash', ['-n', file.path]);
          expect(syntax.exitCode, 0, reason: '${syntax.stderr}');
        }
        expect(
          buildMacUpdateScript(
            zipPath: '/tmp/otzaria.zip',
            appBundlePath: '/Applications/Otzaria.app',
            appPid: 42,
            relaunchApp: false,
          ),
          isNot(contains('shasum')),
        );
      },
    );
  });

  group('self-updater plan digest', () {
    test('a plan changed after it was written is refused', () {
      final bytes = Uint8List.fromList(utf8.encode('{"plan":1}'));
      final digest = _sha(bytes);
      expect(swapPlanMatchesDigest(bytes, digest), isTrue);
      expect(swapPlanMatchesDigest(bytes, digest.toUpperCase()), isTrue);
      expect(
        swapPlanMatchesDigest(
          Uint8List.fromList(utf8.encode('{"plan":2}')),
          digest,
        ),
        isFalse,
      );
      expect(
        swapPlanMatchesDigest(bytes, null),
        isTrue,
        reason: 'old launches',
      );
    });
  });

  group('signed application files', () {
    Uint8List manifest(List<Map<String, Object?>> files) =>
        Uint8List.fromList(utf8.encode(jsonEncode({'files': files})));

    test('parse and compare', () {
      final signed = parseSignedAppFileHashes(
        manifest([
          {'path': 'otzaria.exe', 'sha256': 'a' * 64, 'size': 1},
          {'path': 'data/x.bin', 'sha256': 'b' * 64, 'size': 1},
        ]),
      );
      requireStagedTreeMatchesSignedFiles({'otzaria.exe': 'a' * 64}, signed);
      for (final staged in [
        {'otzaria.exe': 'c' * 64},
        {'evil.dll': 'a' * 64},
      ]) {
        expect(
          () => requireStagedTreeMatchesSignedFiles(staged, signed),
          throwsA(isA<ReleaseVerificationException>()),
        );
      }
    });

    test('malformed manifests are refused', () {
      for (final bad in [
        manifest([]),
        manifest([
          {'path': '../x', 'sha256': 'a' * 64},
        ]),
        manifest([
          {'path': 'a', 'sha256': 'A' * 64},
        ]),
        manifest([
          {'path': 'a', 'sha256': 'a' * 64},
          {'path': 'a', 'sha256': 'a' * 64},
        ]),
        Uint8List.fromList(utf8.encode('nope')),
      ]) {
        expect(
          () => parseSignedAppFileHashes(bad),
          throwsA(isA<ReleaseVerificationException>()),
        );
      }
    });

    test(
      'the swap plan of an extracted full package is built from SIGNED hashes',
      () async {
        final install = Directory(p.join(tmp.path, 'install'))..createSync();
        final staging = Directory(p.join(tmp.path, 'staging'))..createSync();
        final backup = Directory(p.join(tmp.path, 'backup'));
        File(p.join(staging.path, 'otzaria.exe')).writeAsStringSync('new app');
        final good = {'otzaria.exe': _sha(utf8.encode('new app'))};

        Future<SwapPlan> plan(Map<String, String>? signed) =>
            fullPackageSwapPlan(
              installRoot: install,
              stagingRoot: staging,
              backupRoot: backup,
              platform: 'windows',
              architecture: 'x64',
              fromReleaseTag: '1',
              toReleaseTag: '2',
              signedFileHashes: signed,
            );

        expect((await plan(good)).files.single.sha256, good.values.single);
        expect(
          (await plan(null)).files,
          hasLength(1),
          reason: 'not configured',
        );

        // the extracted tree is modified after extraction, before the plan is built
        File(p.join(staging.path, 'otzaria.exe')).writeAsStringSync('EVIL app');
        await expectLater(
          plan(good),
          throwsA(isA<ReleaseVerificationException>()),
        );
        File(p.join(staging.path, 'extra.dll')).writeAsStringSync('x');
        File(p.join(staging.path, 'otzaria.exe')).writeAsStringSync('new app');
        await expectLater(
          plan(good),
          throwsA(isA<ReleaseVerificationException>()),
          reason: 'a file the signed list does not know',
        );
      },
    );
  });

  group('asset constraints', () {
    test('per OS and CPU', () {
      var c = releaseAssetConstraints(
        operatingSystem: 'windows',
        isArm64Machine: false,
      );
      expect(c.architectures, ['x64']);
      c = releaseAssetConstraints(
        operatingSystem: 'windows',
        isArm64Machine: true,
      );
      expect(c.architectures, ['arm64', 'x64']);
      c = releaseAssetConstraints(
        operatingSystem: 'linux',
        isArm64Machine: true,
      );
      expect(c.platforms, ['linux']);
      expect(c.architectures, ['arm64']);
      c = releaseAssetConstraints(
        operatingSystem: 'macos',
        isArm64Machine: true,
      );
      expect(c.architectures, ['universal']);
    });
  });
}
