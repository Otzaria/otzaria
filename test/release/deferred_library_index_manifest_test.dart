import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/release/generate_release_manifest.dart';
import '../../tool/release/refresh_library_index_manifest.dart';

void main() {
  late Directory root;
  late Directory release;
  late Directory index;
  final dbSha = 'a' * 64;
  const dbTag = 'v43-20261212161059';

  setUp(() {
    root = Directory.systemTemp.createTempSync('deferred-index-manifest');
    release = Directory('${root.path}/release')..createSync();
    index = Directory('${root.path}/index')..createSync();
  });

  tearDown(() => root.deleteSync(recursive: true));

  void write(Directory directory, String name, String bytes) =>
      File('${directory.path}/$name').writeAsStringSync(bytes);

  void split(Directory directory, String archive) {
    const bytes = 'small verified archive';
    final hash = sha256.convert(utf8.encode(bytes)).toString();
    write(directory, '$archive.part-000', bytes);
    write(
      directory,
      '$archive.manifest.json',
      jsonEncode({
        'schemaVersion': 1,
        'archive': archive,
        'size': bytes.length,
        'sha256': hash,
        'partSizeLimit': 1992294400,
        'githubAssetLimit': 2147483648,
        'parts': [
          {'name': '$archive.part-000', 'size': bytes.length, 'sha256': hash},
        ],
      }),
    );
  }

  Map<String, Object?> build({
    bool capable = true,
    bool x64 = true,
    bool arm64 = true,
    bool withLibrary = true,
  }) {
    if (x64) write(release, 'otzaria-0.9.99-windows.exe', 'x64-installer');
    if (arm64) {
      write(release, 'otzaria-0.9.99-windows_arm64.exe', 'arm64-installer');
    }
    write(release, 'otzaria-windows.zip', 'portable');
    write(release, 'otzaria-0.9.99-windows-full.exe', 'full');
    write(release, 'otzaria-android.apk', 'android');
    if (withLibrary) split(release, 'otzaria-0.9.99-library.tar.zst');
    final result = buildReleaseManifest(
      releaseTag: '0.9.99+810',
      releaseVersion: '0.9.99',
      directory: release,
      deferredLibraryIndex: capable,
    );
    if (withLibrary) {
      result['libraryReleaseTag'] = dbTag;
      result['libraryDbSha256'] = dbSha;
    }
    return result;
  }

  void stagedIndex({String? tag, String? sha}) {
    split(index, 'otzaria-0.9.99-library-index.tar.zst');
    write(
      index,
      'otzaria-library-index.provenance.json',
      jsonEncode({
        'libraryReleaseTag': tag ?? dbTag,
        'seforimDbZstSha256': sha ?? dbSha,
        'searchEngineVersion': '7.0.1',
      }),
    );
  }

  List<Map<String, Object?>> components(Map<String, Object?> manifest) =>
      (manifest['components'] as List).cast<Map<String, Object?>>();

  test('אפליקציה וספרייה תקינות מתפרסמות בלי אינדקס רשות', () {
    final manifest = build();
    expect(validateReleaseManifest(manifest), isEmpty);
    expect(components(manifest).map((c) => c['id']), contains('library-full'));
    expect(
      components(manifest).map((c) => c['id']),
      isNot(contains('library-index')),
    );
    final capability =
        (manifest['installerCapabilities'] as Map)['deferredLibraryIndex']
            as Map;
    expect(capability['installers'], [
      'otzaria-windows-x64',
      'otzaria-windows-arm64',
    ]);
  });

  test('היכולת מוכרזת רק למתקינים הרגילים שנבנו עם התמיכה', () {
    final manifest = build(arm64: false);
    final capability =
        (manifest['installerCapabilities'] as Map)['deferredLibraryIndex']
            as Map;
    expect(capability['installers'], ['otzaria-windows-x64']);
    expect(jsonEncode(capability), isNot(contains('portable')));
    expect(jsonEncode(capability), isNot(contains('full')));
  });

  test('ללא דגל הבנייה אין הכרזה על תמיכה במתקינים היסטוריים', () {
    expect(build(capable: false).containsKey('installerCapabilities'), isFalse);
  });

  test('אין הכרזת יכולת ללא ספרייה', () {
    expect(
      build(withLibrary: false).containsKey('installerCapabilities'),
      isFalse,
    );
  });

  test('אינדקס מתווסף רק למסד שנארז ושומר את כל המטא־דאטה והרכיבים הישנים', () {
    final original = build();
    original['futureMetadata'] = {'preserved': true};
    final originalBytes = jsonEncode(original);
    stagedIndex();
    final result = appendLibraryIndex(original, index);
    final added = components(result)
        .singleWhere((c) => c['id'] == 'library-index');
    expect(added['required'], isFalse);
    expect(added['dependsOn'], ['library-full']);
    expect(added['installedBy'], [
      'otzaria-windows-x64',
      'otzaria-windows-arm64',
      'otzaria-android',
    ]);
    expect(added['compatibility'], {
      'libraryReleaseTag': dbTag,
      'seforimDbZstSha256': dbSha,
      'searchEngineVersion': '7.0.1',
    });
    final remaining = <String, Object?>{
      ...result,
      'components': components(result)
          .where((c) => c['id'] != 'library-index')
          .toList(),
    };
    expect(remaining, original);
    expect(jsonEncode(original), originalBytes);
    expect(validateReleaseManifest(result), isEmpty);
  });

  test('אינדקס אינו מוצע למתקין שלא מופיע בהצהרת היכולת', () {
    final original = build();
    ((original['installerCapabilities'] as Map)['deferredLibraryIndex']
        as Map)['installers'] = [
      'otzaria-windows-x64',
    ];
    stagedIndex();
    final added = components(appendLibraryIndex(original, index))
        .singleWhere((c) => c['id'] == 'library-index');
    expect(added['installedBy'], ['otzaria-windows-x64', 'otzaria-android']);
  });

  test('תג מסד או hash שונים נדחים לפני הוספת האינדקס', () {
    final original = build();
    stagedIndex(tag: 'v42-20261211161059');
    expect(() => appendLibraryIndex(original, index), throwsFormatException);
    stagedIndex(sha: 'b' * 64);
    expect(() => appendLibraryIndex(original, index), throwsFormatException);
  });

  test('אין הוספה ללא הצהרת יכולת או החלפה של אינדקס קיים', () {
    final original = build(capable: false);
    stagedIndex();
    expect(() => appendLibraryIndex(original, index), throwsFormatException);
    original['installerCapabilities'] = {
      'deferredLibraryIndex': {
        'schemaVersion': 1,
        'installers': ['otzaria-windows-x64'],
      },
    };
    final once = appendLibraryIndex(original, index);
    expect(() => appendLibraryIndex(once, index), throwsFormatException);
  });

  test('הצהרת יכולת עם מזהה חסר או כפול ומסד לא תקין נדחים', () {
    final original = build();
    final capability =
        (original['installerCapabilities'] as Map)['deferredLibraryIndex']
            as Map;
    capability['installers'] = ['otzaria-windows-x64', 'otzaria-windows-x64'];
    expect(validateReleaseManifest(original), isNotEmpty);
    capability['installers'] = ['otzaria-windows-full'];
    expect(validateReleaseManifest(original), isNotEmpty);
    capability['installers'] = ['otzaria-windows-x64'];
    original['libraryDbSha256'] = 'invalid';
    expect(validateReleaseManifest(original), isNotEmpty);
  });
}
