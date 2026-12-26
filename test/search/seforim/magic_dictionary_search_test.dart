import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

/// החיפוש המקורב מול המילון המורפולוגי (lexical.db): רק המקורב, ורק כשיש
/// מילון, מגיע להטיה שרחוקה ממילת החיפוש יותר ממרחק העריכה.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  late SeforimTestLibrary fixture;

  setUp(() async {
    fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', ['הלכתי', 'מזרח', 'הולכות']),
    ]);
  });

  tearDown(() => fixture.dispose());

  /// lexical.db זעיר בסכמה של המילון האמיתי, עם צורות מקופלות כמו בו.
  Future<void> writeDictionary({
    String inflection = 'הולכות',
    String suffix = '',
  }) async {
    final path = '${await AppPaths.getMagicDictionaryPath()}$suffix';
    await Directory(p.dirname(path)).create(recursive: true);
    final db = sqlite3.open(path);
    db.execute('''
      CREATE TABLE base (id INTEGER PRIMARY KEY AUTOINCREMENT, value TEXT NOT NULL UNIQUE);
      CREATE TABLE surface (id INTEGER PRIMARY KEY AUTOINCREMENT, value TEXT NOT NULL UNIQUE, base_id INTEGER NOT NULL REFERENCES base(id), notes TEXT);
      CREATE TABLE variant (id INTEGER PRIMARY KEY AUTOINCREMENT, value TEXT NOT NULL UNIQUE);
      CREATE TABLE surface_variant (surface_id INTEGER NOT NULL REFERENCES surface(id), variant_id INTEGER NOT NULL REFERENCES variant(id), PRIMARY KEY (surface_id, variant_id));
      INSERT INTO base (id, value) VALUES (1, 'הלכ');
      INSERT INTO surface (id, value, base_id) VALUES (1, 'הלכתי', 1), (2, '$inflection', 1);
    ''');
    db.close();
  }

  Future<List<int>> lines(String query, SearchMode mode) async {
    final results = await fixture.repository.searchTexts(
      SearchEngineRequest(
        query: query,
        facets: const ['/'],
        limit: 10,
        searchMode: mode,
        distance: mode == SearchMode.fuzzy ? 2 : 0,
      ),
    );
    return [for (final result in results) result.segment.toInt()]..sort();
  }

  group('חיפוש מקורב עם מילון מורפולוגי', () {
    test('מקורב מוצא הטיה דרך המילון; מדויק לא דולף', () async {
      expect(await lines('הלך', SearchMode.exact), isEmpty);
      expect(
        await lines('הלך', SearchMode.fuzzy),
        isNot(contains(2)),
        reason: 'בלי מילון ההטיה רחוקה ממרחק העריכה',
      );

      await SeforimBackend.instance.close();
      await writeDictionary();

      expect(await lines('הלך', SearchMode.fuzzy), containsAll([0, 2]));
      expect(await lines('הלך', SearchMode.exact), isEmpty);
    });

    test('מילון שהורד נכנס לשימוש בלי הפעלה מחדש', () async {
      final path = await AppPaths.getMagicDictionaryPath();
      Future<void> install(String inflection) async {
        await writeDictionary(inflection: inflection, suffix: '.new');
        await TantivyDataProvider.forTesting(
          open: false,
        ).replaceMagicDictionaryDetached(() async {
          // ב-Windows קובץ פתוח אינו מוחלף
          expect(SeforimBackend.instance.magicDictionary, isNull);
          await File('$path.new').rename(path);
        });
      }

      await lines('הלך', SearchMode.fuzzy);
      await install('הולכות');
      expect(await lines('הלך', SearchMode.fuzzy), contains(2));
      await install('מזרח');
      expect(await lines('הלך', SearchMode.fuzzy), contains(1));
    });

    test('עותק שהורד וההחלפה שלו נכשלה מותקן בפתיחה הבאה', () async {
      final path = await AppPaths.getMagicDictionaryPath();
      await writeDictionary();
      expect(await lines('הלך', SearchMode.fuzzy), isNot(contains(1)));
      await writeDictionary(inflection: 'מזרח', suffix: '.next');
      await File('$path.next.version').writeAsString('2');

      await SeforimBackend.instance.close();
      expect(await lines('הלך', SearchMode.fuzzy), contains(1));
      expect(File('$path.next').existsSync(), isFalse);
    });

    test('בלי קובץ מילון המקורב עדיין מוצא שיבוש כתיב', () async {
      expect(await lines('הלכתל', SearchMode.fuzzy), contains(0));
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
