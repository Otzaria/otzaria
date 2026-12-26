import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria_search/otzaria_search.dart' show indexFormat;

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
    expect(names(), ['.otzaria_prebuilt_index', 'library', 'user']);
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

  test(
    'what could not be removed is removed the next time',
    () async {
      file('meta.json', '{}');
      file('.managed.json', '[]');
      file('$seg.idx');
      file('$seg.store');
      final held = p.join(root.path, '$seg.store');
      Process.runSync('chflags', ['uchg', held]);
      addTearDown(() => Process.runSync('chflags', ['nouchg', held]));
      await SeforimBackend.removeForeignIndex(root.path);
      expect(names(), ['.managed.json', '$seg.store', 'meta.json']);

      Process.runSync('chflags', ['nouchg', held]);
      await SeforimBackend.removeForeignIndex(root.path);
      expect(names(), isEmpty);
    },
    skip: Platform.isMacOS ? false : 'chflags holds a file on macOS only',
  );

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
}
