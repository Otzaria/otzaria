import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/library_metadata.dart';

/// The same fixtures and expectations are checked by
/// tool/release/test_library_metadata.py (SharedVectors); regenerate both with
/// tool/release/make_library_metadata_fixtures.py.
const _dir = 'test/update/signature/fixtures/library_metadata';

Uint8List _bytes(String name) => File('$_dir/$name').readAsBytesSync();

LibraryMetadataState? _state(Object? json) =>
    json == null ? null : LibraryMetadataState.tryFromJson(json);

Map<String, Object?> _expectedState(LibraryMetadataState? s) =>
    s?.toJson() ?? {};

void main() {
  final vectors = jsonDecode(
    File('$_dir/vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  group('canonical JSON (same bytes as Python)', () {
    test('sorted keys, no whitespace, UTF-8', () {
      expect(
        utf8.decode(
          canonicalJsonBytes({
            'b': [1, 'ש'],
            'a': null,
          }),
        ),
        '{"a":null,"b":[1,"ש"]}',
      );
    });

    test('astral keys sort by code point, not by UTF-16 unit', () {
      expect(
        utf8.decode(canonicalJsonBytes({'\u{1F600}': 1, '～': 2})),
        '{"～":2,"\u{1F600}":1}',
      );
    });

    test('control characters are escaped in lowercase hex, DEL is not', () {
      expect(
        utf8.decode(canonicalJsonBytes('a\n\u0001"\\\u007f')),
        '"a\\n\\u0001\\"\\\\\u007f"',
      );
    });

    test('floating point numbers are refused', () {
      expect(() => canonicalJsonBytes(1.5), throwsFormatException);
      expect(
        () => canonicalJsonBytes({
          'a': [2.0],
        }),
        throwsFormatException,
      );
    });

    test('content digest covers the tag and the components only', () {
      expect(
        libraryContentDigest('v1', [
          {'x': 1},
        ]),
        sha256Hex(
          utf8.encode('{"components":[{"x":1}],"libraryReleaseTag":"v1"}'),
        ),
      );
    });
  });

  group('shared vectors', () {
    final cases = (vectors['cases'] as List).cast<Map<String, dynamic>>();
    test(
      'there are enough of them',
      () => expect(cases.length, greaterThanOrEqualTo(25)),
    );
    for (final c in cases) {
      test(c['name'] as String, () {
        final expected = c['expect'] as Map<String, dynamic>;
        final doc = c['document'] as String;
        final sums = c['sums'] as String;

        LibraryMetadataVerdict run() => verifyLibraryMetadata(
          document: _bytes(doc),
          documentSignature: _bytesOrEmpty('$doc.asc'),
          documentKey: _bytes(c['key'] as String),
          sums: _bytes(sums),
          sumsSignature: _bytes('$sums.asc'),
          sumsKey: _bytes(c['sumsKey'] as String),
          manifest: _bytes(c['manifest'] as String),
          appTag: c['appTag'] as String,
          libraryTag:
              c['libraryTag'] as String? ??
              (jsonDecode(utf8.decode(_bytes(doc))) as Map)['libraryReleaseTag']
                  as String,
          pinnedFingerprints: [vectors['fingerprint'] as String],
          now: DateTime.parse(c['now'] as String),
          state: _state(c['state']),
          offline: c['offline'] as bool,
          minimumSequence: c['minimumSequence'] as int,
          revokedSubkeys: (c['revokedSubkeys'] as List).cast<String>(),
        );

        if (expected['result'] == 'rejected') {
          expect(
            run,
            throwsA(
              isA<LibraryMetadataException>().having(
                (e) => e.code,
                'code',
                expected['code'],
              ),
            ),
          );
          return;
        }
        final verdict = run();
        if (expected['result'] == 'ignored') {
          expect(verdict.accepted, isFalse);
          expect(verdict.expired, isTrue);
          expect(verdict.state, isNull);
          expect(verdict.allowAutomaticUpdate, isFalse);
          return;
        }
        expect(verdict.accepted, isTrue);
        expect(verdict.kind!.name, expected['kind']);
        expect(verdict.freshness!.code, expected['freshness']);
        expect(verdict.allowAutomaticUpdate, expected['allowAutomaticUpdate']);
        expect(
          verdict.state!.toJson(),
          _expectedState(_state(expected['state'])),
        );
        expect(
          verdict.warning != null,
          expected['freshness'] == 'stale-offline',
        );
      });
    }
  });

  group('state serialisation', () {
    test('round trips and refuses damaged values', () {
      final s = LibraryMetadataState(
        sequence: 3,
        documentDigest: 'a' * 64,
        contentDigest: 'b' * 64,
        notAfter: '2026-12-22T12:00:00Z',
        highWaterIssuedAt: '2026-12-08T12:00:00Z',
      );
      expect(LibraryMetadataState.tryFromJson(s.toJson()), s);
      expect(
        LibraryMetadataState.tryFromJson({...s.toJson(), 'sequence': 0}),
        isNull,
      );
      expect(
        LibraryMetadataState.tryFromJson({
          ...s.toJson(),
          'documentDigest': 'x',
        }),
        isNull,
      );
      expect(LibraryMetadataState.tryFromJson('nope'), isNull);
      expect(
        LibraryMetadataState.tryFromJson({
          ...s.toJson(),
          'sequence': kMaxLibraryMetadataSequence + 1,
        }),
        isNull,
      );
      expect(
        LibraryMetadataState.tryFromJson({
          ...s.toJson(),
          'highWaterIssuedAt': '2026-02-30T12:00:00Z',
        }),
        isNull,
      );
    });
  });
}

Uint8List _bytesOrEmpty(String name) {
  final f = File('$_dir/$name');
  return f.existsSync() ? f.readAsBytesSync() : Uint8List(0);
}
