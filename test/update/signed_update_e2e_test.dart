// End-to-end proof of the signed update path on a real file system:
//
//   old tree + new tree -> tool/release/generate_update_package.dart (patch + full packages)
//   -> SHA256SUMS + otzaria-release-assets.json signed with a THROW-AWAY gpg key
//   -> served over HTTP -> downloadReleaseFile(verify: ReleaseVerifier) -> DifferentialUpdateService
//   -> the real apply code (applySwapPlan on file-list installs, a rename for tree installs)
//   -> the installed files equal the new tree AND equal the SIGNED app-file manifest.
//
// Needs gpg and zstd. CI (signing_update_e2e.yml) sets OTZARIA_E2E_REQUIRED=1 so that a missing
// tool fails instead of skipping; locally the test skips without them.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/differential/differential_update_service.dart';
import 'package:otzaria/update/differential/swap_plan.dart';
import 'package:otzaria/update/differential/zstd_runner.dart';
import 'package:otzaria/update/my_update_widget.dart';
import 'package:otzaria/update/signature/openpgp.dart';
import 'package:otzaria/update/signature/release_verification.dart';
import 'package:otzaria/update/signed_app_files.dart';
import 'package:path/path.dart' as p;

import '../../tool/release/generate_app_file_manifest.dart';
import '../../tool/release/generate_update_package.dart' as builder;
import '../../tool/updater/updater_swap.dart';

const _fromTag = '0.9.97+1';
const _toTag = '0.9.98+2';
final bool _required = Platform.environment['OTZARIA_E2E_REQUIRED'] == '1';

String _posix(String path) =>
    Platform.isWindows && path.length > 1 && path[1] == ':'
    ? '/${path[0].toLowerCase()}${path.substring(2).replaceAll('\\', '/')}'
    : path;

class _Gpg {
  _Gpg(Directory home) : home = home.path;
  final String home;

  Future<String> run(List<String> args) async {
    final result = await Process.run('gpg', [
      '--homedir',
      _posix(home),
      '--batch',
      '--yes',
      '--pinentry-mode',
      'loopback',
      '--passphrase',
      '',
      ...args,
    ]);
    if (result.exitCode != 0) {
      throw StateError('gpg ${args.first} failed: ${result.stderr}');
    }
    return result.stdout as String;
  }
}

Future<bool> _tool(String name) async {
  try {
    return (await Process.run(name, ['--version'])).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

String _sha(File file) =>
    crypto.sha256.convert(file.readAsBytesSync()).toString();

Map<String, String> _hashes(Directory root) => {
  for (final entity in root.listSync(recursive: true, followLinks: false))
    if (entity is File)
      p.relative(entity.path, from: root.path).replaceAll(r'\', '/'): _sha(
        entity,
      ),
};

/// A synthetic app: a big text binary that changes, a random blob that changes, a file that
/// stays, one that is added and one that is removed; on POSIX also a symlink and an exec bit.
void _writeTree(Directory root, {required bool isNew, required bool tree}) {
  void write(String path, List<int> bytes, {bool exec = false}) {
    final file = File(p.join(root.path, path))
      ..parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    if (exec && !Platform.isWindows) {
      Process.runSync('chmod', ['755', file.path]);
    }
  }

  final body = List.generate(3000, (i) => 'otzaria line $i\n').join();
  write(
    'otzaria.exe',
    utf8.encode('$body ${isNew ? 'new' : 'old'}'),
    exec: true,
  );
  write(
    'data/blob.bin',
    List.generate(4096, (i) => (i * (isNew ? 7 : 3)) % 251),
  );
  write('data/same.txt', utf8.encode('unchanged'));
  if (isNew) write('data/added.txt', utf8.encode('added in the new release'));
  if (!isNew) {
    write('data/removed.txt', utf8.encode('removed in the new release'));
  }
  if (tree && !Platform.isWindows) {
    Link(p.join(root.path, 'data/current'))
        .createSync(isNew ? 'blob.bin' : 'same.txt');
  }
}

void main() {
  late Directory tmp;
  late _Gpg gpg;
  late String fingerprint;
  late bool tooling;

  setUpAll(() async {
    tooling = await _tool('gpg') && await _tool('zstd');
    if (!tooling && _required) {
      fail('gpg and zstd are required (OTZARIA_E2E_REQUIRED=1)');
    }
  });

  setUp(() async {
    if (!tooling) return;
    tmp = Directory.systemTemp.createTempSync('signed_e2e_');
    final home = Directory(p.join(tmp.path, 'gnupg'))..createSync();
    if (!Platform.isWindows) await Process.run('chmod', ['700', home.path]);
    gpg = _Gpg(home);
    await gpg.run([
      '--quick-generate-key',
      'Otzaria E2E (TEST) <e2e@example.invalid>',
      'rsa3072',
      'cert',
      '5y',
    ]);
    fingerprint = RegExp(
      r'^fpr:+([0-9A-F]{40}):',
      multiLine: true,
    ).firstMatch(await gpg.run(['--list-keys', '--with-colons']))!.group(1)!;
    await gpg.run(['--quick-add-key', fingerprint, 'rsa3072', 'sign', '1y']);
  });

  tearDown(() async {
    if (!tooling) return;
    await Process.run('gpgconf', [
      '--homedir',
      _posix(p.join(tmp.path, 'gnupg')),
      '--kill',
      'all',
    ]);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<
    ({
      ReleaseVerifier verifier,
      Directory release,
      Directory install,
      Directory newTree,
      HttpServer server,
      List<UpdatePackageAsset> assets,
      String platform,
      String architecture,
    })
  >
  publish({
    required String platform,
    required String architecture,
    required bool tree,
    String installed = _fromTag,
  }) async {
    final oldRoot = Directory(p.join(tmp.path, 'old'))..createSync();
    final newRoot = Directory(p.join(tmp.path, 'new'))..createSync();
    _writeTree(oldRoot, isNew: false, tree: tree);
    _writeTree(newRoot, isNew: true, tree: tree);
    Map<String, Object?> manifest(Directory root, String tag) =>
        buildAppFileManifest(
          releaseTag: tag,
          releaseVersion: tag.split('+').first,
          platform: platform,
          architecture: architecture,
          root: root,
        );
    final oldManifest = manifest(oldRoot, _fromTag);
    final newManifest = manifest(newRoot, _toTag);

    final release = Directory(p.join(tmp.path, 'release'))..createSync();
    for (final variant in builder.UpdatePackageVariant.values) {
      builder.buildUpdatePackage(
        oldManifest: oldManifest,
        oldRoot: oldRoot,
        newManifest: newManifest,
        newRoot: newRoot,
        output: File(
          p.join(
            release.path,
            builder.updatePackageAssetName(
              platform: platform,
              architecture: architecture,
              fromReleaseTag: _fromTag,
              toReleaseTag: _toTag,
              variant: variant,
            ),
          ),
        ),
        variant: variant,
      );
    }
    final appFiles = appFileManifestAssetName(
      platform: platform,
      architecture: architecture,
    );
    File(p.join(release.path, appFiles))
        .writeAsStringSync(jsonEncode(newManifest));

    // the signed lists, exactly in the shape of the real pipeline
    final names = [
      for (final f in release.listSync().whereType<File>()) p.basename(f.path),
    ]..sort();
    String kind(String n) =>
        n.startsWith('otzaria-update-') ? 'update-package' : 'manifest';
    File(p.join(release.path, 'otzaria-release-assets.json')).writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({
        'schemaVersion': 1,
        'project': 'Otzaria',
        'publisher': 'otzaria.org',
        'repository': 'Otzaria/otzaria',
        'releaseTag': _toTag,
        'assets': [
          for (final n in names) {
              'name': n,
              'platform': platform,
              'architecture': architecture,
              'kind': kind(n),
              'size': File(p.join(release.path, n)).lengthSync(),
              'sha256': _sha(File(p.join(release.path, n))),
              'signatureType': 'signed-manifest',
            },
        ],
      })}\n',
    );
    File(p.join(release.path, 'otzaria-release-signing-key.asc'))
        .writeAsStringSync(
          await gpg.run(['--armor', '--export', fingerprint]),
        );
    final listed = [
      for (final f in release.listSync().whereType<File>()) p.basename(f.path),
    ]..sort();
    File(p.join(release.path, 'SHA256SUMS')).writeAsStringSync(
      '${[for (final n in listed) '${_sha(File(p.join(release.path, n)))}  $n'].join('\n')}\n',
    );
    for (final n in ['SHA256SUMS', 'otzaria-release-assets.json']) {
      await gpg.run([
        '--armor',
        '--detach-sign',
        '--output',
        _posix(p.join(release.path, '$n.asc')),
        _posix(p.join(release.path, n)),
      ]);
    }

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final file = File(p.join(release.path, request.uri.pathSegments.last));
      if (file.existsSync()) {
        request.response.add(file.readAsBytesSync());
      } else {
        request.response.statusCode = 404;
      }
      request.response.close();
    });
    String url(String n) => 'http://127.0.0.1:${server.port}/$n';
    final all = [
      for (final f in release.listSync().whereType<File>()) p.basename(f.path),
    ];
    final verifier = ReleaseVerifier(
      releaseTag: _toTag,
      releaseAssets: [
        for (final n in all) {'name': n, 'browser_download_url': url(n)},
      ],
      fetch: fetchSmallFile,
      pinnedFingerprints: [fingerprint],
      installedVersion: installed,
    );
    final install = Directory(p.join(tmp.path, 'install'));
    _writeTree(install, isNew: false, tree: tree);
    return (
      verifier: verifier,
      release: release,
      install: install,
      newTree: newRoot,
      server: server,
      assets: [
        for (final n in all)
          UpdatePackageAsset(
            name: n,
            url: url(n),
            size: File(p.join(release.path, n)).lengthSync(),
          ),
      ],
      platform: platform,
      architecture: architecture,
    );
  }

  DifferentialUpdateService service(
    dynamic rel, {
    required bool tree,
  }) => DifferentialUpdateService(
    installRoot: rel.install as Directory,
    workRoot: Directory(p.join(tmp.path, 'work')),
    platform: rel.platform as String,
    architecture: rel.architecture as String,
    installedReleaseTag: _fromTag,
    preparedRoot: tree
        ? Directory(p.join(tmp.path, '.install.otzaria-update'))
        : null,
    allowUnmanagedFiles: tree,
    zstd: const ZstdRunner(),
    fetchAssets: (_) async => rel.assets as List<UpdatePackageAsset>,
    download: (url, target, {int? expectedSize}) async {
      await downloadReleaseFile(
        target,
        url,
        'otzaria-small-update',
        expectedSize: expectedSize,
        verify: (rel.verifier as ReleaseVerifier).downloadVerifierFor(
          url,
          platforms: [rel.platform as String],
          architectures: [rel.architecture as String],
        ),
      );
      return target;
    },
  );

  Future<void> expectInstalledEqualsSignedTree(
    dynamic rel,
    Directory installed,
  ) async {
    final newHashes = _hashes(rel.newTree as Directory);
    final installedHashes = _hashes(installed);
    // the signed application-file manifest, fetched THROUGH the verifier (digest-checked)
    final bytes = await (rel.verifier as ReleaseVerifier).fetchVerifiedAsset(
      appFileManifestAssetName(
        platform: rel.platform as String,
        architecture: rel.architecture as String,
      ),
      maxBytes: kMaxSignedListBytes,
    );
    final signed = parseSignedAppFileHashes(bytes!);
    for (final entry in signed.entries) {
      expect(
        installedHashes[entry.key],
        entry.value,
        reason: '${entry.key} differs from the signed manifest',
      );
    }
    expect(
      installedHashes,
      newHashes,
      reason: 'the installed tree must equal the new tree',
    );
    expect(
      File(p.join(installed.path, 'data/removed.txt')).existsSync(),
      isFalse,
    );
  }

  for (final tree in [false, if (!Platform.isWindows) true]) {
    final platform = tree ? (Platform.isMacOS ? 'macos' : 'linux') : 'windows';
    final architecture = tree
        ? (Platform.isMacOS ? 'universal' : 'x64')
        : 'x64';
    final label = tree
        ? 'tree install ($platform)'
        : 'file-list install ($platform)';

    group(label, () {
      test('signed patch is verified, applied and the result equals the new signed tree', () async {
        if (!tooling) return markTestSkipped('gpg/zstd missing');
        final rel = await publish(
          platform: platform,
          architecture: architecture,
          tree: tree,
        );
        addTearDown(() => rel.server.close(force: true));

        final prepared = await service(rel, tree: tree).prepare(_toTag);

        if (tree) {
          // the product swaps the prepared copy in by one atomic rename
          final backup = Directory(p.join(tmp.path, 'backup'));
          rel.install.renameSync(backup.path);
          prepared.staged.stagingRoot.renameSync(rel.install.path);
        } else {
          final planFile = await prepared.staged.writeSwapPlan();
          final result = applySwapPlan(
            SwapPlan.decode(planFile.readAsStringSync()),
          );
          expect(
            result.outcome,
            SwapOutcome.succeeded,
            reason: '${result.error}',
          );
        }
        await expectInstalledEqualsSignedTree(rel, rel.install);
        if (tree) {
          expect(
            Link(p.join(rel.install.path, 'data/current')).targetSync(),
            'blob.bin',
            reason: 'the symlink of the new tree',
          );
          if (!Platform.isWindows) {
            expect(
              File(p.join(rel.install.path, 'otzaria.exe')).statSync().mode &
                  0x49,
              isNot(0),
              reason: 'exec bit',
            );
          }
        }
      });

      test('a package modified on the server is refused and the install is untouched', () async {
        if (!tooling) return markTestSkipped('gpg/zstd missing');
        final rel = await publish(
          platform: platform,
          architecture: architecture,
          tree: tree,
        );
        addTearDown(() => rel.server.close(force: true));
        final before = _hashes(rel.install);
        final patch = File(
          p.join(
            rel.release.path,
            builder.updatePackageAssetName(
              platform: platform,
              architecture: architecture,
              fromReleaseTag: _fromTag,
              toReleaseTag: _toTag,
              variant: builder.UpdatePackageVariant.patch,
            ),
          ),
        );
        final bytes = patch.readAsBytesSync()..[bytes0(patch)] ^= 0xff;
        patch.writeAsBytesSync(bytes);

        await expectLater(
          service(rel, tree: tree).prepare(_toTag),
          throwsA(
            isA<ReleaseVerificationException>().having(
              (e) => e.code,
              'code',
              ReleaseVerificationFailure.mismatch,
            ),
          ),
        );
        expect(_hashes(rel.install), before);
      });

      test('a release that is not newer than the installed one is refused (rollback)', () async {
        if (!tooling) return markTestSkipped('gpg/zstd missing');
        final rel = await publish(
          platform: platform,
          architecture: architecture,
          tree: tree,
          installed: '0.9.98+2',
        );
        addTearDown(() => rel.server.close(force: true));
        await expectLater(
          service(rel, tree: tree).prepare(_toTag),
          throwsA(
            isA<ReleaseVerificationException>().having(
              (e) => e.code,
              'code',
              ReleaseVerificationFailure.rollback,
            ),
          ),
        );
      });
    });
  }

  test(
    'the throw-away key verifies through the pure-Dart OpenPGP code',
    () async {
      if (!tooling) return markTestSkipped('gpg/zstd missing');
      final key = parsePublicKeyBlock(
        await gpg.run(['--armor', '--export', fingerprint]),
      );
      expect(key.primary.fingerprint, fingerprint);
    },
  );
}

/// A byte in the middle of the file, so the zip stays parseable-looking but its digest changes.
int bytes0(File file) => file.lengthSync() ~/ 2;
