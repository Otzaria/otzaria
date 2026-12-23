import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/settings/services/category_commentators_service.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _root = 'תנ״ך';
const _torah = '$_root, תורה';
const _prophets = '$_root, נביאים';
const _legacyPage = '$pageShapeCategorySettingsPrefix$_root';
const _legacyCommentators = '$commentatorsCategorySettingsPrefix$_root';
const _prophetsCommentators = '$commentatorsCategorySettingsPrefix$_prophets';
const _torahCommentators = '$commentatorsCategorySettingsPrefix$_torah';
const _commentator = 'מפרש שמור';
const _defaultCommentator = 'מפרש ברירת מחדל';
const _configuration = 'left|$_commentator||right|null||bottom|null';

Category _category(
  String title, {
  List<Category> children = const [],
  List<Book> books = const [],
  String? pathSegment,
}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: children,
    books: books,
    parent: null,
    pathSegment: pathSegment,
  );
  for (final child in children) {
    child.parent = category;
  }
  return category;
}

Library _catalog({List<Book> rootBooks = const []}) => Library(
  categories: [
    _category(
      _root,
      children: [_category('תורה'), _category('נביאים')],
      books: rootBooks,
    ),
  ],
);

class _MigrationCache extends MemoryCacheProvider {
  Future<void> Function(String key)? beforeWrite;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    final callback = beforeWrite;
    if (callback != null) await callback(key);
    await super.setObject(key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MigrationCache cache;
  setUp(() async {
    cache = _MigrationCache();
    await Settings.init(cacheProvider: cache);
  });

  tearDown(() => DataRepository.instance.invalidateLibraryCache());

  test('ספר ישיר וספר בענף שומרים את בחירת צורת הדף הקודמת', () async {
    await Settings.setValue(_legacyPage, _configuration);
    await Settings.setValue(
      '$_legacyPage$categoryHiddenColumnsSuffix',
      'bottom',
    );

    await migrateNameOnlyCategorySettings(
      _catalog(rootBooks: [TextBook(title: 'ספר מצורף')]),
    );

    for (final category in [_root, _torah]) {
      final page = PageShapeSettingsManager.loadReaderConfiguration(
        'ספר',
        heCategories: category,
      );
      expect(page.commentators?['left'], _commentator, reason: category);
      expect(page.visibility['bottom'], isFalse, reason: category);
    }
  });

  test('העברה מכסה ענפים של תיקייה מוצהרת ושל שורש רשמי באותו שם', () async {
    await Settings.setValue(_legacyCommentators, _commentator);
    final library = Library(
      categories: [
        _category(_root, children: [_category('תורה')]),
        _category(
          _root,
          pathSegment: Category.attachedRootPathSegment(_root),
          children: [_category('ענף מצורף')],
        ),
      ],
    );

    await migrateNameOnlyCategorySettings(library);

    expect(CategoryCommentatorsService.loadBaseNames(_torah), [_commentator]);
    expect(CategoryCommentatorsService.loadBaseNames('$_root, ענף מצורף'), [
      _commentator,
    ]);
  });

  test('איפוס בענף נשמר אחרי כשל כתיבה בענף אחר וניסיון חוזר', () async {
    await Settings.setValue(_legacyCommentators, _commentator);
    await Settings.setValue(
      'commentators_category_תורה',
      _commentator,
    );
    await Settings.setValue(
      'commentators_category_נביאים',
      _commentator,
    );
    await CategoryCommentatorsService.reset(_torah);
    var failures = 0;
    cache.beforeWrite = (key) async {
      if (key == _prophetsCommentators) {
        failures++;
        throw StateError('כתיבת יעד נכשלה');
      }
    };

    await migrateNameOnlyCategorySettings(_catalog());
    expect(failures, 1);
    expect(CategoryCommentatorsService.loadBaseNames(_torah), isNull);
    expect(Settings.getValue<String>(_legacyCommentators), _commentator);

    cache.beforeWrite = null;
    await migrateNameOnlyCategorySettings(_catalog());

    expect(CategoryCommentatorsService.loadBaseNames(_prophets), [
      _commentator,
    ]);
    expect(CategoryCommentatorsService.loadBaseNames(_torah), isNull);
  });

  test('מפרשים קבועים נטענים לפני הקטלוג ובזמן העברה אחרת', () async {
    await Settings.setValue(_legacyCommentators, _commentator);
    Future<List<String>> select() => DefaultCommentators.getInitialSelection(
      TextBook(title: 'ישעיהו', heCategories: _prophets),
      availableCommentators: [_defaultCommentator, _commentator],
      baseCommentators: [_defaultCommentator],
    );
    expect(await select(), [_commentator]);

    await Settings.setValue(
      'commentators_category_תורה',
      _commentator,
    );
    final entered = Completer<void>();
    final release = Completer<void>();
    cache.beforeWrite = (key) async {
      if (key == _torahCommentators) {
        entered.complete();
        await release.future;
      }
    };
    DataRepository.instance.library = Future.value(_catalog());
    final migration = DataRepository.activeCategorySettingsMigration!;
    await entered.future;

    final selection = select();
    await Future<void>.delayed(Duration.zero);
    release.complete();
    await migration;

    expect(await selection, [_commentator]);
  });

  test('שינוי ואיפוס בקצה ישיר אינם משנים ברירת מחדל לענף חדש', () async {
    const direct = 'ספרים אישיים, מסד, $_root';
    const branch = '$direct, נביאים';
    const genericBranch = '$direct, קבלה';
    const updated = 'מפרש חדש';
    const pageKey = '$pageShapeCategorySettingsPrefix$direct';
    const commentatorsKey = '$commentatorsCategorySettingsPrefix$direct';
    await Settings.setValue(pageKey, _configuration);
    await Settings.setValue('$pageKey$categoryHiddenColumnsSuffix', 'bottom');
    await Settings.setValue(commentatorsKey, _commentator);

    await PageShapeSettingsManager.saveConfiguration('ספר אישי', {
      'left': updated,
    }, saveToCategory: direct);
    await CategoryCommentatorsService.saveAll(direct);

    expect(parseBookCategories(direct).last, direct);
    expect(CategoryCommentatorsService.loadsAll(direct), isTrue);
    expect(CategoryCommentatorsService.loadsAll(branch), isFalse);
    await CategoryCommentatorsService.reset(direct);

    final directPage = PageShapeSettingsManager.loadReaderConfiguration(
      'ספר אישי',
      heCategories: direct,
    );
    expect(directPage.commentators?['left'], updated);
    expect(directPage.visibility['bottom'], isFalse);
    expect(CategoryCommentatorsService.loadBaseNames(direct), isNull);
    for (final category in [branch, genericBranch]) {
      expect(
        PageShapeSettingsManager.loadReaderConfiguration(
          'ספר בענף',
          heCategories: category,
        ).commentators?['left'],
        _commentator,
      );
      expect(CategoryCommentatorsService.loadBaseNames(category), [
        _commentator,
      ]);
    }
    expect(Settings.getValue<String>(pageKey), _configuration);
    expect(Settings.getValue<String>(commentatorsKey), _commentator);
  });

  test('קטלוג חלקי אינו מוחק מפתח ישן שנדרש לשורש שטרם נטען', () async {
    await Settings.setValue(_legacyCommentators, _commentator);
    await migrateNameOnlyCategorySettings(
      Library(
        categories: [
          _category('מסד מצורף', children: [_category(_root)]),
        ],
      ),
    );

    expect(Settings.getValue<String>(_legacyCommentators), _commentator);
    expect(CategoryCommentatorsService.loadBaseNames(_prophets), [
      _commentator,
    ]);
  });

  test('גיבוי משמר בחירה ואיפוס בענף ובקצה ישיר', () async {
    await Settings.setValue(_legacyCommentators, _commentator);
    await CategoryCommentatorsService.saveAll(_root);
    await CategoryCommentatorsService.saveAll(_torah);
    await CategoryCommentatorsService.reset(_prophets);

    final saved = BackupService.backupSettingsFromKeys(
      cache.getKeys().cast<String>().toList(),
    );
    expect(saved.length, 4);
    await Settings.clearCache();
    expect(CategoryCommentatorsService.loadsAll(_root), isFalse);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    for (final entry in saved.entries) {
      await Settings.setValue(entry.key, entry.value);
    }
    await migrateNameOnlyCategorySettings(_catalog());

    expect(CategoryCommentatorsService.loadsAll(_root), isTrue);
    expect(CategoryCommentatorsService.loadsAll(_torah), isTrue);
    expect(CategoryCommentatorsService.loadBaseNames(_prophets), isNull);
    expect(CategoryCommentatorsService.loadBaseNames('$_root, כתובים'), [
      _commentator,
    ]);
  });
}
