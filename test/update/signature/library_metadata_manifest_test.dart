import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

// ignore: avoid_relative_lib_imports
import '../../../lib/update/signature/library_metadata.dart';
import '../../../tool/verify/library_metadata_manifest.dart';

const _app = '1.0.0+5';
const _library = 'v42-20261206004418';

Map<String, Object?> _component(String id, String type, String hash) => {
  'id': id,
  'name': id,
  'description': id,
  'type': type,
  'origin': 'imported',
  'required': false,
  'installOrder': 1,
  'downloadSize': 3,
  'dependsOn': <String>[],
  if (type == 'semantic-model' || type == 'semantic-vectors')
    'compatibility': {'libraryReleaseTag': _library},
  'assets': [
    {
      'kind': 'single',
      'repository': type == 'application'
          ? 'Otzaria/otzaria'
          : 'Otzaria/SeforimLibrary',
      'releaseTag': type == 'application' ? _app : _library,
      'name': '$id.bin',
      'size': 3,
      'sha256': hash,
    },
  ],
};

List<Map<String, Object?>> _pair(
  String profile,
  String platform, {
  bool preferred = true,
  bool profiled = true,
}) {
  final modelId = 'semantic-model-$profile-$platform';
  final vectorsId = 'semantic-vectors-$profile-$platform';
  Map<String, Object?> compatibility() => {
    'libraryReleaseTag': _library,
    'modelFamilyId': 'family-$profile',
    if (profiled) 'modelProfileId': profile,
    if (profiled) 'preferredForInstaller': preferred,
  };
  return [
    {
      ..._component(modelId, 'semantic-model', 'b' * 64),
      'platform': platform,
      'partOf': vectorsId,
      'outputFolder': 'semantic-model',
      'compatibility': compatibility(),
    },
    {
      ..._component(vectorsId, 'semantic-vectors', 'c' * 64),
      'platform': platform,
      'dependsOn': [modelId],
      'outputFolder': 'semantic-vectors',
      'compatibility': compatibility(),
    },
  ];
}

Uint8List _permanent() => Uint8List.fromList(
  utf8.encode(
    jsonEncode({
      'schemaVersion': 1,
      'releaseTag': _app,
      'releaseVersion': '1.0.0',
      'libraryReleaseTag': _library,
      'components': [
        _component('application', 'application', 'a' * 64),
        _component('old-model', 'semantic-model', 'c' * 64),
      ],
    }),
  ),
);

LibraryMetadataVerdict _verdict(
  Uint8List permanent, {
  String library = _library,
  Map<String, Object?>? component,
  List<Map<String, Object?>>? selection,
  bool offline = false,
}) {
  final components =
      selection ??
      [
        component ?? _component('new-model', 'semantic-model', 'b' * 64),
      ];
  final bytes = canonicalJsonBytes({
    'schemaVersion': 1,
    'project': 'Otzaria',
    'repository': 'Otzaria/otzaria',
    'appReleaseTag': _app,
    'appSha256sumsDigest': 'a' * 64,
    'permanentManifestDigest': sha256Hex(permanent),
    'sequence': 5,
    'issuedAt': '2026-12-08T12:00:00Z',
    'notAfter': '2026-12-22T12:00:00Z',
    'contentDigest': libraryContentDigest(library, components),
    'libraryReleaseTag': library,
    'components': components,
  });
  return evaluateLibraryMetadata(
    LibraryMetadataDocument.parse(bytes),
    sha256Hex(bytes),
    null,
    now: DateTime.utc(2026, 12, 8, 12),
    offline: offline,
  );
}

void main() {
  test('only the preferred pair is exposed for each installer platform', () {
    final permanent = _permanent();
    final all = [
      ..._pair('alternate', 'windows', preferred: false),
      ..._pair('recommended', 'windows'),
      ..._pair('alternate', 'linux', preferred: false),
      ..._pair('recommended', 'linux'),
    ];
    final verdict = _verdict(permanent, selection: all);
    final selected = jsonDecode(
      utf8.decode(libraryMetadataManifest(permanent, verdict)),
    ) as Map;
    final components = (selected['components'] as List).cast<Map>();
    expect(components.map((row) => row['id']), [
      'application',
      'semantic-model-recommended-windows',
      'semantic-vectors-recommended-windows',
      'semantic-model-recommended-linux',
      'semantic-vectors-recommended-linux',
    ]);
    for (final platform in ['windows', 'linux']) {
      final rows = components
          .where((row) => row['platform'] == platform)
          .toList();
      expect(rows.map((row) => row['outputFolder']).toSet(), hasLength(2));
      expect(rows.first['partOf'], rows.last['id']);
      expect(rows.last['dependsOn'], [rows.first['id']]);
    }
    expect(verdict.document!.components, hasLength(8));
  });

  test('ambiguous, incomplete and mixed profile selections are rejected', () {
    final permanent = _permanent();
    for (final selection in [
      [..._pair('one', 'windows'), ..._pair('two', 'windows')],
      _pair('one', 'windows', preferred: false),
      [_pair('one', 'windows').first],
      [
        ..._pair('one', 'windows'),
        ..._pair('legacy', 'linux', profiled: false),
      ],
    ]) {
      expect(
        () => libraryMetadataManifest(
          permanent,
          _verdict(permanent, selection: selection),
        ),
        throwsA(isA<LibraryMetadataException>()),
      );
    }
  });

  test(
    'a preferred pair cannot borrow the model or grouping of an alternative',
    () {
      final permanent = _permanent();
      final modelPointsElsewhere = _pair('one', 'windows');
      modelPointsElsewhere.first['partOf'] = 'semantic-vectors-two-windows';
      final vectorsPointElsewhere = _pair('one', 'windows');
      vectorsPointElsewhere.last['dependsOn'] = ['semantic-model-two-windows'];
      for (final selection in [
        [...modelPointsElsewhere, ..._pair('two', 'windows', preferred: false)],
        [
          ...vectorsPointElsewhere,
          ..._pair('two', 'windows', preferred: false),
        ],
      ]) {
        expect(
          () => libraryMetadataManifest(
            permanent,
            _verdict(permanent, selection: selection),
          ),
          throwsA(isA<LibraryMetadataException>()),
        );
      }
      final mixedIdentity = _pair('one', 'windows');
      mixedIdentity.last['compatibility'] = {
        ...(mixedIdentity.last['compatibility'] as Map),
        'modelProfileId': 'other',
      };
      expect(
        () => libraryMetadataManifest(
          permanent,
          _verdict(permanent, selection: mixedIdentity),
        ),
        throwsA(
          isA<LibraryMetadataException>().having(
            (e) => e.detail,
            'detail',
            contains('different profiles'),
          ),
        ),
      );
    },
  );

  test(
    'one legacy pair remains compatible but overlapping legacy models do not',
    () {
      final permanent = _permanent();
      final legacy = _pair('old', 'linux', profiled: false);
      final selected = jsonDecode(
        utf8.decode(
          libraryMetadataManifest(
            permanent,
            _verdict(permanent, selection: legacy),
          ),
        ),
      ) as Map;
      expect(selected['components'], hasLength(3));
      for (final selection in [
        [...legacy, ..._pair('another', 'linux', profiled: false)],
        [...legacy, _component('generic', 'semantic-model', 'd' * 64)],
      ]) {
        expect(
          () => libraryMetadataManifest(
            permanent,
            _verdict(permanent, selection: selection),
          ),
          throwsA(isA<LibraryMetadataException>()),
        );
      }
    },
  );

  test('the signed selection replaces semantic components and preserves the application', () {
    final original = _permanent();
    final before = jsonDecode(utf8.decode(original)) as Map;
    final selected = jsonDecode(
      utf8.decode(libraryMetadataManifest(original, _verdict(original))),
    ) as Map;
    expect(selected['releaseTag'], before['releaseTag']);
    expect(selected['libraryReleaseTag'], before['libraryReleaseTag']);
    final components = selected['components'] as List;
    expect(components, hasLength(2));
    expect(components.first, (before['components'] as List).first);
    expect(components.last['id'], 'new-model');
    expect(components.last['assets'][0]['sha256'], 'b' * 64);
    expect(jsonDecode(utf8.decode(original)), before);
  });

  test(
    'metadata for another packaged library cannot change download selection',
    () {
      final permanent = _permanent();
      expect(
        () => libraryMetadataManifest(
          permanent,
          _verdict(permanent, library: 'v43-20261207000000'),
        ),
        throwsA(isA<LibraryMetadataException>()),
      );
    },
  );

  test('offline authenticity never selects automatic downloads', () {
    final permanent = _permanent();
    expect(
      () => libraryMetadataManifest(
        permanent,
        _verdict(permanent, offline: true),
      ),
      throwsA(isA<LibraryMetadataException>()),
    );
  });

  test(
    'metadata cannot replace an application or collide with its component id',
    () {
      final permanent = _permanent();
      for (final component in [
        _component('application', 'application', 'b' * 64),
        _component('application', 'semantic-model', 'b' * 64),
      ]) {
        expect(
          () => libraryMetadataManifest(
            permanent,
            _verdict(permanent, component: component),
          ),
          throwsA(isA<LibraryMetadataException>()),
        );
      }
    },
  );

  test(
    'selection requires the exact permanent bytes that were authenticated',
    () {
      final permanent = _permanent();
      final changed = Uint8List.fromList([...permanent, 32]);
      expect(
        () => libraryMetadataManifest(changed, _verdict(permanent)),
        throwsA(isA<LibraryMetadataException>()),
      );
    },
  );
}
