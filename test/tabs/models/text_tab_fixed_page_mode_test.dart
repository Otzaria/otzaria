import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';

import '../../helpers/memory_settings_cache.dart';

TextBook _book({BookSource source = BookSource.official}) => TextBook(
  title: 'ברכות',
  categoryPath: 'תלמוד בבלי/סדר זרעים',
  categoryId: 12,
  source: source,
);

TextBookInitial _initial(TextBookTab tab) => tab.bloc.state as TextBookInitial;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  test(
    'legacy preference remains columns and prevents automatic migration',
    () async {
      await PageShapeSettingsManager.saveViewModePreference('ברכות', true);
      final tab = TextBookTab(book: _book(), index: 4);
      addTearDown(tab.dispose);
      expect(_initial(tab).showPageShapeView, isTrue);
      expect(_initial(tab).showFixedPageView, isFalse);
      expect(_initial(tab).resolveFixedPageDefault, isFalse);
    },
  );

  test(
    'only a new book without preferences requests the installed-data default',
    () async {
      final fresh = TextBookTab(book: _book(), index: 4);
      addTearDown(fresh.dispose);
      expect(_initial(fresh).resolveFixedPageDefault, isTrue);
      await FixedPagePreferences.save(_book(), false);
      final explicitText = TextBookTab(book: _book(), index: 4);
      addTearDown(explicitText.dispose);
      expect(_initial(explicitText).showFixedPageView, isFalse);
      expect(_initial(explicitText).resolveFixedPageDefault, isFalse);
    },
  );

  test(
    'legacy JSON stays columns even when the new preference is enabled',
    () async {
      await FixedPagePreferences.save(_book(), true);
      final tab = TextBookTab.fromJson({
        'book': _book().toJson(),
        'initalIndex': 4,
        'showPageShapeView': true,
        'commentators': <String>[],
      });
      addTearDown(tab.dispose);
      expect(_initial(tab).showPageShapeView, isTrue);
      expect(_initial(tab).showFixedPageView, isFalse);
      expect(_initial(tab).resolveFixedPageDefault, isFalse);
    },
  );

  test('fixed mode round-trips separately and retains its legacy fallback', () {
    final original = TextBookTab(
      book: _book(),
      index: 4,
      showPageShapeView: true,
      showFixedPageView: true,
    );
    addTearDown(original.dispose);
    const page = TalmudDafRef('כרך ב', 'עמוד 12');
    original.lastFixedPage = page;
    original.lines.reportExternalLine(10);
    final saved = original.toJson();
    expect(saved['showPageShapeView'], isTrue);
    expect(saved['showFixedPageView'], isTrue);
    expect(saved.containsKey('fixedPage'), isFalse);
    TalmudDafRef? pageOf(TextBookTab tab) =>
        TalmudDafRef.fromViewHint(tab.readingAnchor.viewHint);
    final restored = TextBookTab.fromJson(saved);
    addTearDown(restored.dispose);
    expect(_initial(restored).showFixedPageView, isTrue);
    expect(_initial(restored).showPageShapeView, isTrue);
    expect(pageOf(restored), page);
    expect(restored.readingAnchor.line, 10);
    final clone = restored.clone() as TextBookTab;
    addTearDown(clone.dispose);
    expect(pageOf(clone), page);
    expect(clone.readingAnchor.line, 10);
    // שמירה ישנה: העמוד בשדה `fixedPage` נכנס לעוגן.
    final unhinted = Map.of(saved['readingAnchor'] as Map)..remove('viewHint');
    final legacyPage = TextBookTab.fromJson({
      ...saved,
      'readingAnchor': unhinted,
      'fixedPage': page.toJson(),
    });
    addTearDown(legacyPage.dispose);
    expect(pageOf(legacyPage), page);
    expect(legacyPage.readingAnchor.line, 10);
    final malformed = TextBookTab.fromJson({
      ...saved,
      'readingAnchor': unhinted,
      'fixedPage': {'tract': 2, 'stem': 'עמוד 12'},
    });
    addTearDown(malformed.dispose);
    expect(malformed.readingAnchor.viewHint, isNull);
    expect(malformed.readingAnchor.line, 10);
    final legacy = TextBookTab.fromJson({...saved, 'showFixedPageView': false});
    addTearDown(legacy.dispose);
    expect(_initial(legacy).showPageShapeView, isTrue);
  });

  test(
    'switching to fixed mode preserves the exact line, fraction and page hint',
    () {
      final tab = TextBookTab(book: _book(), index: 4);
      addTearDown(tab.dispose);
      final loaded = TextBookLoaded(
        book: tab.book,
        showLeftPane: false,
        content: const ['שורה א', 'שורה ב'],
        fontSize: 18,
        showSplitView: false,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        linksByLine: const {},
        tableOfContents: const [],
        visibleIndices: const [2],
        selectedIndex: 1,
        searchText: '',
        currentTitle: 'סימן א',
        searchMode: SearchMode.exact,
      );
      const page = TalmudDafRef('כרך ב', 'עמוד 12');

      tab.switchFixedPageView(
        loaded,
        fixed: true,
        anchorLine: 9,
        intraLineFraction: 0.37,
        viewHint: page.viewHint,
      );

      final position = tab.lines.position.value;
      expect(position?.topLine, 9);
      expect(position?.intraLineFraction, 0.37);
      expect(position?.viewHint, page.viewHint);
      expect(position?.isTarget, isTrue);
    },
  );

  test(
    'a pending explicit navigation is persisted without the previous page',
    () {
      final tab = TextBookTab(book: _book(), index: 4, showFixedPageView: true);
      addTearDown(tab.dispose);
      const page = TalmudDafRef('volume', 'page-two');
      tab.lastFixedPage = page;
      tab.lines.reportExternalLine(10, viewHint: page.viewHint);
      tab.lines.scrollToLineOnNextAttach(10, intraLineFraction: 0.2);
      final restored = TextBookTab.fromJson(tab.toJson());
      addTearDown(restored.dispose);
      expect(restored.readingAnchor.line, 10);
      expect(restored.readingAnchor.intraLineFraction, 0.2);
      expect(restored.readingAnchor.viewHint, isNull);
    },
  );

  test(
    'personal and attached books cannot inherit the official fixed reader',
    () async {
      await FixedPagePreferences.save(_book(), true);
      for (final source in [
        BookSource.user,
        BookSource.attached('my-library'),
      ]) {
        final book = _book(source: source);
        expect(FixedPagePreferences.get(book), isNull);
        expect(TalmudDafAvailability.supports(book), isFalse);
        final tab = TextBookTab(book: book, index: 0, showFixedPageView: true);
        addTearDown(tab.dispose);
        expect(_initial(tab).showFixedPageView, isFalse);
      }
    },
  );

  test(
    'a book opened without its category keeps its fixed-page choice',
    () async {
      await FixedPagePreferences.save(_book(), true);
      final tab = TextBookTab(
        book: TextBook(
          title: 'ברכות',
          categoryPath: 'תלמוד בבלי/סדר זרעים',
          source: BookSource.official,
        ),
        index: 4,
      );
      addTearDown(tab.dispose);
      expect(_initial(tab).showFixedPageView, isTrue);
      // ובכיוון ההפוך: בחירה שנשמרה בלי קטגוריה חלה גם על הספר המלא.
      await Settings.init(cacheProvider: MemorySettingsCache());
      await FixedPagePreferences.save(tab.book, true);
      expect(FixedPagePreferences.get(_book()), isTrue);
    },
  );

  test(
    'preferences distinguish same-title books even without a category',
    () async {
      final first = TextBook(title: 'ברכות', id: 10, categoryId: 12);
      final second = TextBook(title: 'ברכות', id: 11, categoryId: 12);
      final differentCategory = TextBook(title: 'ברכות', categoryId: 13);
      await FixedPagePreferences.save(first, true);
      expect(FixedPagePreferences.get(second), isNull);
      expect(FixedPagePreferences.get(differentCategory), isNull);
      await FixedPagePreferences.save(second, false);
      expect(
        FixedPagePreferences.get(TextBook(title: 'ברכות', id: 10)),
        isTrue,
      );
      expect(
        FixedPagePreferences.get(TextBook(title: 'ברכות', id: 11)),
        isFalse,
      );
      expect(FixedPagePreferences.get(first), isTrue);
    },
  );
}
