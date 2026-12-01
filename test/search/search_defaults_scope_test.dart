import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show SearchScope, WordMatchMode;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const inBook = SearchDefaultsScope.inBook;
  late MemoryCacheProvider cache;

  setUp(() async {
    cache = MemoryCacheProvider();
    await Settings.init(cacheProvider: cache);
  });

  tearDown(() {
    for (final scope in SearchDefaultsScope.values) {
      SearchDefaults.rememberSessionMode(SearchMode.exact, scope: scope);
      SearchDefaults.rememberSessionOptions({}, scope: scope);
      SearchDefaults.rememberSessionExactOptions({}, scope: scope);
      for (final mode in SearchMode.values) {
        SearchDefaults.rememberSessionDistance(0, mode, scope: scope);
      }
      SearchDefaults.rememberSessionAnyOrder(false, scope: scope);
      SearchDefaults.rememberSessionMatchPolicy(
        SearchMatchPolicy.standard,
        scope: scope,
      );
      SearchDefaults.rememberSessionSemantic(false, scope: scope);
    }
  });

  test(
    'legacy values are copied once, including mode, options and distance',
    () async {
      await Settings.setValue<String>('key-search-default-mode', 'advanced');
      await Settings.setValue<int>('key-search-default-distance', 3);
      await Settings.setValue<bool>('key-search-default-any-order', true);
      await Settings.setValue<String>(
        'key-search-default-options',
        jsonEncode({'קידומות': true, 'ראשי תיבות': true}),
      );
      await Settings.setValue<String>(
        'key-search-default-word-match-mode',
        'atLeast',
      );
      await Settings.setValue<int>('key-search-default-word-match-count', 3);

      final original = InBookSearchSettings.savedDefaults();
      expect(original.searchMode, SearchMode.advanced);
      expect(original.distance, 3);
      // "בכל סדר" שמור, אך אינו חל כשנבחרה התאמה לחלק מהמילים.
      expect(SearchDefaults.loadAnyOrderDefault(scope: inBook), isTrue);
      expect(original.requestedMatchPolicy.anyOrder, isFalse);
      expect(
        original.requestedMatchPolicy.wordMatchMode,
        WordMatchMode.atLeast,
      );
      expect(original.requestedMatchPolicy.wordMatchCount, 3);
      expect(original.optionsForEveryWord, {
        'קידומות': true,
        'ראשי תיבות': true,
      });

      SearchDefaults.saveModeDefault(SearchMode.exact);
      SearchDefaults.saveDistanceDefault(9, mode: SearchMode.advanced);
      SearchDefaults.saveDefaults({});
      SearchDefaults.saveAnyOrderDefault(false);
      SearchDefaults.saveMatchPolicyDefault(SearchMatchPolicy.standard);

      final unchanged = InBookSearchSettings.savedDefaults();
      expect(unchanged.searchMode, original.searchMode);
      expect(unchanged.distance, original.distance);
      expect(unchanged.requestedMatchPolicy, original.requestedMatchPolicy);
      expect(unchanged.optionsForEveryWord, original.optionsForEveryWord);
    },
  );

  test('changing library defaults before opening a book preserves the legacy profile', () async {
    await Settings.setValue<String>('key-search-default-mode', 'advanced');
    await Settings.setValue<int>('key-search-default-distance-advanced', 4);

    SearchDefaults.saveModeDefault(SearchMode.exact);
    SearchDefaults.saveDistanceDefault(8, mode: SearchMode.advanced);

    final book = InBookSearchSettings.savedDefaults();
    expect(book.searchMode, SearchMode.advanced);
    expect(book.distance, 4);
    expect(SearchDefaults.loadModeDefault(), SearchMode.exact);
    expect(SearchDefaults.loadDistanceDefault(SearchMode.advanced), 8);
  });

  for (final scope in SearchDefaultsScope.values) {
    final other = scope == inBook ? SearchDefaultsScope.library : inBook;
    test('saving $scope leaves $other unchanged', () {
      SearchDefaults.saveModeDefault(SearchMode.exact, scope: other);
      SearchDefaults.saveExactDefaults({'סיומות דקדוקיות': true}, scope: other);
      SearchDefaults.saveDefaults({'ראשי תיבות': true}, scope: other);
      SearchDefaults.saveDistanceDefault(
        2,
        mode: SearchMode.advanced,
        scope: other,
      );
      SearchDefaults.saveAnyOrderDefault(false, scope: other);
      SearchDefaults.saveMatchPolicyDefault(
        SearchMatchPolicy.standard,
        scope: other,
      );

      SearchDefaults.saveModeDefault(SearchMode.advanced, scope: scope);
      SearchDefaults.saveExactDefaults({
        'קידומות דקדוקיות': true,
      }, scope: scope);
      SearchDefaults.saveDefaults({'קידומות': true}, scope: scope);
      SearchDefaults.saveDistanceDefault(
        6,
        mode: SearchMode.advanced,
        scope: scope,
      );
      SearchDefaults.saveAnyOrderDefault(true, scope: scope);
      SearchDefaults.saveMatchPolicyDefault(
        const SearchMatchPolicy(
          proximityScope: SearchScope.sameParagraph,
          wordMatchMode: WordMatchMode.atLeast,
          wordMatchCount: 3,
        ),
        scope: scope,
      );

      expect(SearchDefaults.loadModeDefault(scope: other), SearchMode.exact);
      expect(SearchDefaults.loadExactDefaults(scope: other), {
        'סיומות דקדוקיות': true,
      });
      expect(SearchDefaults.loadDefaults(scope: other), {'ראשי תיבות': true});
      expect(
        SearchDefaults.loadDistanceDefault(SearchMode.advanced, scope: other),
        2,
      );
      expect(SearchDefaults.loadAnyOrderDefault(scope: other), isFalse);
      expect(
        SearchDefaults.loadMatchPolicyDefault(scope: other),
        SearchMatchPolicy.standard,
      );
      expect(SearchDefaults.loadModeDefault(scope: scope), SearchMode.advanced);
      expect(
        SearchDefaults.loadDistanceDefault(SearchMode.advanced, scope: scope),
        6,
      );
      expect(
        SearchDefaults.loadMatchPolicyDefault(scope: scope).wordMatchCount,
        3,
      );
    });
  }

  test('session options, mode, distance and policy are isolated too', () {
    for (final scope in SearchDefaultsScope.values) {
      final book = scope == inBook;
      SearchDefaults.rememberSessionMode(
        book ? SearchMode.exact : SearchMode.advanced,
        scope: scope,
      );
      SearchDefaults.rememberSessionExactOptions({
        'קידומות דקדוקיות': book,
      }, scope: scope);
      SearchDefaults.rememberSessionOptions({'קידומות': book}, scope: scope);
      SearchDefaults.rememberSessionDistance(
        book ? 1 : 7,
        SearchMode.exact,
        scope: scope,
      );
      SearchDefaults.rememberSessionAnyOrder(book, scope: scope);
      SearchDefaults.rememberSessionMatchPolicy(
        SearchMatchPolicy(
          proximityScope: book
              ? SearchScope.wordDistance
              : SearchScope.sameParagraph,
        ),
        scope: scope,
      );
    }
    for (final scope in SearchDefaultsScope.values) {
      final book = scope == inBook;
      expect(
        SearchDefaults.initialModeForNewSearch(scope: scope),
        book ? SearchMode.exact : SearchMode.advanced,
      );
      expect(SearchDefaults.initialExactOptionsForNewSearch(scope: scope), {
        'קידומות דקדוקיות': book,
      });
      expect(SearchDefaults.initialOptionsForNewSearch(scope: scope), {
        'קידומות': book,
      });
      expect(
        SearchDefaults.initialDistanceForNewSearch(
          SearchMode.exact,
          scope: scope,
        ),
        book ? 1 : 7,
      );
      expect(SearchDefaults.initialAnyOrderForNewSearch(scope: scope), book);
      expect(
        SearchDefaults.initialMatchPolicyForNewSearch(scope: scope)
            .proximityScope,
        book ? SearchScope.wordDistance : SearchScope.sameParagraph,
      );
    }
  });

  test('reopening storage restores the book defaults independently of session state', () async {
    SearchDefaults.saveModeDefault(SearchMode.advanced, scope: inBook);
    SearchDefaults.saveDistanceDefault(
      4,
      mode: SearchMode.advanced,
      scope: inBook,
    );
    SearchDefaults.saveDefaults({'קידומות': true}, scope: inBook);
    SearchDefaults.saveAnyOrderDefault(true, scope: inBook);
    SearchDefaults.saveMatchPolicyDefault(
      const SearchMatchPolicy(
        wordMatchMode: WordMatchMode.atLeast,
        wordMatchCount: 3,
      ),
      scope: inBook,
    );
    final reopened = MemoryCacheProvider();
    for (final key in cache.getKeys().cast<String>()) {
      await reopened.setObject<Object>(key, cache.getValue<Object>(key));
    }
    await Settings.init(cacheProvider: reopened);
    SearchDefaults.rememberSessionMode(SearchMode.fuzzy, scope: inBook);
    SearchDefaults.rememberSessionDistance(
      9,
      SearchMode.advanced,
      scope: inBook,
    );

    final book = InBookSearchSettings.savedDefaults();
    expect(book.searchMode, SearchMode.advanced);
    expect(book.distance, 4);
    expect(book.optionsForEveryWord, {'קידומות': true});
    expect(SearchDefaults.loadAnyOrderDefault(scope: inBook), isTrue);
    expect(book.requestedMatchPolicy.anyOrder, isFalse);
    expect(book.requestedMatchPolicy.wordMatchCount, 3);
    expect(SearchDefaults.loadModeDefault(), SearchMode.exact);
  });

  test('a new dialog tab can use either profile without changing result preferences', () {
    SearchDefaults.saveModeDefault(SearchMode.advanced);
    SearchDefaults.saveDistanceDefault(8, mode: SearchMode.advanced);
    SearchDefaults.saveDefaults({'ראשי תיבות': true});
    SearchDefaults.saveModeDefault(SearchMode.exact, scope: inBook);
    SearchDefaults.saveDistanceDefault(
      2,
      mode: SearchMode.exact,
      scope: inBook,
    );
    SearchDefaults.saveExactDefaults({'קידומות דקדוקיות': true}, scope: inBook);

    final library = SearchingTab.newSearch('חיפוש', '');
    final book = SearchingTab.newSearch('חיפוש', '', defaultsScope: inBook);
    addTearDown(library.dispose);
    addTearDown(book.dispose);
    expect(
      library.searchBloc.state.configuration.searchMode,
      SearchMode.advanced,
    );
    expect(library.searchBloc.state.distance, 8);
    expect(library.globalSearchOptions, {'ראשי תיבות': true});
    expect(book.searchBloc.state.configuration.searchMode, SearchMode.exact);
    expect(book.searchBloc.state.distance, 2);
    expect(book.globalSearchOptions, {'קידומות דקדוקיות': true});
  });

  test('book lexical mode and semantic preferences do not reset the library semantic choice', () {
    SearchDefaults.saveSemanticDefault();
    SearchDefaults.saveSemanticIncludeLexicalDefault(false);
    SearchDefaults.saveSemanticGroupIdenticalDefault(false);
    SearchDefaults.saveModeDefault(SearchMode.exact, scope: inBook);
    SearchDefaults.saveSemanticIncludeLexicalDefault(true, scope: inBook);
    SearchDefaults.saveSemanticGroupIdenticalDefault(true, scope: inBook);
    expect(SearchDefaults.initialSemanticForNewSearch(), isTrue);
    expect(SearchDefaults.loadSemanticDefault(), isTrue);
    expect(SearchDefaults.initialSemanticIncludeLexicalForNewSearch(), isFalse);
    expect(SearchDefaults.initialSemanticGroupIdenticalForNewSearch(), isFalse);
    expect(SearchDefaults.loadSemanticDefault(scope: inBook), isFalse);
    SearchDefaults.saveSemanticDefault(scope: inBook);
    SearchDefaults.saveModeDefault(SearchMode.advanced);
    expect(SearchDefaults.loadSemanticDefault(scope: inBook), isTrue);
    expect(SearchDefaults.initialSemanticForNewSearch(scope: inBook), isTrue);
  });

  test('a malformed migration snapshot does not restore a live link to library defaults', () async {
    await Settings.setValue<String>(
      'key-in-book-search-defaults-legacy',
      '{broken',
    );
    await Settings.setValue<String>('key-search-default-mode', 'advanced');
    await Settings.setValue<int>('key-search-default-distance', 9);
    final book = InBookSearchSettings.savedDefaults();
    expect(book.searchMode, SearchMode.exact);
    expect(book.distance, 0);
  });

  test(
    'book profile and its legacy snapshot are included in fallback backups',
    () async {
      await Settings.setValue<int>('key-search-default-distance', 2);
      SearchDefaults.saveModeDefault(SearchMode.advanced, scope: inBook);
      SearchDefaults.saveDefaults({'קידומות': true}, scope: inBook);
      final backup = BackupService.backupSettingsFromKeys(
        BackupService.fallbackSettingsKeys,
      );
      expect(backup['key-in-book-search-default-mode'], 'advanced');
      expect(
        jsonDecode(backup['key-in-book-search-default-options'] as String),
        {'קידומות': true},
      );
      final restored = MemoryCacheProvider();
      for (final entry in backup.entries) {
        await restored.setObject<Object>(entry.key, entry.value);
      }
      await Settings.init(cacheProvider: restored);
      final book = InBookSearchSettings.savedDefaults();
      expect(book.searchMode, SearchMode.advanced);
      expect(book.distance, 2);
      expect(book.optionsForEveryWord, {'קידומות': true});
      expect(
        BackupService.nonPortableSettingsKeys.intersection(
          SearchDefaults.inBookSettingsKeys.toSet(),
        ),
        isEmpty,
      );
    },
  );
}
