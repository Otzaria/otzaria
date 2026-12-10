// issue #6986: הגדרות קטגוריה נשמרות לפי הנתיב המלא, כולל קטגוריות־האב
// הכלליות שאינן מוצגות, כי אותו שם חוזר בענפים שונים. הגדרה ישנה שנשמרה
// לפי השם בלבד נטענת רק כשהשם מזהה בקטלוג קטגוריה אחת, והאיפוס מוחק גם אותה.

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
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
/// ענפים, ו"דפוס וילנא" קיים רק תחת "תוספתא".
Future<void> _loadCatalog() async {
  final library = Library(
    categories: [
      _category('הלכה', [_category('אחרונים')]),
      _category('קבלה', [_category('אחרונים')]),
      _category('תוספתא', [_category('דפוס וילנא')]),
      _category('תלמוד בבלי', [_category('סדר נשים')]),
      _category('משנה', [_category('סדר נשים')]),
    ],
  );
  DataRepository.instance.library = Future.value(library);
  await DataRepository.instance.library;
}

String _keyOf(String heCategories) => parseBookCategories(heCategories).last;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await _loadCatalog();
  });

  tearDown(() => DataRepository.instance.invalidateLibraryCache());

  test('המפתח כולל את קטגוריות־האב הכלליות שסוננו מהתצוגה', () {
    expect(_keyOf(_halachaAcharonim), isNot(_keyOf(_kabbalahAcharonim)));
    expect(parseBookCategories('אוצריא, הלכה, משנה תורה, ספר מדע'), [
      'הלכה, משנה תורה',
      'הלכה, משנה תורה, ספר מדע',
    ]);
    // התצוגה נשארת שם הקטגוריה בלבד.
    expect(categoryDisplayName(_keyOf(_halachaAcharonim)), 'אחרונים');
  });

  group('מפרשים קבועים לקטגוריה', () {
    test('"כל המפרשים" ב"הלכה, אחרונים" לא חל על "קבלה, אחרונים"', () async {
      await CategoryCommentatorsService.saveAll(_keyOf(_halachaAcharonim));

      expect(CategoryCommentatorsService.loadsAll(_halachaAcharonim), isTrue);
      expect(CategoryCommentatorsService.loadsAll(_kabbalahAcharonim), isFalse);
    });

    test('הגדרה ישנה לפי שם ייחודי בקטלוג ממשיכה לחול', () async {
      await Settings.setValue<String>(
        'commentators_category_דפוס וילנא',
        'ר"ש',
      );

      expect(CategoryCommentatorsService.loadBaseNames(_toseftaVilna), ['ר"ש']);
      expect(
        CategoryCommentatorsService.getActiveCategory(_toseftaVilna),
        _keyOf(_toseftaVilna),
      );
    });

    test('הגדרה ישנה לפי שם שחוזר בקטלוג אינה עוברת לאף ענף', () async {
      await Settings.setValue<String>('commentators_category_אחרונים', 'ש"ך');

      expect(
        CategoryCommentatorsService.loadBaseNames(_halachaAcharonim),
        isNull,
      );
      expect(
        CategoryCommentatorsService.loadBaseNames(_kabbalahAcharonim),
        isNull,
      );
    });

    test('שמירה אחרי מעבר נכתבת למפתח החדש וגוברת על הישן', () async {
      await Settings.setValue<String>(
        'commentators_category_דפוס וילנא',
        'ר"ש',
      );

      await CategoryCommentatorsService.save(
        _keyOf(_toseftaVilna),
        ['חסדי דוד'],
        bookTitle: 'תוספתא ברכות',
      );

      expect(
        Settings.getValue<String>('commentators_category_$_toseftaVilna'),
        'חסדי דוד',
      );
      expect(CategoryCommentatorsService.loadBaseNames(_toseftaVilna), [
        'חסדי דוד',
      ]);
    });

    test('איפוס מוחק גם את המפתח הישן, כדי שהקביעה לא תחזור', () async {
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
      expect(
        CategoryCommentatorsService.hasCategorySettings(_keyOf(_toseftaVilna)),
        isFalse,
      );
      expect(
        Settings.getValue<String>('commentators_category_דפוס וילנא'),
        isNull,
      );
    });
  });

  group('צורת הדף', () {
    const config = {
      'left': 'ברטנורא על משנה נזיר',
      'right': null,
      'bottom': null,
      'bottomRight': null,
    };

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

    test('הגדרה ישנה לפי שם ייחודי נטענת עם הטורים המוסתרים שלה', () async {
      await Settings.setValue<String>(
        'page_shape_category_דפוס וילנא',
        'left|ר"ש||right|null||bottom|null||bottomRight|null',
      );
      await Settings.setValue<String>(
        'page_shape_category_דפוס וילנא_hidden_columns',
        'bottom',
      );

      final loaded = PageShapeSettingsManager.loadReaderConfiguration(
        'תוספתא ברכות',
        heCategories: _toseftaVilna,
      );
      expect(loaded.commentators?['left'], 'ר"ש');
      expect(loaded.visibility['bottom'], isFalse);
      expect(
        PageShapeSettingsManager.getActiveCategory(_toseftaVilna),
        _keyOf(_toseftaVilna),
      );
    });

    test('הגדרה ישנה לפי שם שחוזר בקטלוג אינה נטענת', () async {
      await Settings.setValue<String>(
        'page_shape_category_אחרונים',
        'left|ש"ך||right|null||bottom|null||bottomRight|null',
      );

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
