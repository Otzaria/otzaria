// issue #7834: בחירת מפרשים בנ"ך חלה גם על חומש (צורת הדף).
// ב-seforim.db (v44) שמות הקטגוריות כתובים בגרשיים עבריים — "תנ״ך" ו"שו״ת"
// (U+05F4) — ורשימת הקטגוריות הכלליות מדי כתובה במירכאות ASCII. בלי השוואה
// מנורמלת "תנ״ך" לא מסונן, והוא נבחר כיעד השמירה לכל ספרי התנ"ך יחד.

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/category_commentators_service.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

import '../../test_helpers/memory_cache_provider.dart';

// השרשראות כפי ש-CategoryDao.getCategoryPath בונה אותן מ-seforim.db v44
// (category.id 1 = "תנ״ך", 1150 = "שו״ת").
const _devarim = 'תנ״ך, תורה';
const _yeshayahu = 'תנ״ך, נביאים';
const _shutAcharonim = 'שו״ת, אחרונים';

const _chumashConfig = 'left|רמב"ן על דברים||right|null||bottom|null';
const _nachConfig = 'left|מצודת דוד על ישעיהו||right|null||bottom|null';

Category _category(
  String title, [
  List<Category> children = const [],
  List<Book> books = const [],
]) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: children,
    books: [...books],
    parent: null,
  );
  for (final child in children) {
    child.parent = category;
  }
  return category;
}

Library _catalog({List<Book> tanachBooks = const []}) => Library(
  categories: [
    _category('תנ״ך', [
      _category('תורה'),
      _category('נביאים'),
      _category('כתובים'),
    ], tanachBooks),
    _category('שו״ת', [_category('ראשונים'), _category('אחרונים')]),
    // ב-v44: שני ספרים ישירות תחת "קבלה" לצד 16 ענפים.
    _category('קבלה', [_category('זוהר')], [TextBook(title: 'ספר יצירה')]),
  ],
);

Future<void> _loadCatalog([Library? library]) async {
  DataRepository.instance.library = Future.value(library ?? _catalog());
  await DataRepository.instance.library;
  await DataRepository.activeCategorySettingsMigration;
}

/// יעד השמירה שהחלונית של צורת הדף מציעה כברירת מחדל (הקטגוריה הראשונה).
String _panelDefaultCategory(String heCategories) =>
    PageShapeSettingsManager.parseCategories(heCategories).first;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(() => DataRepository.instance.invalidateLibraryCache());

  test('"תנ״ך" ו"שו״ת" בגרשיים עבריים מסוננים כקטגוריות כלליות מדי', () {
    expect(parseBookCategories(_devarim), [_devarim]);
    expect(parseBookCategories(_yeshayahu), [_yeshayahu]);
    expect(parseBookCategories(_shutAcharonim), [_shutAcharonim]);
    // הכתיב ב-ASCII ממשיך להיות מסונן כמו קודם.
    expect(parseBookCategories('תנ"ך, תורה'), ['תנ"ך, תורה']);
  });

  test('בחירת מפרשים לקטגוריה בנביאים לא חלה על חומש דברים', () async {
    await PageShapeSettingsManager.saveConfiguration('ישעיהו', {
      'left': 'מצודת דוד על ישעיהו',
      'right': null,
      'bottom': null,
    }, saveToCategory: _panelDefaultCategory(_yeshayahu));

    final devarim = PageShapeSettingsManager.loadReaderConfiguration(
      'דברים',
      heCategories: _devarim,
    );
    expect(devarim.commentators, isNull);
    expect(PageShapeSettingsManager.getActiveCategory(_devarim), isNull);
  });

  test('מפרשים קבועים לנביאים לא חלים על חומש', () async {
    await CategoryCommentatorsService.save(
      parseBookCategories(_yeshayahu).first,
      ['מצודת דוד על ישעיהו'],
      bookTitle: 'ישעיהו',
    );

    expect(CategoryCommentatorsService.loadBaseNames(_yeshayahu), [
      'מצודת דוד',
    ]);
    expect(CategoryCommentatorsService.loadBaseNames(_devarim), isNull);
  });

  test(
    'בחירה ישנה זמינה לכל ענף שמשתמש בה עד שנשמרת בחירה לענף',
    () async {
      await Settings.setValue('page_shape_category_תנ״ך', _nachConfig);
      await Settings.setValue(
        'page_shape_category_תנ״ך_hidden_columns',
        'bottom',
      );
      await Settings.setValue('commentators_category_תנ״ך', 'מצודת דוד');

      for (final heCategories in [_devarim, _yeshayahu, 'תנ״ך, כתובים']) {
        final loaded = PageShapeSettingsManager.loadReaderConfiguration(
          'ספר',
          heCategories: heCategories,
        );
        expect(loaded.commentators?['left'], 'מצודת דוד על ישעיהו');
        expect(loaded.visibility['bottom'], isFalse);
        expect(CategoryCommentatorsService.loadBaseNames(heCategories), [
          'מצודת דוד',
        ]);
      }
      expect(
        Settings.getValue<String>('page_shape_category_תנ״ך'),
        _nachConfig,
      );
      expect(
        Settings.getValue<String>('page_shape_category_תנ״ך_hidden_columns'),
        'bottom',
      );
      expect(
        Settings.getValue<String>('commentators_category_תנ״ך'),
        'מצודת דוד',
      );
      expect(
        Settings.getValue<String>('commentators_category_$_devarim'),
        isNull,
      );
      expect(
        Settings.getValue<String>('page_shape_category_$_devarim'),
        isNull,
      );

      await PageShapeSettingsManager.saveConfiguration('דברים', {
        'left': 'רמב"ן על דברים',
        'right': null,
        'bottom': null,
      }, saveToCategory: PageShapeSettingsManager.getActiveCategory(_devarim));

      expect(
        PageShapeSettingsManager.loadReaderConfiguration(
          'דברים',
          heCategories: _devarim,
        ).commentators?['left'],
        'רמב"ן',
      );
      expect(
        PageShapeSettingsManager.loadReaderConfiguration(
          'ישעיהו',
          heCategories: _yeshayahu,
        ).commentators?['left'],
        'מצודת דוד על ישעיהו',
      );
      expect(
        PageShapeSettingsManager.loadReaderConfiguration(
          'דברים',
          heCategories: _devarim,
        ).visibility['bottom'],
        isFalse,
      );
    },
  );

  test('בחירה לענף קודמת לבחירה ישנה לכל התנ"ך', () async {
    await Settings.setValue('page_shape_category_תנ״ך', _nachConfig);
    await Settings.setValue('page_shape_category_$_devarim', _chumashConfig);

    await _loadCatalog();

    expect(
      Settings.getValue<String>('page_shape_category_$_devarim'),
      _chumashConfig,
    );
    expect(
      PageShapeSettingsManager.loadReaderConfiguration(
        'ישעיהו',
        heCategories: _yeshayahu,
      ).commentators?['left'],
      'מצודת דוד על ישעיהו',
    );
  });

  test(
    'בחירה של ספר שיושב ישירות תחת קטגוריה כללית נשמרת אחרי טעינה',
    () async {
      const config = 'left|פירוש הגר"א||right|null||bottom|null';
      await Settings.setValue('page_shape_category_קבלה', config);
      expect(_panelDefaultCategory('קבלה'), 'קבלה');

      await _loadCatalog();

      expect(Settings.getValue<String>('page_shape_category_קבלה'), config);
      expect(
        Settings.getValue<String>('page_shape_category_קבלה, זוהר'),
        isNull,
      );
    },
  );

  test('ספר אישי ישירות תחת "תנ״ך": הבחירה שלו לא מתפצלת לענפים', () async {
    const config = 'left|פירוש אישי||right|null||bottom|null';
    await Settings.setValue('page_shape_category_תנ״ך', config);

    await _loadCatalog(_catalog(tanachBooks: [TextBook(title: 'ספר אישי')]));

    expect(Settings.getValue<String>('page_shape_category_תנ״ך'), config);
    expect(Settings.getValue<String>('page_shape_category_$_devarim'), isNull);
  });
}
