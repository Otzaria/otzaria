import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/library_metadata.dart';
import 'package:otzaria/update/signature/library_metadata_discovery.dart';

const _app = '0.9.98.3+809';
const _library = 'v42-20261206004418';
String _tag(int sequence) =>
    libraryMetadataIssuanceTag(_app, _library, sequence);
LibraryMetadataHttpResponse _json(
  Object? value, {
  int status = 200,
  Map<String, String> headers = const {},
}) => LibraryMetadataHttpResponse(
  status,
  Uint8List.fromList(utf8.encode(jsonEncode(value))),
  headers: headers,
);
List<Object?> _refs(List<int> sequences) => [
  for (final sequence in sequences) {'ref': 'refs/tags/${_tag(sequence)}'},
];
Map<String, Object?> _release(
  String tag, {
  bool draft = false,
  bool prerelease = false,
}) => {'tag_name': tag, 'draft': draft, 'prerelease': prerelease};

void main() {
  test('scope tags use full UTF-8 digests and a canonical positive sequence', () {
    const expected =
        'meta-ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb-'
        '3e23e8160039594a33894f6564e1b1348bbd7a0088d42c4acb73eeaed59c009d-12';
    expect(libraryMetadataIssuanceTag('a', 'b', 12), expected);
    expect(libraryMetadataSequenceForTag(expected, 'a', 'b'), 12);
    expect(libraryMetadataSequenceForTag(expected, 'b', 'a'), isNull);
    expect(
      libraryMetadataSequenceForTag(
        '${libraryMetadataScopePrefix('a', 'b')}012',
        'a',
        'b',
      ),
      isNull,
    );
    expect(() => libraryMetadataScopeKey('a/b', 'c'), throwsArgumentError);
    expect(() => libraryMetadataIssuanceTag('a', 'b', 0), throwsArgumentError);
  });

  test('discovery sorts numerically and skips only unpublished releases', () async {
    final calls = <Uri>[];
    final result = await resolveLibraryMetadataTag(
      appTag: _app,
      libraryTag: _library,
      request: (url, {required maxBytes}) async {
        calls.add(url);
        if (url.path.contains('/matching-refs/')) {
          return _json(_refs([9, 100, 10, 101, 102, 103]));
        }
        final tag = url.pathSegments.last;
        if (tag == _tag(103)) return _json(_release(tag, prerelease: true));
        if (tag == _tag(102)) return _json(_release(tag, draft: true));
        if (tag == _tag(101)) return _json({}, status: 404);
        return _json(_release(tag));
      },
    );
    expect(result, _tag(100));
    expect(calls.first.host, 'api.github.com');
    expect(
      calls.first.path,
      '/repos/$kLibraryMetadataRepository/git/matching-refs/tags/${libraryMetadataScopePrefix(_app, _library)}',
    );
    expect(calls.skip(1).map((url) => url.pathSegments.last), [
      _tag(103),
      _tag(102),
      _tag(101),
      _tag(100),
    ]);
    expect(calls.any((url) => url.path.contains('/latest')), isFalse);
  });

  test('unknown pagination and a listing at the bound are rejected', () async {
    for (final response in [
      _json(
        _refs([5]),
        headers: {'Link': '<https://api.github.com/next>; rel="next"'},
      ),
      _json(_refs(List.generate(kMaxLibraryMetadataRefs, (i) => i + 1))),
    ]) {
      var calls = 0;
      await expectLater(
        resolveLibraryMetadataTag(
          appTag: _app,
          libraryTag: _library,
          request: (url, {required maxBytes}) async {
            calls++;
            return response;
          },
        ),
        throwsA(isA<LibraryMetadataDiscoveryException>()),
      );
      expect(calls, 1);
    }
  });

  test(
    'malformed references, another scope and duplicate sequences fail closed',
    () async {
      for (final listing in [
        [
          {'ref': 'refs/tags/meta-5'},
        ],
        [
          {'ref': 'refs/tags/${libraryMetadataIssuanceTag(_app, 'other', 5)}'},
        ],
        _refs([5, 5]),
        [
          {'ref': 'refs/tags/${libraryMetadataScopePrefix(_app, _library)}0'},
        ],
        {'unexpected': 'object'},
      ]) {
        await expectLater(
          resolveLibraryMetadataTag(
            appTag: _app,
            libraryTag: _library,
            request: (url, {required maxBytes}) async => _json(listing),
          ),
          throwsA(isA<LibraryMetadataDiscoveryException>()),
        );
      }
    },
  );

  test(
    'incomplete release metadata and HTTP errors never select older releases',
    () async {
      for (final response in [
        _json({'tag_name': _tag(6)}),
        _json(_release(_tag(5))),
        _json({}, status: 403),
      ]) {
        final lookups = <String>[];
        await expectLater(
          resolveLibraryMetadataTag(
            appTag: _app,
            libraryTag: _library,
            request: (url, {required maxBytes}) async {
              if (url.path.contains('/matching-refs/')) {
                return _json(_refs([5, 6]));
              }
              lookups.add(url.pathSegments.last);
              return response;
            },
          ),
          throwsA(isA<LibraryMetadataDiscoveryException>()),
        );
        expect(lookups, [_tag(6)]);
      }
    },
  );

  test(
    'too many unpublished gaps stops discovery without a partial answer',
    () async {
      var lookups = 0;
      await expectLater(
        resolveLibraryMetadataTag(
          appTag: _app,
          libraryTag: _library,
          request: (url, {required maxBytes}) async {
            if (url.path.contains('/matching-refs/')) {
              return _json(
                _refs(
                  List.generate(
                    kMaxLibraryMetadataReleaseLookups + 1,
                    (i) => i + 1,
                  ),
                ),
              );
            }
            lookups++;
            return _json({}, status: 404);
          },
        ),
        throwsA(isA<LibraryMetadataDiscoveryException>()),
      );
      expect(lookups, kMaxLibraryMetadataReleaseLookups);
    },
  );

  test('all files use one fixed tag and download concurrently', () async {
    final downloads = <String, Completer<LibraryMetadataHttpResponse>>{};
    final started = Completer<void>();
    final pending = fetchLibraryMetadataBundle(
      appTag: _app,
      libraryTag: _library,
      request: (url, {required maxBytes}) async {
        if (url.path.contains('/matching-refs/')) return _json(_refs([5]));
        if (url.host == 'api.github.com') return _json(_release(_tag(5)));
        expect(url.pathSegments[4], _tag(5));
        final completer = Completer<LibraryMetadataHttpResponse>();
        downloads[url.pathSegments.last] = completer;
        if (downloads.length == 3) started.complete();
        return completer.future;
      },
    );
    try {
      await started.future.timeout(const Duration(seconds: 2));
      expect(
        downloads.keys,
        unorderedEquals([
          kLibraryMetadataAsset,
          kLibraryMetadataSignatureAsset,
          kLibraryMetadataKeyAsset,
        ]),
      );
    } finally {
      for (final entry in downloads.entries) {
        entry.value.complete(
          LibraryMetadataHttpResponse(
            200,
            Uint8List.fromList(utf8.encode(entry.key)),
          ),
        );
      }
    }
    final bundle = (await pending)!;
    expect(bundle.releaseTag, _tag(5));
    expect(utf8.decode(bundle.document), kLibraryMetadataAsset);
    expect(utf8.decode(bundle.signature), kLibraryMetadataSignatureAsset);
    expect(utf8.decode(bundle.key), kLibraryMetadataKeyAsset);
  });

  test(
    'a broken asset at the highest published issuance never falls back',
    () async {
      final lookups = <String>[];
      await expectLater(
        fetchLibraryMetadataBundle(
          appTag: _app,
          libraryTag: _library,
          request: (url, {required maxBytes}) async {
            if (url.path.contains('/matching-refs/')) {
              return _json(_refs([5, 6]));
            }
            if (url.host == 'api.github.com') {
              lookups.add(url.pathSegments.last);
              return _json(_release(url.pathSegments.last));
            }
            return _json({}, status: 404);
          },
        ),
        throwsA(isA<LibraryMetadataDiscoveryException>()),
      );
      expect(lookups, [_tag(6)]);
    },
  );

  test('response sizes and the overall network deadline are bounded', () async {
    await expectLater(
      resolveLibraryMetadataTag(
        appTag: _app,
        libraryTag: _library,
        request: (url, {required maxBytes}) async =>
            LibraryMetadataHttpResponse(200, Uint8List(maxBytes + 1)),
      ),
      throwsA(isA<LibraryMetadataDiscoveryException>()),
    );
    final response = Completer<LibraryMetadataHttpResponse>();
    await expectLater(
      resolveLibraryMetadataTag(
        appTag: _app,
        libraryTag: _library,
        timeout: const Duration(milliseconds: 20),
        request: (url, {required maxBytes}) => response.future,
      ),
      throwsA(isA<TimeoutException>()),
    );
    response.complete(_json([]));
  });
}
