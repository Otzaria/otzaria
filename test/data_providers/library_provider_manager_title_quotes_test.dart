import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

class _Provider implements LibraryProvider {
  final requestedTitles = <String>[];

  @override
  bool get isInitialized => true;

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async {
    requestedTitles.add(title);
    return 'טקסט';
  }

  @override
  Future<Set<String>> getAvailableBookTitles() async => {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BookCompositeKey _key(String title, int categoryId) =>
    BookCompositeKey.create(title: title, categoryId: categoryId);

void main() {
  final manager = LibraryProviderManager.instance;

  tearDown(manager.resetForTesting);

  group('שמות סדרות אחידים (#6234)', () {
    for (final rename in [
      (
        id: 1963,
        oldTitle: 'חידושי רמב"ן על שבת',
        title: 'חידושי הרמב"ן על שבת',
      ),
      (
        id: 2116,
        oldTitle: 'תוספות רי"ד על כתובות',
        title: 'תוספות הרי"ד על כתובות',
      ),
      (
        id: 7418,
        oldTitle: 'חידושי רמב״ן על כתובות',
        title: 'חידושי הרמב״ן על כתובות',
      ),
      (id: 6995, oldTitle: 'אהל משה', title: 'אהל משה (על משנה תורה)'),
      (
        id: 8391,
        oldTitle: 'אהל משה (הורוביץ) חלק א',
        title: 'אהל משה (על הש"ס)',
      ),
      (
        id: 6356,
        oldTitle: 'שו״ת אהל משה',
        title: 'שו"ת אהל משה (קרינס)',
      ),
      (id: 6356, oldTitle: 'שות אהל משה', title: 'שו"ת אהל משה (קרינס)'),
      (id: 6356, oldTitle: 'שות אהל משה', title: 'שו״ת אהל משה'),
    ]) {
      test(
        'כותרת שמורה נפתרת למזהה ולכותרת המאומתים: ${rename.oldTitle} → ${rename.title}',
        () async {
          final provider = _Provider();
          final key = _key(rename.title, 7);
          manager.seedMappingsForTesting(
            mapping: {key: provider},
            providers: [provider],
            bookIds: {key: rename.id},
          );

          expect(await manager.getBookText(rename.oldTitle), 'טקסט');
          expect(provider.requestedTitles, [rename.title]);
          expect(
            manager.catalogTitleFor(
              rename.oldTitle,
              source: BookSource.official,
              bookId: rename.id,
            ),
            rename.title,
          );
          expect(
            manager.catalogTitleFor(
              rename.oldTitle,
              source: BookSource.official,
              bookId: 99999,
            ),
            isNull,
          );
          for (final source in [
            BookSource.user,
            BookSource.attached('review'),
          ]) {
            expect(
              manager.catalogTitleFor(
                rename.oldTitle,
                source: source,
                bookId: rename.id,
              ),
              isNull,
            );
          }
        },
      );
    }

    test('כתובות נפתר בגרשיים המקוריים בלבד, בלי ניחוש כותרת', () async {
      final provider = _Provider();
      final key = _key('חידושי הרמב״ן על כתובות', 7);
      manager.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
        bookIds: {key: 7418},
      );

      expect(await manager.getBookText('חידושי רמב"ן על כתובות'), isNull);
      expect(await manager.getBookText('חידושי רמבן על כתובות'), isNull);
    });
  });

  group('כותרת שנשמרה בלי גרשיים (#2766)', () {
    test('כותרת ישנה נפתרת רק לספר הרשמי המאומת', () async {
      final provider = _Provider();
      final key = _key('שו״ת באר מרדכי', 7);
      manager.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
        bookIds: {key: 7458},
      );

      expect(manager.getProviderForBook('שות באר מרדכי'), same(provider));
      expect(await manager.getBookText('שות באר מרדכי'), 'טקסט');
      expect(provider.requestedTitles, ['שו״ת באר מרדכי']);
      expect(await manager.getBookText('שות  באר מרדכי'), isNull);
      expect(
        manager.catalogTitleFor('שות באר מרדכי', source: BookSource.user),
        isNull,
      );
      expect(
        manager.catalogTitleFor(
          'שות באר מרדכי',
          source: BookSource.official,
          bookId: 123,
        ),
        isNull,
      );
      expect(
        manager.catalogTitleFor(
          'שות באר מרדכי',
          source: BookSource.official,
          bookId: 7458,
        ),
        'שו״ת באר מרדכי',
      );
    });

    test('התאמה מדויקת גוברת על התאמה בלי גרשיים', () {
      final quoted = _Provider();
      final plain = _Provider();
      final quotedKey = _key('שו״ת באר מרדכי', 1);
      manager.seedMappingsForTesting(
        mapping: {quotedKey: quoted, _key('שות באר מרדכי', 2): plain},
        bookIds: {quotedKey: 7458},
        providers: [quoted, plain],
      );

      expect(manager.getProviderForBook('שות באר מרדכי'), same(plain));
      expect(manager.getProviderForBook('שו״ת באר מרדכי'), same(quoted));
    });

    test('כמה כותרות שמתנרמלות לאותה מחרוזת — לא מנחשים', () {
      final first = _Provider();
      final second = _Provider();
      manager.seedMappingsForTesting(
        mapping: {
          _key('שו״ת דברי חיים', 1): first,
          _key('שו"ת דברי חיים', 2): second,
        },
        providers: [first, second],
      );

      expect(manager.getProviderForBook('שות דברי חיים'), isNull);
    });
  });

  group('responsa title chain (#5950)', () {
    const oldTitle = 'מהרם לובלין';
    const intermediateTitle = 'מהר״ם לובלין';
    const currentTitle = 'שו״ת מהר״ם לובלין';

    _Provider seed(String title, {int bookId = 6292}) {
      final provider = _Provider();
      final key = _key(title, 7);
      manager.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
        bookIds: {key: bookId},
      );
      return provider;
    }

    test('both earlier titles load the current official content', () async {
      final provider = seed(currentTitle);
      for (final title in [oldTitle, intermediateTitle]) {
        expect(await manager.getBookText(title), 'טקסט');
        expect(
          manager.catalogTitleFor(
            title,
            source: BookSource.official,
            bookId: 6292,
          ),
          currentTitle,
        );
      }
      expect(provider.requestedTitles, [currentTitle, currentTitle]);
    });

    test('saved book metadata survives the title upgrade', () async {
      final provider = seed(currentTitle);
      for (final title in [oldTitle, intermediateTitle]) {
        final saved = TextBook(
          id: 6292,
          title: title,
          categoryId: 7,
          author: 'רבי מאיר מלובלין',
        );
        final restored = TextBook.fromJson(saved.toJson()).withCatalogTitle();
        expect(restored.title, currentTitle);
        expect(restored.id, 6292);
        expect(restored.categoryId, 7);
        expect(restored.author, saved.author);
        expect(restored.source, BookSource.official);
        expect(await restored.text, 'טקסט');
      }
      expect(provider.requestedTitles, [currentTitle, currentTitle]);
    });

    test('intermediate catalogs and replacement catalogs both work', () async {
      final intermediate = seed(intermediateTitle);
      expect(await manager.getBookText(oldTitle), 'טקסט');
      expect(intermediate.requestedTitles, [intermediateTitle]);
      final current = seed(currentTitle);
      expect(await manager.getBookText(oldTitle), 'טקסט');
      expect(await manager.getBookText(intermediateTitle), 'טקסט');
      expect(current.requestedTitles, [currentTitle, currentTitle]);
    });

    test('wrong ID or source cannot retarget a saved book', () {
      seed(currentTitle, bookId: 6293);
      expect(manager.getProviderForBook(oldTitle), isNull);
      seed(currentTitle);
      for (final source in [
        BookSource.user,
        BookSource.attached('same-title'),
      ]) {
        final saved = TextBook(id: 6292, title: oldTitle, source: source);
        expect(saved.withCatalogTitle(), same(saved));
      }
      final wrongId = TextBook(id: 6293, title: intermediateTitle);
      expect(wrongId.withCatalogTitle(), same(wrongId));
    });

    test('a reused old title keeps its exact provider', () async {
      final current = _Provider();
      final exact = _Provider();
      final currentKey = _key(currentTitle, 7);
      final exactKey = _key(oldTitle, 8);
      manager.seedMappingsForTesting(
        mapping: {currentKey: current, exactKey: exact},
        providers: [current, exact],
        bookIds: {currentKey: 6292, exactKey: 9000},
      );
      expect(await manager.getBookText(oldTitle), 'טקסט');
      expect(exact.requestedTitles, [oldTitle]);
      expect(current.requestedTitles, isEmpty);
    });
  });
}
