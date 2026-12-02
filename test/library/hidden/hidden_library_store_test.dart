import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const store = HiddenLibraryStore();
  late MemoryCacheProvider cache;

  setUp(() async {
    cache = MemoryCacheProvider();
    await Settings.init(cacheProvider: cache);
    await store.resetRuntimeStateForAppRestart();
  });

  test('שמירה וטעינה של הסתרות (issue #1448)', () async {
    await store.save(
      const HiddenLibrarySelection(
        bookKeys: {'o__10__שמות'},
        categoryPaths: {'/תנ"ך/תורה'},
      ),
    );

    final loaded = store.load();

    expect(loaded.bookKeys, {'o__10__שמות'});
    expect(loaded.categoryPaths, {'/תנ"ך/תורה'});
  });

  test('אין הסתרות שמורות — נטען ריק (issue #1448)', () {
    expect(store.load().isEmpty, isTrue);
  });

  test('ערך פגום אינו מסתיר דבר (issue #1448)', () async {
    await Settings.setValue<String>(
      HiddenLibraryStore.bookKeysSetting,
      'not json at all',
    );

    expect(
      store.load().bookKeys,
      isEmpty,
      reason: 'ברירת המחדל הבטוחה היא להציג, לא להעלים בשקט',
    );
  });

  test('ערכים ריקים מסוננים (issue #1448)', () async {
    await Settings.setValue<String>(
      HiddenLibraryStore.categoryPathsSetting,
      '["", "/תנ\\"ך", 7]',
    );

    expect(store.load().categoryPaths, {'/תנ"ך'});
  });

  test('כשל בכתיבה השנייה מחזיר את הבחירה שנשמרה בפועל', () async {
    await Settings.init(cacheProvider: _FailingCategoryCacheProvider());
    final result = await store.saveAndRead(
      const HiddenLibrarySelection(
        bookKeys: {'o__10__שמות'},
        categoryPaths: {'/תורה'},
      ),
    );

    expect(result.error, isA<StateError>());
    expect(result.actual.bookKeys, {'o__10__שמות'});
    expect(result.actual.categoryPaths, isEmpty);
  });

  test('החרגה מחיפוש נשמרת בנפרד ואינה משדרת שינוי נראות כללי', () async {
    const search = HiddenLibraryStore.searchOnly();
    await store.save(const HiddenLibrarySelection(bookKeys: {'general'}));
    final generalEvents = <HiddenLibrarySelection>[];
    final searchEvents = <HiddenLibrarySelection>[];
    final generalSubscription = store.changes.listen(generalEvents.add);
    final searchSubscription = search.changes.listen(searchEvents.add);
    addTearDown(generalSubscription.cancel);
    addTearDown(searchSubscription.cancel);

    await search.save(
      const HiddenLibrarySelection(
        bookKeys: {'search', 'general'},
        categoryPaths: {'/קטגוריה'},
      ),
    );
    expect(generalEvents, isEmpty);
    expect(searchEvents, [search.load()]);
    expect(store.load().bookKeys, {'general'});
    expect(store.load().categoryPaths, isEmpty);
    expect(store.loadForIndex().bookKeys, {'general', 'search'});
    expect(store.loadForIndex().categoryPaths, {'/קטגוריה'});
    expect(search.loadForIndex(), store.loadForIndex());

    await Settings.init(cacheProvider: cache);
    expect(search.load().bookKeys, {'search', 'general'});
    expect(store.load().bookKeys, {'general'});
  });

  test('העדפות ישנות נשארות הסתרה כללית ללא החרגות חדשות', () async {
    await Settings.setValue<String>(
      HiddenLibraryStore.bookKeysSetting,
      '["old"]',
    );
    await Settings.setValue<String>(
      HiddenLibraryStore.categoryPathsSetting,
      '["/old"]',
    );
    expect(const HiddenLibraryStore.searchOnly().load().isEmpty, isTrue);
    expect(store.loadForIndex(), store.load());
    await const HiddenLibraryStore.searchOnly().save(
      const HiddenLibrarySelection(bookKeys: {'new'}),
    );
    expect(
      Settings.getValue<String>(HiddenLibraryStore.bookKeysSetting),
      '["old"]',
    );
    expect(
      Settings.getValue<String>(HiddenLibraryStore.categoryPathsSetting),
      '["/old"]',
    );
  });

  test('כתיבה חלקית של החרגות מדווחת רק את מצב החנות שלה', () async {
    await Settings.init(
      cacheProvider: _FailingCategoryCacheProvider(
        failingKey: HiddenLibraryStore.searchCategoryPathsSetting,
      ),
    );
    await store.save(const HiddenLibrarySelection(bookKeys: {'general'}));
    final result = await const HiddenLibraryStore.searchOnly().saveAndRead(
      const HiddenLibrarySelection(
        bookKeys: {'search'},
        categoryPaths: {'/search'},
      ),
    );
    expect(result.error, isA<StateError>());
    expect(result.actual.bookKeys, {'search'});
    expect(result.actual.categoryPaths, isEmpty);
    expect(store.load().bookKeys, {'general'});
    expect(store.loadForIndex().bookKeys, {'general', 'search'});
  });

  test('מצב עדכון האינדקס משותף ומדווח גם כשל שנשאר להתאוששות', () async {
    const search = HiddenLibraryStore.searchOnly();
    final states = <(bool, bool)>[];
    final subscription = search.indexChanges.listen((_) {
      states.add((
        search.isIndexUpdateRunning,
        search.hasPendingVisibilityIndex,
      ));
    });
    addTearDown(subscription.cancel);
    final revision = await store.beginVisibilityIndexUpdate();
    await store.completeVisibilityIndexUpdate(revision, false);
    expect(states, [(true, true), (false, true)]);
    await store.clearPendingVisibilityIndex(store.visibilityRevision);
    expect(states.last, (false, false));
  });

  test(
    'כשל בניקוי סמן מדווח שהעבודה הסתיימה אך עדיין דרושה התאוששות',
    () async {
      await Settings.init(cacheProvider: _FailingMarkerClearCacheProvider());
      const search = HiddenLibraryStore.searchOnly();
      final states = <(bool, bool)>[];
      final subscription = search.indexChanges.listen((_) {
        states.add((
          search.isIndexUpdateRunning,
          search.hasPendingVisibilityIndex,
        ));
      });
      addTearDown(subscription.cancel);
      final revision = await store.beginVisibilityIndexUpdate();
      await expectLater(
        store.completeVisibilityIndexUpdate(revision, true),
        throwsStateError,
      );
      expect(states, [(true, true), (false, true)]);
      expect(search.isIndexUpdateRunning, isFalse);
      expect(search.hasPendingVisibilityIndex, isTrue);
    },
  );

  test('סימון ממתין נשמר לפני הבחירה ושורד אתחול הגדרות', () async {
    await store.beginVisibilityIndexUpdate();
    await store.save(const HiddenLibrarySelection(bookKeys: {'book'}));
    await Settings.init(cacheProvider: cache);

    expect(store.load().bookKeys, {'book'});
    expect(store.hasPendingVisibilityIndex, isTrue);
    await store.clearPendingVisibilityIndex(store.visibilityRevision);
  });
}

class _FailingCategoryCacheProvider extends MemoryCacheProvider {
  final String failingKey;
  _FailingCategoryCacheProvider({
    this.failingKey = HiddenLibraryStore.categoryPathsSetting,
  });

  @override
  Future<void> setObject<T>(String key, T? value) async {
    if (key == failingKey) {
      throw StateError('second write failed');
    }
    await super.setObject<T>(key, value);
  }
}

class _FailingMarkerClearCacheProvider extends MemoryCacheProvider {
  @override
  Future<void> setObject<T>(String key, T? value) async {
    if (key == HiddenLibraryStore.pendingVisibilityIndexSetting &&
        value == false) {
      throw StateError('marker clear failed');
    }
    await super.setObject<T>(key, value);
  }
}
