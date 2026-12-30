// issue #6986: הגדרות קטגוריה לפי הנתיב המלא. הגדרה ישנה לפי השם בלבד עוברת
// לנתיב המלא כשהקטלוג נטען, רק כשהשם מזהה בו קטגוריה אחת.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/category_commentators_service.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _halachaAcharonim = 'הלכה, אחרונים';
const _kabbalahAcharonim = 'קבלה, אחרונים';
const _toseftaVilna = 'תוספתא, דפוס וילנא';

Category _category(String title, [List<Category> children = const []]) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: children,
    books: [],
    parent: null,
  );
  for (final child in children) {
    child.parent = category;
  }
  return category;
}

/// קטלוג מוקטן מעץ הקטגוריות האמיתי (seforim.db v41): "אחרונים" חוזר בכמה
/// ענפים, "דפוס וילנא" קיים רק תחת "תוספתא", ו"ספרות עזר" הוא גם שורש.
Library _catalog() => Library(
  categories: [
    _category('הלכה', [_category('אחרונים')]),
    _category('קבלה', [_category('אחרונים')]),
    _category('תוספתא', [_category('דפוס וילנא')]),
    _category('תלמוד בבלי', [
      _category('סדר נשים'),
      _category('ספרות עזר'),
    ]),
    _category('משנה', [_category('סדר נשים')]),
    _category('ספרות עזר'),
  ],
);

Future<void> _loadCatalog([Library? library]) async {
  DataRepository.instance.library = Future.value(library ?? _catalog());
  await DataRepository.instance.library;
  await DataRepository.activeCategorySettingsMigration;
}

/// אחסון בזיכרון שמודיע על כל כתיבה, כמו האחסון של האפליקציה.
class _NotifyingCacheProvider extends MemoryCacheProvider {
  final _changes = StreamController<String>.broadcast(sync: true);

  @override
  Stream<String> get changes => _changes.stream;

  @override
  Future<void> setObject<T>(String key, T? value) {
    final write = super.setObject(key, value);
    _changes.add(key);
    return write;
  }

  @override
  Future<void> remove(String key) {
    final write = super.remove(key);
    _changes.add(key);
    return write;
  }
}

class _MigrationCacheProvider extends MemoryCacheProvider {
  Future<void> Function(String key)? beforeWrite;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await beforeWrite?.call(key);
    await super.setObject(key, value);
  }
}

String _keyOf(String heCategories) => parseBookCategories(heCategories).last;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: _NotifyingCacheProvider());
  });

  tearDown(() => DataRepository.instance.invalidateLibraryCache());

  test('המפתח כולל את קטגוריות־האב הכלליות שסוננו מהתצוגה', () {
    expect(_keyOf(_halachaAcharonim), isNot(_keyOf(_kabbalahAcharonim)));
    expect(parseBookCategories('אוצריא, הלכה, משנה תורה, ספר מדע'), [
      'הלכה, משנה תורה',
      'הלכה, משנה תורה, ספר מדע',
    ]);
  });

  group('מפרשים קבועים לקטגוריה', () {
    test(
      'בחירת מפרשים בתחילת טעינת הקטלוג ממתינה רק להגירה הרלוונטית',
      () async {
        await Settings.setValue('commentators_category_דפוס וילנא', 'ר"ש');
        final book = TextBook(
          title: 'תוספתא ברכות',
          heCategories: _toseftaVilna,
        );
        Future<List<String>> select() =>
            DefaultCommentators.getInitialSelection(
              book,
              availableCommentators: ['ר"ש', 'חסדי דוד'],
              baseCommentators: ['חסדי דוד'],
            );

        expect(await select(), ['חסדי דוד']);
        expect(DataRepository.instance.libraryCacheIdentity, isNull);

        final catalog = Completer<Library>();
        DataRepository.instance.library = catalog.future;
        final selection = select();
        final unrelated = await DefaultCommentators.getInitialSelection(
          TextBook(title: 'משנה נזיר', heCategories: 'משנה, סדר נשים'),
          availableCommentators: ['ברטנורא'],
          baseCommentators: ['ברטנורא'],
        );
        expect(unrelated, ['ברטנורא']);
        catalog.complete(_catalog());

        expect(await selection, ['ר"ש']);
      },
    );

    test('"כל המפרשים" ב"הלכה, אחרונים" לא חל על "קבלה, אחרונים"', () async {
      await _loadCatalog();
      await CategoryCommentatorsService.saveAll(_keyOf(_halachaAcharonim));

      expect(CategoryCommentatorsService.loadsAll(_halachaAcharonim), isTrue);
      expect(CategoryCommentatorsService.loadsAll(_kabbalahAcharonim), isFalse);
    });

    test('הגדרה ישנה לפי שם ייחודי עוברת לנתיב המלא כשהקטלוג נטען', () async {
      await Settings.setValue<String>(
        'commentators_category_דפוס וילנא',
        'ר"ש',
      );
      expect(CategoryCommentatorsService.loadBaseNames(_toseftaVilna), isNull);

      await _loadCatalog();

      expect(CategoryCommentatorsService.loadBaseNames(_toseftaVilna), ['ר"ש']);
      expect(
        CategoryCommentatorsService.getActiveCategory(_toseftaVilna),
        _keyOf(_toseftaVilna),
      );
      expect(
        Settings.getValue<String>('commentators_category_דפוס וילנא'),
        isNull,
      );
    });

    test('הגדרה ישנה לפי שם שחוזר בקטלוג אינה עוברת לאף ענף', () async {
      await Settings.setValue<String>('commentators_category_אחרונים', 'ש"ך');

      await _loadCatalog();

      expect(
        CategoryCommentatorsService.loadBaseNames(_halachaAcharonim),
        isNull,
      );
      expect(
        CategoryCommentatorsService.loadBaseNames(_kabbalahAcharonim),
        isNull,
      );
    });

    test('שם של קטגוריית שורש שחוזר גם בפנים נשאר הגדרת השורש', () async {
      await Settings.setValue<String>('commentators_category_ספרות עזר', 'א');

      await _loadCatalog();

      expect(CategoryCommentatorsService.loadBaseNames('ספרות עזר'), ['א']);
      expect(
        CategoryCommentatorsService.loadBaseNames('תלמוד בבלי, ספרות עזר'),
        isNull,
      );
    });

    test('שמירה לפני טעינת הקטלוג גוברת על ההגדרה הישנה', () async {
      await Settings.setValue<String>(
        'commentators_category_דפוס וילנא',
        'ר"ש',
      );
      await CategoryCommentatorsService.save(
        _keyOf(_toseftaVilna),
        ['חסדי דוד'],
        bookTitle: 'תוספתא ברכות',
      );

      await _loadCatalog();

      expect(CategoryCommentatorsService.loadBaseNames(_toseftaVilna), [
        'חסדי דוד',
      ]);
      expect(
        Settings.getValue<String>('commentators_category_דפוס וילנא'),
        isNull,
      );
    });

    test('איפוס לפני תחילת טעינת הקטלוג אינו מחזיר את הקביעה הישנה', () async {
      await Settings.setValue<String>(
        'commentators_category_דפוס וילנא',
        'ר"ש',
      );
      await CategoryCommentatorsService.save(
        _keyOf(_toseftaVilna),
        ['חסדי דוד'],
        bookTitle: 'תוספתא ברכות',
      );

      await CategoryCommentatorsService.reset(_keyOf(_toseftaVilna));
      expect(CategoryCommentatorsService.loadBaseNames(_toseftaVilna), isNull);
      await _loadCatalog();

      expect(CategoryCommentatorsService.loadBaseNames(_toseftaVilna), isNull);
      expect(
        Settings.getValue<String>('commentators_category_דפוס וילנא'),
        isNull,
      );
    });

    test('איפוס ממתין כשכבר התחילה כתיבת ההגדרה הישנה', () async {
      final cache = _MigrationCacheProvider();
      await Settings.init(cacheProvider: cache);
      await Settings.setValue('commentators_category_דפוס וילנא', 'ר"ש');
      final writing = Completer<void>();
      final releaseWrite = Completer<void>();
      cache.beforeWrite = (key) async {
        if (key != 'commentators_category_$_toseftaVilna') return;
        writing.complete();
        await releaseWrite.future;
      };
      final loaded = _loadCatalog();
      await writing.future;
      final reset = CategoryCommentatorsService.reset(_keyOf(_toseftaVilna));
      releaseWrite.complete();
      await loaded;
      await reset;

      expect(CategoryCommentatorsService.loadBaseNames(_toseftaVilna), isNull);
      expect(Settings.getValue('commentators_category_דפוס וילנא'), isNull);
    });

    test('העברה מכירה במפתח ישן מקטגוריה עם פסיק בכותרת', () async {
      const path = 'הלכה, שולחן ערוך, מפרשים, נתיבות המשפט, ביאורים';
      await Settings.setValue('commentators_category_ביאורים', 'ר"ש');
      await _loadCatalog(
        Library(
          categories: [
            _category('הלכה', [
              _category('שולחן ערוך', [
                _category('מפרשים', [_category('נתיבות המשפט, ביאורים')]),
              ]),
            ]),
          ],
        ),
      );

      expect(CategoryCommentatorsService.loadBaseNames(path), ['ר"ש']);
      expect(Settings.getValue('commentators_category_ביאורים'), isNull);
    });

    test(
      'מפרש ששמו בגרשיים בספר אחד מסומן כשבספר אחר הוא במירכאות (#7962)',
      () async {
        await _loadCatalog(
          Library(
            categories: [
              _category('תלמוד בבלי', [_category('סדר נזיקין')]),
            ],
          ),
        );
        const nezikin = 'תלמוד בבלי, סדר נזיקין';
        await CategoryCommentatorsService.save(
          _keyOf(nezikin),
          const [
            'רש"י על בבא מציעא',
            'תוספות על בבא מציעא',
            'רשב״א על בבא מציעא',
            'שיטה מקובצת על בבא מציעא',
          ],
          bookTitle: 'בבא מציעא',
        );

        expect(
          await DefaultCommentators.getInitialSelection(
            TextBook(title: 'בבא קמא', heCategories: nezikin),
            availableCommentators: const [
              'רש"י על בבא קמא',
              'תוספות על בבא קמא',
              'רשב"א על בבא קמא',
              'שיטה מקובצת על בבא קמא',
              'פני יהושע על בבא קמא',
            ],
          ),
          [
            'רש"י על בבא קמא',
            'תוספות על בבא קמא',
            'רשב"א על בבא קמא',
            'שיטה מקובצת על בבא קמא',
          ],
        );
      },
    );
  });

  group('צורת הדף', () {
    const config = {
      'left': 'ברטנורא על משנה נזיר',
      'right': null,
      'bottom': null,
      'bottomRight': null,
    };

    test(
      'כשל בכתיבת היעד שומר את ההגדרה הישנה ואת הטורים לניסיון הבא',
      () async {
        final cache = _MigrationCacheProvider();
        await Settings.init(cacheProvider: cache);
        const oldKey = 'page_shape_category_דפוס וילנא';
        const oldHiddenKey = '${oldKey}_hidden_columns';
        const savedConfig =
            'left|ר"ש||right|null||bottom|null||bottomRight|null';
        await Settings.setValue(oldKey, savedConfig);
        await Settings.setValue(oldHiddenKey, 'bottom');
        cache.beforeWrite = (key) async {
          if (key == 'page_shape_category_$_toseftaVilna') {
            throw StateError('כתיבת היעד נכשלה');
          }
        };

        await _loadCatalog();

        expect(Settings.getValue<String>(oldKey), savedConfig);
        expect(Settings.getValue<String>(oldHiddenKey), 'bottom');
        expect(
          PageShapeSettingsManager.hasCategorySettings(_toseftaVilna),
          isFalse,
        );

        cache.beforeWrite = null;
        await _loadCatalog();

        final loaded = PageShapeSettingsManager.loadReaderConfiguration(
          'תוספתא ברכות',
          heCategories: _toseftaVilna,
        );
        expect(loaded.commentators?['left'], 'ר"ש');
        expect(loaded.visibility['bottom'], isFalse);
        expect(Settings.getValue<String>(oldKey), isNull);
        expect(Settings.getValue<String>(oldHiddenKey), isNull);
      },
    );

    test('נתיבים ארוכים נשמרים במפתחות נפרדים שאפשר לטעון מחדש', () async {
      final cache = MemoryCacheProvider();
      await Settings.init(cacheProvider: cache);
      final parent = List.filled(130, 'א').join();
      final path = '$parent, דפוס וילנא';
      final siblingPath = '$parent, מהדורה אחרת';

      await CategoryCommentatorsService.saveAll(_keyOf(path));
      await PageShapeSettingsManager.saveConfiguration(
        'משנה נזיר',
        config,
        saveToCategory: _keyOf(path),
        columnVisibility: const {'bottom': false},
      );

      final loaded = PageShapeSettingsManager.loadReaderConfiguration(
        'משנה נזיר',
        heCategories: path,
      );
      expect(loaded.commentators?['left'], 'ברטנורא');
      expect(loaded.visibility['bottom'], isFalse);
      expect(CategoryCommentatorsService.loadsAll(path), isTrue);
      expect(CategoryCommentatorsService.loadsAll(siblingPath), isFalse);
      expect(
        PageShapeSettingsManager.hasCategorySettings(siblingPath),
        isFalse,
      );
      expect(cache.getKeys(), isNotEmpty);
      expect(
        cache.getKeys().cast<String>().every(
          (key) => utf8.encode(key).length <= 255,
        ),
        isTrue,
      );
    });

    test('"סדר נשים" של הבבלי לא חל על משנה נזיר (#6986)', () async {
      await PageShapeSettingsManager.saveConfiguration(
        'כתובות',
        const {
          'left': 'רש"י על כתובות',
          'right': 'תוספות על כתובות',
          'bottom': null,
          'bottomRight': null,
        },
        saveToCategory: _keyOf('תלמוד בבלי, סדר נשים'),
      );

      expect(
        PageShapeSettingsManager.loadConfiguration(
          'משנה נזיר',
          heCategories: 'משנה, סדר נשים',
        ),
        isNull,
      );
    });

    test('בחירה ב"הלכה, אחרונים" לא חלה על "קבלה, אחרונים"', () async {
      await PageShapeSettingsManager.saveConfiguration(
        'משנה נזיר',
        config,
        saveToCategory: _keyOf(_halachaAcharonim),
      );

      expect(
        PageShapeSettingsManager.loadConfiguration(
          'ספר',
          heCategories: _kabbalahAcharonim,
        ),
        isNull,
      );
      expect(
        PageShapeSettingsManager.getActiveCategory(_halachaAcharonim),
        _keyOf(_halachaAcharonim),
      );
    });

    test(
      'קטלוג שעוד לא נטען: הגדרה ישנה מוחלת כשהוא נטען, עם הטורים המוסתרים',
      () async {
        await Settings.setValue<String>(
          'page_shape_category_דפוס וילנא',
          'left|ר"ש||right|null||bottom|null||bottomRight|null',
        );
        await Settings.setValue<String>(
          'page_shape_category_דפוס וילנא_hidden_columns',
          'bottom',
        );
        expect(
          PageShapeSettingsManager.loadReaderConfiguration(
            'תוספתא ברכות',
            heCategories: _toseftaVilna,
          ).commentators,
          isNull,
        );
        final changes = <String>[];
        final subscription = PageShapeSettingsManager.configurationChanges
            .listen(changes.add);
        addTearDown(subscription.cancel);

        await _loadCatalog();

        // צורת הדף טוענת מחדש את התצורה כשמגיעה התראה על המפתח החדש.
        expect(changes, contains('page_shape_category_$_toseftaVilna'));
        final loaded = PageShapeSettingsManager.loadReaderConfiguration(
          'תוספתא ברכות',
          heCategories: _toseftaVilna,
        );
        expect(loaded.commentators?['left'], 'ר"ש');
        expect(loaded.visibility['bottom'], isFalse);
        expect(
          Settings.getValue<String>(
            'page_shape_category_דפוס וילנא_hidden_columns',
          ),
          isNull,
        );
      },
    );

    test('שמירה לפני טעינת הקטלוג: הישן נמחק עם הטורים שלו', () async {
      await Settings.setValue<String>(
        'page_shape_category_דפוס וילנא',
        'left|ר"ש||right|null||bottom|null||bottomRight|null',
      );
      await Settings.setValue<String>(
        'page_shape_category_דפוס וילנא_hidden_columns',
        'bottom',
      );
      await PageShapeSettingsManager.saveConfiguration(
        'תוספתא ברכות',
        config,
        saveToCategory: _keyOf(_toseftaVilna),
        columnVisibility: const {'left': true, 'right': false},
      );

      await _loadCatalog();

      final loaded = PageShapeSettingsManager.loadReaderConfiguration(
        'תוספתא ברכות',
        heCategories: _toseftaVilna,
      );
      expect(loaded.commentators?['left'], 'ברטנורא');
      expect(loaded.visibility['right'], isFalse);
      expect(loaded.visibility['bottom'], isTrue);
      expect(
        Settings.getValue<String>('page_shape_category_דפוס וילנא'),
        isNull,
      );
      expect(
        Settings.getValue<String>(
          'page_shape_category_דפוס וילנא_hidden_columns',
        ),
        isNull,
      );
    });

    test('הגדרה ישנה לפי שם שחוזר בקטלוג אינה נטענת', () async {
      await Settings.setValue<String>(
        'page_shape_category_אחרונים',
        'left|ש"ך||right|null||bottom|null||bottomRight|null',
      );

      await _loadCatalog();

      expect(
        PageShapeSettingsManager.loadConfiguration(
          'ספר',
          heCategories: _halachaAcharonim,
        ),
        isNull,
      );
    });
  });
}
