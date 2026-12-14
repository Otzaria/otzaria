import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/library_metadata_store.dart';

import '../../../tool/verify/otzaria_verify.dart' as cli;

const _dir = 'test/update/signature/fixtures/library_metadata';

String get _fingerprint =>
    (jsonDecode(File('$_dir/vectors.json').readAsStringSync())
            as Map)['fingerprint']
        as String;

/// Runs `otzaria_verify library-metadata` in-process, like the compiled binary the assistants call.
Future<({int code, Map<String, dynamic> json})> _run({
  String document = 'docs/d5.json',
  String? state,
  String now = '2026-12-08T12:00:00Z',
  bool offline = false,
  List<String> extra = const [],
  bool pin = true,
}) async {
  final out = StringBuffer();
  final code = await cli.run(
    [
      'library-metadata',
      if (pin) ...['--fingerprint', _fingerprint],
      '--document',
      '$_dir/$document',
      '--document-key',
      '$_dir/key.asc',
      '--sums',
      '$_dir/SHA256SUMS',
      '--sums-key',
      '$_dir/key.asc',
      '--manifest',
      '$_dir/otzaria-release-manifest.json',
      '--app-tag',
      '0.9.98.3+809',
      '--now',
      now,
      '--minimum-sequence',
      '1',
      if (state != null) ...['--state', state],
      if (offline) '--offline',
      ...extra,
    ],
    out: out,
    err: StringBuffer(),
    environment: const {},
  );
  return (
    code: code,
    json: jsonDecode(out.toString().trim()) as Map<String, dynamic>,
  );
}

void main() {
  late Directory temp;
  late String state;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('otzaria_verify_metadata');
    state = '${temp.path}/state.json';
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test(
    'an authentic document exits 0, reports freshness and records the state',
    () async {
      final r = await _run(state: state);
      expect(r.code, 0);
      expect(r.json['result'], 'accepted');
      expect(r.json['kind'], 'first');
      expect(r.json['freshness'], 'fresh');
      expect(r.json['allowAutomaticUpdate'], isTrue);
      expect(r.json['libraryReleaseTag'], 'v42-20261206004418');
      final stored = jsonDecode(File(state).readAsStringSync()) as Map;
      expect((stored['releases'] as Map)['0.9.98.3+809']['sequence'], 5);
    },
  );

  test(
    'a rollback exits 20 and leaves the state file byte for byte as it was',
    () async {
      expect(
        (await _run(document: 'docs/d7-update.json', state: state)).code,
        0,
      );
      final before = File(state).readAsStringSync();
      final r = await _run(state: state);
      expect((r.code, r.json['code']), (20, 'rollback'));
      expect(File(state).readAsStringSync(), before);
      expect(
        (await _run(state: state, offline: true)).json['code'],
        'rollback',
      );
    },
  );

  test(
    'an expired document is ignored online (exit 21) and stored nowhere',
    () async {
      final r = await _run(state: state, now: '2026-12-30T12:00:00Z');
      expect(
        (r.code, r.json['result'], r.json['code']),
        (21, 'ignored', 'expired'),
      );
      expect(File(state).existsSync(), isFalse);
    },
  );

  test(
    'offline never reports fresh; an expired copy carries the stale warning',
    () async {
      final unverified = await _run(offline: true);
      expect(unverified.json['freshness'], 'unverified-offline');
      expect(unverified.json['allowAutomaticUpdate'], isFalse);
      final stale = await _run(offline: true, now: '2027-01-30T12:00:00Z');
      expect(stale.code, 0);
      expect(stale.json['freshness'], 'stale-offline');
      expect(stale.json['warning'], contains('may not be current'));
    },
  );

  test('no pinned fingerprint, a missing signature file and a missing option all fail closed', () async {
    expect((await _run(pin: false)).json['code'], 'bad-signature');
    final unsigned = await _run(document: 'docs/d-unsigned.json');
    expect(
      (unsigned.code, unsigned.json['code']),
      (cli.exitUnreadable, 'unreadable'),
    );
    final out = StringBuffer();
    expect(
      await cli.run(
        ['library-metadata', '--app-tag', 'x'],
        out: out,
        err: StringBuffer(),
        environment: const {},
      ),
      cli.exitUsage,
    );
  });

  test('the built-in floor is applied', () async {
    final r = await _run(extra: ['--minimum-sequence', '6']);
    expect((r.code, r.json['code']), (20, 'below-floor'));
  });

  test('a zero floor does not permit automatic use', () async {
    final result = await _run(state: state, extra: ['--minimum-sequence', '0']);
    expect(result.code, 0);
    expect(result.json['allowAutomaticUpdate'], isFalse);
  });

  test(
    'without durable state an authentic document cannot drive selection',
    () async {
      final result = await _run();
      expect(result.code, 0);
      expect(result.json['allowAutomaticUpdate'], isFalse);
    },
  );

  test('concurrent CLI calls share the state transaction', () async {
    final outcomes = await Future.wait([
      _run(document: 'docs/d7-update.json', state: state),
      _run(state: state),
    ]);
    expect(outcomes.first.code, 0);
    expect(outcomes.last.code, anyOf(0, cli.exitLibraryMetadataRejected));
    expect(
      (await LibraryMetadataStateStore(File(state)).read('0.9.98.3+809'))!
          .sequence,
      7,
    );
  });

  test(
    'a linked state path fails clearly and preserves the existing target',
    () async {
      expect((await _run(state: state)).code, 0);
      final before = await File(state).readAsString();
      final link = Link('${temp.path}/state-link.json');
      await link.create(state);
      final result = await _run(
        document: 'docs/d7-update.json',
        state: link.path,
      );
      expect(result.code, cli.exitUnreadable);
      expect(result.json['detail'], contains('must not be a symbolic link'));
      expect(
        await FileSystemEntity.type(link.path, followLinks: false),
        FileSystemEntityType.link,
      );
      expect(await File(state).readAsString(), before);
    },
    skip: Platform.isWindows,
  );

  test('a ledger tag must match the authenticated sequence', () async {
    final result = await _run(state: state, extra: ['--ledger-tag', 'meta-7']);
    expect((result.code, result.json['code']), (20, 'tag-mismatch'));
    expect(File(state).existsSync(), isFalse);
  });

  test(
    'invalid floors and unconfigured automatic selection fail explicitly',
    () async {
      for (final value in ['-1', 'invalid', '9007199254740992']) {
        expect(
          (await _run(extra: ['--minimum-sequence', value])).code,
          cli.exitUsage,
        );
      }
      final output = '${temp.path}/selected.json';
      expect(
        (await _run(state: state, extra: ['--output-manifest', output])).code,
        cli.exitUsage,
      );
      expect(File(output).existsSync(), isFalse);
      expect(File(state).existsSync(), isFalse);
    },
  );

  test(
    'help explains the explicit opt-in and persistent-state contract',
    () async {
      final out = StringBuffer();
      final code = await cli.run(
        ['library-metadata', '--help'],
        out: out,
        err: StringBuffer(),
      );
      expect(code, 0);
      expect(out.toString(), contains('--output-manifest'));
      expect(out.toString(), contains('LedgerMinimumSequence'));
      expect(out.toString(), contains('Without --state'));
    },
  );
}
