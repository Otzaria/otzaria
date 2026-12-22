import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_search/seforim_search.dart' show indexFormat;

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('foreign_index'));
  tearDown(() => root.deleteSync(recursive: true));

  void file(String name, [String text = '']) => File(p.join(root.path, name))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
  List<String> names() =>
      root.listSync().map((e) => p.basename(e.path)).toList()..sort();
  const seg = '0123456789abcdef0123456789abcdef';

  test('original Otzaria index at the root is removed, ours kept', () async {
    file('meta.json', '{}');
    file('.managed.json', '[]');
    file('.tantivy-meta.lock');
    file('$seg.idx');
    file('$seg.42.del');
    file('.otzaria_prebuilt_index');
    file(
      'otzaria_index_meta.json',
      jsonEncode({'format': 'otzaria-search-index', 'schema_version': '10'}),
    );
    file('library/meta.json');
    file('user/meta.json');
    await SeforimBackend.removeForeignIndex(root.path);
    expect(names(), ['library', 'user']);
  });

  test('old index beside our root meta is still removed', () async {
    file('meta.json', '{}');
    file('.managed.json', '[]');
    file('$seg.store');
    file('otzaria_index_meta.json', jsonEncode({'format': indexFormat}));
    file('library/meta.json');
    await SeforimBackend.removeForeignIndex(root.path);
    expect(names(), ['library']);
  });

  test('a custom folder with other files keeps them', () async {
    file('meta.json', '{}');
    file('.managed.json', '[]');
    file('notes.txt');
    file('photos/a.jpg');
    await SeforimBackend.removeForeignIndex(root.path);
    expect(names(), ['notes.txt', 'photos']);
  });

  test('a lone meta.json is not an index and stays', () async {
    file('meta.json', '{}');
    file('other.idx');
    await SeforimBackend.removeForeignIndex(root.path);
    expect(names(), ['meta.json', 'other.idx']);
  });

  test('our own release index is left alone', () async {
    file('otzaria_index_meta.json', jsonEncode({'format': indexFormat}));
    file('.otzaria_prebuilt_index');
    file('library/meta.json');
    await SeforimBackend.removeForeignIndex(root.path);
    expect(names(), [
      '.otzaria_prebuilt_index',
      'library',
      'otzaria_index_meta.json',
    ]);
  });

  group('legacy index migration', () {
    late String indexRoot;
    setUp(() {
      indexRoot = p.join(root.path, 'index');
      Directory(indexRoot).createSync();
    });
    void legacy(String name) => File(p.join(root.path, name, 'meta.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('old');

    test('moves a legacy index into an empty spot', () async {
      legacy('seforim_index');
      legacy('seforim_user_index');
      await SeforimBackend.migrateLegacyIndexesIn(indexRoot);
      expect(Directory(p.join(root.path, 'seforim_index')).existsSync(), false);
      expect(
        File(p.join(indexRoot, 'library', 'meta.json')).readAsStringSync(),
        'old',
      );
      expect(File(p.join(indexRoot, 'user', 'meta.json')).existsSync(), true);
    });

    test('removes a leftover legacy index when the new one exists', () async {
      legacy('seforim_index');
      File(p.join(indexRoot, 'library', 'meta.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('new');
      await SeforimBackend.migrateLegacyIndexesIn(indexRoot);
      expect(Directory(p.join(root.path, 'seforim_index')).existsSync(), false);
      expect(
        File(p.join(indexRoot, 'library', 'meta.json')).readAsStringSync(),
        'new',
      );
    });

    test('a legacy user index replaces only an empty new one', () async {
      legacy('seforim_user_index');
      Directory(p.join(indexRoot, 'user')).createSync(recursive: true);
      await SeforimBackend.migrateLegacyIndexesIn(indexRoot);
      expect(File(p.join(indexRoot, 'user', 'meta.json')).existsSync(), true);
    });

    test('a legacy user index is kept beside a non-empty new one', () async {
      legacy('seforim_user_index');
      File(p.join(indexRoot, 'user', 'meta.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('new');
      await SeforimBackend.migrateLegacyIndexesIn(indexRoot);
      expect(
        File(p.join(root.path, 'seforim_user_index', 'meta.json')).existsSync(),
        true,
      );
    });

    test(
      'an index folder named like the legacy one is never deleted',
      () async {
        final custom = p.join(root.path, 'seforim_index');
        File(p.join(custom, 'library', 'meta.json'))
          ..createSync(recursive: true)
          ..writeAsStringSync('active');
        await SeforimBackend.migrateLegacyIndexesIn(custom);
        expect(
          File(p.join(custom, 'library', 'meta.json')).readAsStringSync(),
          'active',
        );
      },
    );
  });
}
