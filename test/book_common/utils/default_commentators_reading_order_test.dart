import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_default_commentators.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show clearCommentatorOrderCache;
import 'package:path/path.dart' as path;

import '../../helpers/seforim_fixture_db.dart';
import '../../test_helpers/memory_cache_provider.dart';

/// שנות הפטירה כפי שהן במאגר הביוגרפיות (ראב"ד 1198, מגיד משנה 1370,
/// כסף משנה 1575...). ברטנורא ותוספות אינם ממופים לשנה אחת.
class _Years extends BookChronologyRepository {
  _Years(this.years);
  final Map<int, int> years;

  @override
  Future<void> warmUpDeathYearsById() async {}

  @override
  int? cachedDeathYearById(int bookId) => years[bookId];
}

const _rambam = 'משנה תורה, הלכות איסורי ביאה';
const _kesef = 'כסף משנה על משנה תורה, הלכות איסורי ביאה';
const _magid = 'מגיד משנה על משנה תורה, הלכות איסורי ביאה';
const _raavad = 'השגות הראב"ד על משנה תורה, הלכות איסורי ביאה';
const _mishna = 'משנה ברכות';
const _bartenura = 'ברטנורא על משנה ברכות';
const _tyt = 'תוספות יום טוב על משנה ברכות';
const _yachin = 'יכין ברכות';
const _bavli = 'בבא בתרא';
const _rashiBb = 'רש"י על בבא בתרא';
const _tosafotBb = 'תוספות על בבא בתרא';
const _rashbamBb = 'רשב"ם על בבא בתרא';
const _ramban = 'רמב"ן על בראשית';
const _onkelos = 'תרגום אונקלוס על בראשית';

const _years = {
  _raavad: 1198,
  _magid: 1370,
  _kesef: 1575,
  _tyt: 1654,
  _yachin: 1860,
  _rashiBb: 1105,
  _rashbamBb: 1160,
  SeforimFixtureIds.rashiTitle: 1105,
  _ramban: 1270,
};

/// ספר, מפרשי ברירת המחדל שלו לפי position ודור כל מפרש — כמו ב-seforim.db.
const _books = <String, List<(String, String)>>{
  _rambam: [(_kesef, 'אחרונים'), (_magid, 'ראשונים'), (_raavad, 'ראשונים')],
  _mishna: [(_bartenura, 'אחרונים'), (_tyt, 'אחרונים'), (_yachin, 'אחרונים')],
  _bavli: [
    (_rashiBb, 'ראשונים'),
    (_tosafotBb, 'ראשונים'),
    (_rashbamBb, 'ראשונים'),
  ],
};

Map<String, int> _addBooks(String dbPath) {
  final ids = {SeforimFixtureIds.rashiTitle: SeforimFixtureIds.rashiId};
  final db = sqlite3.sqlite3.open(dbPath);
  try {
    db.execute("INSERT INTO generation VALUES (2, 'אחרונים')");
    var id = 100;
    int addBook(String title, {bool base = false}) {
      db.execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, '
        'totalLines, isBaseBook) VALUES (?, ?, 1, ?, ?, 1, ?)',
        [++id, SeforimFixtureIds.torahCategoryId, title, id, base ? 1 : 0],
      );
      return ids[title] = id;
    }

    for (final MapEntry(key: title, value: defaults) in _books.entries) {
      final bookId = addBook(title, base: true);
      for (final (position, (commentator, era)) in defaults.indexed) {
        final commentatorId = addBook(commentator);
        db.execute('INSERT INTO book_generation VALUES (?, ?)', [
          commentatorId,
          era == 'ראשונים' ? 1 : 2,
        ]);
        db.execute('INSERT INTO default_commentator VALUES (?, ?, ?)', [
          bookId,
          commentatorId,
          position,
        ]);
      }
    }
    // בראשית: רש"י (position 1 ב-fixture), רמב"ן אחריו, ותרגום.
    final ramban = addBook(_ramban);
    db.execute('INSERT INTO book_generation VALUES (?, 1)', [ramban]);
    db.execute('INSERT INTO default_commentator VALUES (?, ?, 2)', [
      SeforimFixtureIds.bereshitId,
      ramban,
    ]);
    final onkelos = addBook(_onkelos);
    db.execute('INSERT INTO book_generation VALUES (?, 2)', [onkelos]);
    db.execute('INSERT INTO default_targum VALUES (?, ?, 0)', [
      SeforimFixtureIds.bereshitId,
      onkelos,
    ]);
    return ids;
  } finally {
    db.dispose();
  }
}

TextBook _book(String title) =>
    TextBook(title: title, categoryId: SeforimFixtureIds.torahCategoryId);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late Map<String, int> ids;
  late _Years chronology;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria-7781-');
    final fixture = SeforimFixtureDb.create(
      tempDir,
      SeforimFixtureVariant.full,
    );
    ids = _addBooks(fixture);
    chronology = _Years({
      for (final MapEntry(key: title, value: year) in _years.entries)
        ids[title]!: year,
    });
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data_root'));
    await UserBooksDatabaseHolder.instance.close();
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      fixture,
    );
    clearCommentatorOrderCache();
    await SqliteDataProvider.instance.initialize();
  });

  tearDown(() async {
    clearCommentatorOrderCache();
    await SqliteDataProvider.instance.dispose();
    DbReadWorker.disposeForTesting();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ב-Windows שחרור ה-handle אינו מיידי.
    }
  });

  Future<List<String>> base(String title) =>
      DefaultCommentators.getBaseCommentators(
        _book(title),
        chronologyRepository: chronology,
      );

  test('משנה תורה: מפרשי ברירת המחדל לפי סדר הדורות (issue #7781)', () async {
    expect(await base(_rambam), [_raavad, _magid, _kesef]);

    final selection = await DefaultCommentators.getInitialSelection(
      _book(_rambam),
      availableCommentators: const [_kesef, _magid, _raavad],
      baseCommentators: await base(_rambam),
    );
    expect(selection, [_raavad, _magid, _kesef]);
  });

  test(
    'משנה תורה: עמודות צורת הדף נשארות לפי position (issue #7781)',
    () async {
      final data = await DefaultCommentators.fetchDefaults(_book(_rambam));
      expect(
        PageShapeDefaultCommentators.mapToPageShape(
          data.commentators,
          data.targums,
        ),
        {
          'left': _kesef,
          'right': _magid,
          'bottom': _raavad,
          'bottomRight': null,
        },
      );
    },
  );

  test('ספרים שסדרם כבר כרונולוגי אינם משתנים (issue #7781)', () async {
    // ברטנורא בלי שנה ממופה נשאר ראשון; תוספות בלי שנה נשאר במקומו.
    expect(await base(_mishna), [_bartenura, _tyt, _yachin]);
    expect(await base(_bavli), [_rashiBb, _tosafotBb, _rashbamBb]);
    // התרגום נשאר אחרי המפרשים, כמו קודם.
    expect(await base(SeforimFixtureIds.bereshitTitle), [
      SeforimFixtureIds.rashiTitle,
      _ramban,
      _onkelos,
    ]);
  });

  test('מפרשים בלי שנה שומרים על מקומם גם כשבעלי שנה מתחלפים', () async {
    chronology.years[ids[_rashiBb]!] = 1160;
    chronology.years[ids[_rashbamBb]!] = 1105;
    expect(await base(_bavli), [_rashbamBb, _tosafotBb, _rashiBb]);

    chronology.years[ids[_rashiBb]!] = 1105;
    expect(await base(_bavli), [_rashiBb, _tosafotBb, _rashbamBb]);
  });
}
