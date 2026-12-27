// Run: flutter test integration_test/search_engine_test.dart -d <device>
// (Android: --flavor direct). OTZARIA_TEST_ZSTD_DICT compresses the lines.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/migration/database/line_content_encoder.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../test/support/small_seforim_library.dart';

const _dictionary = String.fromEnvironment('OTZARIA_TEST_ZSTD_DICT');

const _lines = [
  'בְּרֵאשִׁית בָּרָא אֱלֹהִים אֵת הַשָּׁמַיִם',
  'והארץ היתה תהו ובהו וחשך',
  'על פני תהום ורוח אלהים',
  'הולכות הליכות עולם',
];

/// Compresses every line of [db], with the dictionary the library ships.
void _compress(Database db) {
  final dictionary = base64Decode(_dictionary);
  final encoder = LineContentEncoder(dictionary);
  try {
    db
      ..execute(
        'CREATE TABLE zstd_dict (id INTEGER PRIMARY KEY, dict BLOB NOT NULL)',
      )
      ..execute('INSERT INTO zstd_dict VALUES (1, ?)', [dictionary]);
    for (final row in db.select('SELECT id, content FROM line')) {
      final text = row['content'] as String;
      // null: too short to gain, kept as text like in the library
      db.execute('UPDATE line SET content = ? WHERE id = ?', [
        encoder.encode(text) ?? text,
        row['id'],
      ]);
    }
  } finally {
    encoder.dispose();
  }
}

Future<void> _writeDictionary() async {
  final path = await AppPaths.getMagicDictionaryPath();
  await Directory(p.dirname(path)).create(recursive: true);
  final db = sqlite3.open(path);
  try {
    db.execute('''
      CREATE TABLE base (id INTEGER PRIMARY KEY AUTOINCREMENT, value TEXT NOT NULL UNIQUE);
      CREATE TABLE surface (id INTEGER PRIMARY KEY AUTOINCREMENT, value TEXT NOT NULL UNIQUE, base_id INTEGER NOT NULL REFERENCES base(id), notes TEXT);
      CREATE TABLE variant (id INTEGER PRIMARY KEY AUTOINCREMENT, value TEXT NOT NULL UNIQUE);
      CREATE TABLE surface_variant (surface_id INTEGER NOT NULL REFERENCES surface(id), variant_id INTEGER NOT NULL REFERENCES variant(id), PRIMARY KEY (surface_id, variant_id));
      INSERT INTO base (id, value) VALUES (1, 'הלכ');
      INSERT INTO surface (id, value, base_id) VALUES (1, 'הלכתי', 1), (2, 'הולכות', 1);
    ''');
  } finally {
    db.close();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late SmallSeforimLibrary library;

  Future<List<SearchResult>> search(
    String query, {
    SearchMode mode = SearchMode.exact,
  }) async =>
      (await (await SeforimBackend.instance.operations()).searchAndCountExact(
        SearchEngineRequest(
          query: query,
          facets: const ['/'],
          limit: 100,
          order: ResultsOrder.catalogue,
          searchMode: mode,
          distance: mode == SearchMode.fuzzy ? 2 : 0,
        ),
      )).results;

  Future<List<int>> found(
    String query, {
    SearchMode mode = SearchMode.exact,
  }) async => [
    for (final result in await search(query, mode: mode))
      result.segment.toInt(),
  ];

  setUpAll(() async {
    library = await SmallSeforimLibrary.create(books: 0);
    library.edit((db) {
      SmallSeforimLibrary.writeBook(db, 1, _lines);
      if (_dictionary.isNotEmpty) _compress(db);
    });
    await library.loadLibrary();
    await library.buildIndex();
  });
  tearDownAll(() => library.dispose());

  test('finds a vocalized word and marks it in the stored line', () async {
    final results = await search('השמים');
    expect(results.map((r) => r.segment.toInt()), [0]);
    expect(results.single.text, contains('שָּׁמַיִם'));
  });

  test('finds a phrase, and a word that is not there does not match', () async {
    expect(await found('תהו ובהו'), [1]);
    expect(await found('ירושלים'), isEmpty);
  });

  test('reads the morphological dictionary', () async {
    expect(await found('הלך', mode: SearchMode.fuzzy), isNot(contains(3)));
    await SeforimBackend.instance.close();
    await _writeDictionary();
    expect(await found('הלך', mode: SearchMode.fuzzy), contains(3));
  });

  test(
    'an updated library is indexed again, and stays after reopening',
    () async {
      await library.update(
        (db) => SmallSeforimLibrary.writeBook(db, 2, ['ירושלים']),
      );
      await library.buildIndex();
      expect(await found('ירושלים'), [0]);

      await SeforimBackend.instance.close();
      await SqliteDataProvider.instance.dispose();
      await SqliteDataProvider.instance.initialize();
      expect(await found('ירושלים'), [0]);
      expect(await found('תהו ובהו'), [1]);
    },
  );
}
