/// טסט אינטגרציה מקיף לקריאת PDF
///
/// מדמה מסע קריאה שלם ברמת ה-BLoC:
/// פתיחה → חיפוש → חלוניות → זום → הגדרות → סגירה
/// ומעבר בין טאבים דרך TabsBloc.
///
/// הערה: PdfViewer (pdfrx) דורש rendering פיזי ולא ניתן ל-widget test ישיר.
/// לכן מדמים את DocumentReady באופן ישיר, כפי שעושה ה-viewer בפועל.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show BlocBase;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';

// ─── fakes ───────────────────────────────────────────────────────────────────

class _FakeDocumentRef extends Fake implements PdfDocumentRef {}

class _FakeTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => [];
  @override
  int loadCurrentTabIndex() => 0;
  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}
  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}

// ─── seed helper ─────────────────────────────────────────────────────────────

extension _Seed<S> on BlocBase<S> {
  void seed(S state) {
    // ignore: invalid_use_of_visible_for_testing_member
    emit(state);
  }
}

// ─── helpers ─────────────────────────────────────────────────────────────────

PdfBook _book({
  String path = '/nonexistent/ספר_בדיקה.pdf',
  String title = 'ספר בדיקה',
}) => PdfBook(title: title, path: path);

PdfBookTab _tab({String title = 'ספר בדיקה', int page = 1}) => PdfBookTab(
  book: _book(title: title),
  pageNumber: page,
);

PdfBookBloc _makeBloc(PdfBookTab tab) => PdfBookBloc(
  tab: tab,
  initialState: PdfBookInitial(
    book: tab.book,
    initialPageNumber: tab.pageNumber,
  ),
  pdfrxInit: () async {},
);

/// מחכה שה-bloc יגיע למצב מסוים
Future<S> _waitFor<S extends PdfBookState>(PdfBookBloc bloc) async {
  if (bloc.state is S) return bloc.state as S;
  return bloc.stream.firstWhere((s) => s is S).then((s) => s as S);
}

/// מדמה DocumentReady (מה-PdfViewer) ומחכה ל-PdfBookLoaded
Future<PdfBookLoaded> _readyDoc(
  PdfBookBloc bloc, {
  int totalPages = 100,
}) async {
  bloc.seed(PdfBookLoading(book: bloc.tab.book));
  bloc.add(
    DocumentReady(
      documentRef: _FakeDocumentRef(),
      totalPages: totalPages,
      outline: const [],
    ),
  );
  return _waitFor<PdfBookLoaded>(bloc);
}

// ─────────────────────────────────────────────────────────────────────────────

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  // ══════════════════════════════════════════════════════════════════════════
  group('תרחישי גבול', () {
    test('DocumentLoadFailed → PdfBookError עם הודעה', () async {
      final tab = _tab();
      final bloc = _makeBloc(tab);
      addTearDown(bloc.close);

      bloc.seed(PdfBookLoading(book: tab.book));
      bloc.add(const DocumentLoadFailed('שגיאת רשת'));
      final err = await _waitFor<PdfBookError>(bloc);
      expect(err.message, 'שגיאת רשת');
      expect(err.book.title, 'ספר בדיקה');
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  group('חיפוש מתקדם', () {
    test('מחזור searchMode: exact → fuzzy → advanced → exact', () async {
      final bloc = _makeBloc(_tab());
      addTearDown(bloc.close);
      await _readyDoc(bloc, totalPages: 10);

      final modes = <SearchMode>[];
      final sub = bloc.stream.listen((s) {
        if (s is PdfBookLoaded) modes.add(s.searchMode);
      });
      bloc.add(const UpdateSearchOptions(searchMode: SearchMode.fuzzy));
      bloc.add(const UpdateSearchOptions(searchMode: SearchMode.advanced));
      bloc.add(const UpdateSearchOptions(searchMode: SearchMode.exact));
      await Future.delayed(Duration.zero);
      await sub.cancel();

      expect(modes, [SearchMode.fuzzy, SearchMode.advanced, SearchMode.exact]);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  group('מעבר בין טאבי PDF', () {
    test('פתיחת שני טאבים, מעבר ביניהם, סגירת אחד', () async {
      final bloc = TabsBloc(repository: _FakeTabsRepository());
      addTearDown(bloc.close);

      final tab1 = _tab(title: 'ספר בראשית');
      final tab2 = _tab(title: 'ספר שמות');

      bloc.add(AddTab(tab1));
      await bloc.stream.firstWhere(
        (s) => s.tabs.any((t) => t.title == 'ספר בראשית'),
      );
      expect(bloc.state.tabs, hasLength(1));

      bloc.add(AddTab(tab2));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      expect(bloc.state.currentTabIndex, 1);

      // מעבר לטאב ראשון
      bloc.add(SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      expect(bloc.state.currentTab?.title, 'ספר בראשית');

      // מעבר לטאב שני
      bloc.add(SetCurrentTab(1));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);
      expect(bloc.state.currentTab?.title, 'ספר שמות');

      // סגירת הטאב הנוכחי
      bloc.add(RemoveTab(tab2));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      expect(bloc.state.tabs.first.title, 'ספר בראשית');
    });

    test(
      'ניווט קדימה ואחורה NavigateToPreviousTab/NavigateToNextTab',
      () async {
        final bloc = TabsBloc(repository: _FakeTabsRepository());
        addTearDown(bloc.close);

        bloc.add(AddTab(_tab(title: 'ספר א')));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);
        bloc.add(AddTab(_tab(title: 'ספר ב')));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);
        bloc.add(AddTab(_tab(title: 'ספר ג')));
        await bloc.stream.firstWhere((s) => s.tabs.length == 3);
        expect(bloc.state.currentTabIndex, 2);

        bloc.add(NavigateToPreviousTab());
        await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);
        expect(bloc.state.currentTab?.title, 'ספר ב');

        bloc.add(NavigateToPreviousTab());
        await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
        expect(bloc.state.currentTab?.title, 'ספר א');

        bloc.add(NavigateToNextTab());
        await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);
        expect(bloc.state.currentTab?.title, 'ספר ב');
      },
    );

    test('CloneTab יוצר עותק עצמאי של טאב PDF', () async {
      final bloc = TabsBloc(repository: _FakeTabsRepository());
      addTearDown(bloc.close);

      final tab = _tab(title: 'ספר בדיקה', page: 42);
      bloc.add(AddTab(tab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(CloneTab(tab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final cloned = bloc.state.tabs[1] as PdfBookTab;
      expect(cloned.title, 'ספר בדיקה');
      expect(cloned.pageNumber, 42);
      expect(identical(tab, cloned), isFalse);
    });
  });
}
