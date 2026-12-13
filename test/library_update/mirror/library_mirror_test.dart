import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:path/path.dart' as p;

final _sha = 'a' * 64;

Map<String, Object?> _index({
  Object? formatVersion = 1,
  Map<String, Object?>? repositories,
  Map<String, Object?>? files,
}) => {
  'formatVersion': formatVersion,
  'repositories':
      repositories ??
      {
        'Otzaria/SeforimLibrary': {'releases': 'api/releases.json'},
      },
  'files':
      files ??
      {
        'https://github.com/Otzaria/SeforimLibrary/releases/download/v1/a.zst':
            {
              'path': 'files/a.zst',
              'size': 5,
            },
      },
};

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('mirror_index'));
  tearDown(() => root.deleteSync(recursive: true));

  void expectInvalid(Object? json) {
    expect(
      () => LibraryMirror.parse(root.path, json),
      throwsA(
        isA<LibraryMirrorException>().having(
          (e) => e.message,
          'message',
          LibraryMessages.mirrorIndexInvalid,
        ),
      ),
    );
  }

  group('parse', () {
    test('אינדקס תקין: מאגרים וקבצים נפתרים מתחת לשורש', () {
      final mirror = LibraryMirror.parse(
        root.path,
        _index(
          repositories: {
            'Otzaria/SeforimLibrary': {
              'releases': 'api/releases.json',
              'latest': 'v9',
            },
          },
          files: {
            'https://example.com/d/a.zst': {
              'path': 'files/sub/a.zst',
              'size': 7,
              'sha256': _sha.toUpperCase(),
            },
          },
        ),
      );

      final repo = mirror.repository('Otzaria', 'SeforimLibrary')!;
      expect(repo.releasesPath, p.join(root.path, 'api', 'releases.json'));
      expect(repo.latestTag, 'v9');
      final file = mirror.file(Uri.parse('https://example.com/d/a.zst'))!;
      expect(file.path, p.join(root.path, 'files', 'sub', 'a.zst'));
      expect(file.size, 7);
      expect(file.sha256, _sha);
      expect(mirror.file(Uri.parse('https://example.com/other')), isNull);
      expect(mirror.repository('Otzaria', 'Missing'), isNull);
    });

    test('גרסת פורמט חדשה מדי: הודעת "לא נתמך"', () {
      expect(
        () => LibraryMirror.parse(root.path, _index(formatVersion: 2)),
        throwsA(
          isA<LibraryMirrorException>().having(
            (e) => e.message,
            'message',
            LibraryMessages.mirrorFormatUnsupported(2),
          ),
        ),
      );
    });

    test('מבנה שאינו מפה, או גרסה שאינה מספר: פגום', () {
      expectInvalid([]);
      expectInvalid(null);
      expectInvalid(_index(formatVersion: '1'));
      expectInvalid({'formatVersion': 1, 'repositories': {}});
    });

    test('שם מאגר שאינו Owner/Repo: פגום', () {
      for (final name in ['NoSlash', 'a/b/c', '/Repo', 'Owner/']) {
        expectInvalid(
          _index(
            repositories: {
              name: {'releases': 'r.json'},
            },
          ),
        );
      }
    });

    test('בריחה מהשורש בנתיב יחסי: נדחית', () {
      for (final path in [
        '../x.json',
        'a/../../x.json',
        '/etc/passwd',
        r'a\b.json',
        'C:/x.json',
        'C:x.json',
        'a//b.json',
        './a.json',
        '',
      ]) {
        expectInvalid(
          _index(
            repositories: {
              'O/R': {'releases': path},
            },
          ),
        );
        expectInvalid(
          _index(
            files: {
              'https://example.com/a': {'path': path, 'size': 1},
            },
          ),
        );
      }
    });

    test('sha256 פגום או גודל שלילי: נדחה', () {
      for (final bad in ['xyz', 'a' * 63, 'g' * 64, 5]) {
        expectInvalid(
          _index(
            files: {
              'https://example.com/a': {'path': 'a', 'size': 1, 'sha256': bad},
            },
          ),
        );
      }
      expectInvalid(
        _index(
          files: {
            'https://example.com/a': {'path': 'a', 'size': -1},
          },
        ),
      );
    });

    test('כתובת קובץ בלי סכמה או מארח: פגום', () {
      expectInvalid(
        _index(
          files: {
            'relative/path': {'path': 'a', 'size': 1},
          },
        ),
      );
    });

    test('שמות מאגרים אינם רגישים לאותיות', () {
      final mirror = LibraryMirror.parse(root.path, _index());
      expect(mirror.repository('otzaria', 'seforimlibrary'), isNotNull);
      expect(mirror.repository('OTZARIA', 'SEFORIMLIBRARY'), isNotNull);
    });
  });

  group('urlKey', () {
    test('מתעלם מ-query ומ-fragment', () {
      expect(
        LibraryMirror.urlKey(Uri.parse('https://x.com/a/b?token=1#frag')),
        LibraryMirror.urlKey(Uri.parse('https://x.com/a/b')),
      );
    });

    test('מנרמל אותיות גדולות במארח ובסכמה, לא בנתיב', () {
      expect(
        LibraryMirror.urlKey(Uri.parse('HTTPS://GitHub.COM/A/b')),
        LibraryMirror.urlKey(Uri.parse('https://github.com/A/b')),
      );
      expect(
        LibraryMirror.urlKey(Uri.parse('https://github.com/A/b')),
        isNot(LibraryMirror.urlKey(Uri.parse('https://github.com/a/b'))),
      );
    });

    test('קידוד אחיד של תווים מיוחדים בנתיב', () {
      expect(
        LibraryMirror.urlKey(Uri.parse('https://x.com/a%20b/c')),
        LibraryMirror.urlKey(Uri.parse('https://x.com/a b/c')),
      );
    });

    test('file() מוצא קובץ גם כשהבקשה כוללת query ומארח באותיות גדולות', () {
      final mirror = LibraryMirror.parse(root.path, _index());
      expect(
        mirror.file(
          Uri.parse(
            'https://GITHUB.com/Otzaria/SeforimLibrary/releases/download/v1/a.zst?x=1',
          ),
        ),
        isNotNull,
      );
    });
  });

  group('open', () {
    test('קורא אינדקס מהדיסק', () async {
      File(
        p.join(root.path, LibraryMirror.indexFileName),
      ).writeAsStringSync(jsonEncode(_index()));
      final mirror = await LibraryMirror.open(root.path);
      expect(mirror.rootPath, p.normalize(p.absolute(root.path)));
      expect(mirror.repository('Otzaria', 'SeforimLibrary'), isNotNull);
    });

    test(
      'אינדקס שמאוחסן דרך קישור אינו קובץ רגיל של המראה',
      () async {
        final index = File(p.join(root.path, 'index.json'));
        index.writeAsStringSync(jsonEncode(_index()));
        Link(p.join(root.path, LibraryMirror.indexFileName))
            .createSync(index.path);

        await expectLater(
          LibraryMirror.open(root.path),
          throwsA(isA<LibraryMirrorException>()),
        );
      },
      skip: Platform.isWindows,
    );

    test('אינדקס חסר: הודעת "לא נמצאו עדכונים" עם הנתיב', () async {
      await expectLater(
        LibraryMirror.open(root.path),
        throwsA(
          isA<LibraryMirrorException>().having(
            (e) => e.message,
            'message',
            LibraryMessages.mirrorIndexMissing(
              p.normalize(p.absolute(root.path)),
            ),
          ),
        ),
      );
    });

    test('JSON לא תקין: אינדקס פגום', () async {
      File(
        p.join(root.path, LibraryMirror.indexFileName),
      ).writeAsStringSync('{not json');
      await expectLater(
        LibraryMirror.open(root.path),
        throwsA(
          isA<LibraryMirrorException>().having(
            (e) => e.message,
            'message',
            LibraryMessages.mirrorIndexInvalid,
          ),
        ),
      );
    });

    test('גרסה חדשה מדי בקובץ: לא נתמך', () async {
      File(
        p.join(root.path, LibraryMirror.indexFileName),
      ).writeAsStringSync(jsonEncode(_index(formatVersion: 7)));
      await expectLater(
        LibraryMirror.open(root.path),
        throwsA(
          isA<LibraryMirrorException>().having(
            (e) => e.message,
            'message',
            LibraryMessages.mirrorFormatUnsupported(7),
          ),
        ),
      );
    });
  });
}
