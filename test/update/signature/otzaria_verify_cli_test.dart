import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/openpgp.dart';
import 'package:otzaria/update/signature/trusted_release_keys.dart';

import '../../../tool/verify/otzaria_verify.dart' as cli;

const _dir = 'test/update/signature/fixtures/release';
String _fp() => File('$_dir/key.fingerprint').readAsStringSync().trim();

/// Runs the verifier in-process exactly like the compiled binary would.
Future<({int code, Map<String, dynamic> json})> _run(
  List<String> args, {
  Map<String, String> env = const {},
  bool pin = true,
  Iterable<String> revokedSubkeys = kRevokedReleaseSigningSubkeys,
  int minimumKeyUpdateSeconds = kMinimumReleaseKeyBundleUpdatedSeconds,
}) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await cli.run(
    [
      'verify',
      if (pin) ...['--fingerprint', _fp()],
      ...args,
    ],
    out: out,
    err: err,
    environment: env,
    revokedSubkeys: revokedSubkeys,
    minimumKeyUpdateSeconds: minimumKeyUpdateSeconds,
  );
  return (
    code: code,
    json: jsonDecode(out.toString().trim()) as Map<String, dynamic>,
  );
}

List<String> _release({
  String sums = 'SHA256SUMS',
  String sumsSig = 'SHA256SUMS.asc',
  String manifest = 'otzaria-release-assets.json',
  String key = 'key.asc',
  String tag = '1.0.0+5',
  List<String> files = const [],
}) => [
  '--sums',
  '$_dir/$sums',
  '--sums-sig',
  '$_dir/$sumsSig',
  '--key',
  '$_dir/$key',
  '--manifest',
  '$_dir/$manifest',
  '--manifest-sig',
  '$_dir/$manifest.asc',
  '--legacy-manifest',
  '$_dir/otzaria-release-manifest.json',
  '--tag',
  tag,
  for (final f in files) '$_dir/$f',
];

void main() {
  test('a good release with its files exits 0 and reports the files', () async {
    final r = await _run(
      _release(files: ['otzaria-windows.exe', 'otzaria-library.part-001']),
    );
    expect(r.code, 0, reason: '${r.json}');
    expect(r.json['ok'], isTrue);
    expect(r.json['signer'], _fp());
    expect((r.json['files'] as List).length, 2);
    expect((r.json['legacyManifest'] as Map)['checked'], 3);
  });

  test('the pins may come from the environment', () async {
    final r = await _run(
      _release(),
      pin: false,
      env: {'OTZARIA_PINNED_FINGERPRINTS': _fp()},
    );
    expect(r.code, 0);
  });

  test('NO pinned fingerprint is never "ok" (exit 12)', () async {
    final r = await _run(_release(), pin: false);
    expect(r.code, 12);
    expect(r.json['ok'], isFalse);
  });

  for (final (mode, args) in [
    ('manifest', _release()),
    (
      'sums only',
      [
        '--sums',
        '$_dir/SHA256SUMS',
        '--sums-sig',
        '$_dir/SHA256SUMS.asc',
        '--key',
        '$_dir/key.asc',
      ],
    ),
  ]) {
    test('$mode rejects a locally revoked signing subkey', () async {
      final keyBlock = File('$_dir/key.asc').readAsStringSync();
      final subkey = parsePublicKeyBlock(keyBlock).subkeyFingerprints.single;
      final r = await _run(args, revokedSubkeys: [subkey]);
      expect(r.code, 11, reason: '${r.json}');
      expect(r.json['detail'], contains('revoked'));
    });

    test('$mode rejects a key bundle below the local minimum', () async {
      final r = await _run(
        args,
        minimumKeyUpdateSeconds:
            DateTime.utc(2100).millisecondsSinceEpoch ~/ 1000,
      );
      expect(r.code, 11, reason: '${r.json}');
      expect(r.json['detail'], contains('older than the required'));
    });
  }

  group('exit codes', () {
    final cases = <String, (List<String> args, int code)>{
      'attacker signature over the real sums': (
        _release(sumsSig: 'SHA256SUMS.attacker.asc'),
        11,
      ),
      "attacker's own key": (_release(key: 'attacker-key.asc'), 12),
      'old manifest replayed': (
        _release(manifest: 'otzaria-release-assets.old.json'),
        14,
      ),
      'wrong repository': (
        _release(manifest: 'otzaria-release-assets.wrongrepo.json'),
        14,
      ),
      'wrong project': (
        _release(manifest: 'otzaria-release-assets.wrongproject.json'),
        14,
      ),
      'wrong tag': (_release(tag: '2.0.0+1'), 14),
      'manifest disagrees with the sums': (
        _release(manifest: 'otzaria-release-assets.disagree.json'),
        13,
      ),
      'manifest names a file the sums do not list': (
        _release(manifest: 'otzaria-release-assets.notlisted.json'),
        13,
      ),
      'a file that is not listed': (
        _release(files: ['otzaria-release-assets.old.json']),
        13,
      ),
      'rollback': ([..._release(), '--installed-version', '2.0.0'], 16),
      'a missing input file is exit 3': (
        _release(sumsSig: 'no-such-file.asc'),
        3,
      ),
      'unknown option': (['--bogus'], 2),
    };
    cases.forEach((label, c) {
      test(label, () async {
        final r = await _run(c.$1);
        expect(r.code, c.$2, reason: '${r.json}');
        expect(r.json['ok'], isFalse);
      });
    });
  });

  test('a tampered part and a tampered legacy manifest are refused', () async {
    final tmp = Directory.systemTemp.createTempSync('cli_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final part = File('${tmp.path}/otzaria-library.part-001')
      ..writeAsStringSync('library part ONE');
    var r = await _run([..._release(), part.path]);
    expect(r.code, 13, reason: '${r.json}');

    final legacy = File('${tmp.path}/otzaria-release-manifest.json')
      ..writeAsBytesSync(
        File('$_dir/otzaria-release-manifest.tampered.json').readAsBytesSync(),
      );
    final args = _release();
    args[args.indexOf('$_dir/otzaria-release-manifest.json')] = legacy.path;
    r = await _run(args);
    expect(r.code, 13, reason: '${r.json}');
  });

  test('architecture and platform constraints apply to --file', () async {
    var r = await _run([
      ..._release(files: ['otzaria-windows_arm64.exe']),
      '--architecture',
      'x64',
    ]);
    expect(r.code, 13);
    r = await _run([
      ..._release(files: ['otzaria-windows_arm64.exe']),
      '--architecture',
      'arm64',
      '--platform',
      'windows',
    ]);
    expect(r.code, 0, reason: '${r.json}');
  });

  test('--list reads one path per line', () async {
    final tmp = Directory.systemTemp.createTempSync('cli_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final list = File('${tmp.path}/files.txt')
      ..writeAsStringSync(
        '$_dir/otzaria-windows.exe\n\n$_dir/otzaria-linux-arm64.deb\n',
      );
    final r = await _run([..._release(), '--list', list.path]);
    expect(r.code, 0, reason: '${r.json}');
    expect((r.json['files'] as List).length, 2);
  });
}
