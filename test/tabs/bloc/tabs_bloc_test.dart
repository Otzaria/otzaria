import 'dart:async';
import 'dart:ui' show Size;

import 'package:bloc/bloc.dart';
import 'package:flutter/foundation.dart' show FlutterError;
import 'package:otzaria/pdf_book/models/pdf_reading_location.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/core/pre_close_registry.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/models/pdf_note_anchor.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/resolving_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show SearchScope, WordMatchMode;
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/plugins/services/plugin_text_reader_registry.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../../support/search_engine_test_init.dart';
import '../../plugins/services/plugin_text_reader_registry_test.dart' as reader;

/// מדמה את pdfrx: `isReady` נכון לפני הפריסה, ואז `layout` ו-`goToPage` זורקים.
class _JumpController extends PdfViewerController {
  _JumpController({required this.hasLayout});

  final bool hasLayout;
  final jumps = <int>[];

  @override
  bool get isReady => true;

  @override
  int? get pageNumber => hasLayout ? 3 : null;

  @override
  PdfPageLayout get layout => hasLayout
      ? PdfPageLayout(pageLayouts: const [], documentSize: Size.zero)
      : throw TypeError();

  @override
  Future<void> goToPage({
    required int pageNumber,
    PdfPageAnchor? anchor,
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    if (!hasLayout) throw TypeError();
    jumps.add(pageNumber);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('חזרה לכרטיסייה האחרונה שנצפתה', () {
    late TabsBloc bloc;

    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
      bloc = _newBloc(_FakeTabsRepository());
    });

    tearDown(() => _closeBlocAndAllowDeferredDispose(bloc));

    Future<void> dispatch(
      TabsEvent event,
      bool Function(TabsState) reached,
    ) async {
      final changed = bloc.stream.firstWhere(reached);
      bloc.add(event);
      await changed;
    }

    Future<List<TextBookTab>> addThree() async {
      final tabs = [
        for (var i = 0; i < 3; i++) _createTextTab('$i', categoryId: i),
      ];
      for (final tab in tabs) {
        await dispatch(AddTab(tab), (s) => identical(s.currentTab, tab));
      }
      await dispatch(const SetCurrentTab(0), (s) => s.currentTabIndex == 0);
      await dispatch(const SetCurrentTab(2), (s) => s.currentTabIndex == 2);
      return tabs;
    }

    Future<void> goBackTo(OpenedTab expected) => dispatch(
      NavigateToLastViewedTab(),
      (s) => identical(s.currentTab, expected),
    );

    test('A → C → A → C בלי לסגור כרטיסיות', () async {
      final tabs = await addThree();

      await goBackTo(tabs.first);
      await goBackTo(tabs.last);

      expect(bloc.state.tabs, orderedEquals(tabs));
    });

    test('הסדר החדש אינו משנה את זהות הכרטיסייה הקודמת', () async {
      final tabs = await addThree();
      await dispatch(MoveTab(tabs.last, 0), (s) => s.currentTabIndex == 0);

      await goBackTo(tabs.first);

      expect(bloc.state.currentTabIndex, 1);
    });

    test('כרטיסייה שנסגרה מדולגת לטובת האחרונה שעדיין פתוחה', () async {
      final tabs = await addThree();
      await dispatch(RemoveTab(tabs.first), (s) => s.tabs.length == 2);

      await goBackTo(tabs[1]);

      expect(bloc.state.tabs, hasLength(2));
    });

    test('פתיחה ברקע אינה בחירה חדשה', () async {
      final tabs = await addThree();
      final background = _createTextTab('רקע', categoryId: 4);
      await dispatch(
        AddTab(background, index: 0, inBackground: true),
        (s) => s.tabs.length == 4,
      );

      await goBackTo(tabs.first);
    });

    test('שני עותקים של אותו ספר מזוהים לפי המופע', () async {
      final first = _createTextTab('ספר', categoryId: 1);
      final copy = OpenedTab.from(first);
      await dispatch(AddTab(first), (s) => s.tabs.length == 1);
      await dispatch(AddTab(copy), (s) => s.tabs.length == 2);

      await goBackTo(first);
      await goBackTo(copy);

      expect(bloc.state.tabs, hasLength(2));
    });

    test('החלפת מופע ברקע שומרת את זמן הצפייה', () async {
      final tabs = await addThree();
      final refreshed = _createTextTab('0', categoryId: 0);
      await dispatch(
        ReplaceTab(oldTab: tabs.first, newTab: refreshed),
        (s) => identical(s.tabs.first, refreshed),
      );

      await goBackTo(refreshed);
      await goBackTo(tabs.last);
    });

    for (final count in [0, 1, 3]) {
      test('ללא כרטיסייה קודמת שנצפתה אין מעבר ($count פתוחות)', () async {
        final tabs = [
          for (var i = 0; i < count; i++) _createTextTab('$i', categoryId: i),
        ];
        if (tabs.isNotEmpty) {
          await dispatch(ReplaceAllTabs(tabs, 0), (s) => s.tabs.isNotEmpty);
        }
        final previous = bloc.state;

        bloc.add(NavigateToLastViewedTab());
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state, same(previous));
      });
    }
  });

  for (final replacement in ['resolve', 'swap', 'closePane', 'remap']) {
    for (final viewed in [false, true]) {
      for (final latest in [false, true]) {
        test(
          'MRU נשמר בהחלפת $replacement ברקע, הוצג=$viewed, האחרון=$latest',
          () async {
            await Settings.init(cacheProvider: _MemoryCacheProvider());
            final a = _createTextTab('A', categoryId: 1);
            final resolved = _createTextTab('B', categoryId: 2);
            final OpenedTab b = switch (replacement) {
              'resolve' => ResolvingTab(
                fallbackTab: _createTextTab('B loading', categoryId: 2),
                resolve: () async => resolved,
              ),
              'remap' => PdfBookTab(
                book: PdfBook(title: 'B', path: p.join('/old', 'book.pdf')),
                pageNumber: 1,
              ),
              _ => CombinedTab(
                rightTab: resolved,
                leftTab: _createTextTab('B left', categoryId: 4),
              ),
            };
            final c = _createTextTab('C', categoryId: 3);
            final bloc = _newBloc(_FakeTabsRepository());
            try {
              for (final tab in [a, b, c]) {
                final added = bloc.stream.firstWhere(
                  (s) => s.tabs.contains(tab),
                );
                bloc.add(
                  AddTab(tab, inBackground: identical(tab, b) && !viewed),
                );
                await added;
              }
              if (!latest) {
                final focused = bloc.stream.firstWhere(
                  (s) => identical(s.currentTab, a),
                );
                bloc.add(const SetCurrentTab(0));
                await focused;
              }
              final closing = bloc.state.currentTab!;
              final replaced = bloc.stream.firstWhere(
                (s) => !identical(s.tabs[1], b),
              );
              bloc.add(switch (replacement) {
                'resolve' => ReplaceTab(oldTab: b, newTab: resolved),
                'swap' => const SwapSideBySideTabs(tabIndex: 1),
                'closePane' => ClosePane((b as CombinedTab).leftTab),
                _ => RemapBookPaths('/old', '/new'),
              });
              await replaced;
              final expected = latest ? (viewed ? bloc.state.tabs[1] : a) : c;
              final removed = bloc.stream.firstWhere((s) => s.tabs.length == 2);
              bloc.add(RemoveTab(closing));
              await removed;
              expect(bloc.state.currentTab, same(expected));
            } finally {
              await _closeBlocAndAllowDeferredDispose(bloc);
            }
          },
        );
      }
    }
  }

  for (final detach in [false, true]) {
    for (final viewed in [false, true]) {
      test('MRU של חלוניות אחרי פירוק: detach=$detach, הוצג=$viewed', () async {
        await Settings.init(cacheProvider: _MemoryCacheProvider());
        final a = _createTextTab('A', categoryId: 1);
        final b = CombinedTab(
          rightTab: _createTextTab('B right', categoryId: 2),
          leftTab: _createTextTab('B left', categoryId: 4),
        );
        final c = _createTextTab('C', categoryId: 3);
        final bloc = _newBloc(_FakeTabsRepository());
        try {
          for (final tab in [a, b, c]) {
            final added = bloc.stream.firstWhere((s) => s.tabs.contains(tab));
            bloc.add(AddTab(tab, inBackground: identical(tab, b) && !viewed));
            await added;
          }
          if (viewed) {
            final focused = bloc.stream.firstWhere(
              (s) => identical(s.currentTab, b),
            );
            bloc.add(const SetCurrentTab(1));
            await focused;
          }
          final expanded = bloc.stream.firstWhere((s) => s.tabs.length == 4);
          bloc.add(
            detach
                ? DetachPane(b.leftTab, insertIndex: 2)
                : const ExpandCombinedTab(1),
          );
          await expanded;
          final closing = bloc.state.currentTab!;
          final expected = viewed ? (detach ? b.rightTab : b.leftTab) : c;
          final removed = bloc.stream.firstWhere((s) => s.tabs.length == 3);
          bloc.add(RemoveTab(closing));
          await removed;
          expect(bloc.state.currentTab, same(expected));
        } finally {
          await _closeBlocAndAllowDeferredDispose(bloc);
        }
      });
    }
  }

  test('שכפול ברקע אינו יורש את חותמת הצפייה של המקור', () async {
    await Settings.init(cacheProvider: _MemoryCacheProvider());
    final bloc = _newBloc(_FakeTabsRepository());
    final tabs = [
      for (var i = 0; i < 3; i++) _createTextTab('$i', categoryId: i),
    ];
    try {
      for (final tab in tabs) {
        final added = bloc.stream.firstWhere((s) => s.tabs.contains(tab));
        bloc.add(AddTab(tab));
        await added;
      }
      final copy = OpenedTab.from(tabs[1]);
      final added = bloc.stream.firstWhere((s) => s.tabs.length == 4);
      bloc.add(AddTab(copy, index: 0, inBackground: true));
      await added;
      final removed = bloc.stream.firstWhere((s) => s.tabs.length == 3);
      bloc.add(RemoveTab(tabs.last));
      await removed;
      expect(bloc.state.currentTab, same(tabs[1]));
    } finally {
      await _closeBlocAndAllowDeferredDispose(bloc);
    }
  });

  test('שולחן משוחזר מתחיל בלי היסטוריית הצפייה של השולחן הקודם', () async {
    await Settings.init(cacheProvider: _MemoryCacheProvider());
    final bloc = _newBloc(_FakeTabsRepository());
    final tabs = [
      for (var i = 0; i < 3; i++) _createTextTab('$i', categoryId: i),
    ];
    try {
      for (final tab in tabs) {
        final added = bloc.stream.firstWhere((s) => s.tabs.contains(tab));
        bloc.add(AddTab(tab));
        await added;
      }
      final restored = [
        OpenedTab.from(tabs[1]),
        OpenedTab.from(tabs[0]),
        OpenedTab.from(tabs[2]),
      ];
      final replaced = bloc.stream.firstWhere(
        (s) => identical(s.currentTab, restored.last),
      );
      bloc.add(ReplaceAllTabs(restored, 2));
      await replaced;
      final removed = bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(RemoveTab(restored.last));
      await removed;
      expect(bloc.state.currentTab, same(restored[1]));
    } finally {
      await _closeBlocAndAllowDeferredDispose(bloc);
    }
  });

  group('TabsBloc side-by-side', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('מיזוג לתצוגה מפוצלת משמר את אותן חלוניות ואינו משחרר אותן', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final rightTab = _createTextTab('ספר ימין', categoryId: 1);
      final leftTab = _createTextTab('ספר שמאל', categoryId: 2);

      bloc.add(AddTab(rightTab));
      bloc.add(AddTab(leftTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(CreateCombinedTab(rightTab: rightTab, leftTab: leftTab));
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 1 && s.currentTab is CombinedTab,
      );

      final combinedTab = bloc.state.currentTab! as CombinedTab;
      expect(bloc.state.tabs, hasLength(1));

      // אותם אובייקטים נכנסים לטאב המפוצל: המפתח היציב של כל חלונית מעביר
      // את המסך שלה במקום לבנות אותו מחדש, ולכן מצב הקריאה נשמר. שכפול
      // היה מאבד אותו, ו-scrollController משותף בין שני מסכים חיים היה
      // קורס — מה שמונע כאן על ידי כך שהחלונית עוברת ולא משוכפלת.
      expect(combinedTab.rightTab, same(rightTab));
      expect(combinedTab.leftTab, same(leftTab));

      // המתנה מעבר לחלון השחרור הדחוי, שבו הקוד הישן היה הורג את הטאבים.
      await _afterDeferredDispose();
      expect(rightTab.bloc.isClosed, isFalse);
      expect(leftTab.bloc.isClosed, isFalse);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('שכפול כרטיסייה מוצמדת יוצר עותק לא מוצמד (issue #4026)', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final text = _createTextTab('ספר טקסט')..isPinned = true;
      final pdf = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: '/book.pdf'),
        pageNumber: 3,
        isPinned: true,
      );
      final combined = CombinedTab(
        rightTab: _createTextTab('ימין')..isPinned = true,
        leftTab: _createTextTab('שמאל'),
      )..isPinned = true;

      for (final source in [text, pdf, combined]) {
        bloc.add(AddTab(source));
        await bloc.stream.firstWhere((s) => s.tabs.contains(source));
        final count = bloc.state.tabs.length;
        bloc.add(CloneTab(source));
        await bloc.stream.firstWhere((s) => s.tabs.length == count + 1);
        final copy = bloc.state.tabs[bloc.state.tabs.indexOf(source) + 1];
        expect(copy, isNot(same(source)));
        expect(copy.runtimeType, source.runtimeType);
        expect(
          leafPanes(copy).map((pane) => pane.isPinned),
          everyElement(false),
        );
        expect(copy.isPinned, isFalse);
        expect(source.isPinned, isTrue);
      }
      expect(
        (bloc.state.tabs.whereType<PdfBookTab>().last).pageNumber,
        3,
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פירוק תצוגה מפוצלת מחזיר את אותן חלוניות לרשימה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final rightTab = _createTextTab('ספר א', categoryId: 1);
      final leftTab = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(rightTab));
      bloc.add(AddTab(leftTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(CreateCombinedTab(rightTab: rightTab, leftTab: leftTab));
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 1 && s.currentTab is CombinedTab,
      );

      bloc.add(const ExpandCombinedTab(0));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs[0], same(rightTab));
      expect(bloc.state.tabs[1], same(leftTab));

      // שחרור הצומת העוטף היה הורג רקורסיבית את שתי החלוניות ששבו לרשימה.
      await _afterDeferredDispose();
      expect(rightTab.bloc.isClosed, isFalse);
      expect(leftTab.bloc.isClosed, isFalse);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פירוק מחזיר את החלוניות במקום הטאב המפוצל ולא בסופו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final before = _createTextTab('לפני', categoryId: 1);
      final right = _createTextTab('ימין', categoryId: 2);
      final left = _createTextTab('שמאל', categoryId: 3);

      bloc.add(AddTab(before));
      bloc.add(AddTab(CombinedTab(rightTab: right, leftTab: left)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(const ExpandCombinedTab(1));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      expect(bloc.state.tabs, [same(before), same(right), same(left)]);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc open or focus', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('ממקד טאב טקסט קיים כשאותו ספר פתוח באותה כותרת', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final firstTab = _createTextTab('ספר א', index: 0, categoryId: 1)
        ..currentTitle.value = 'פרק א';
      final secondTab = _createTextTab('ספר ב', index: 0, categoryId: 2);

      bloc.add(AddTab(firstTab));
      bloc.add(AddTab(secondTab));
      // After both AddTabs: tabs=[first,second], currentTabIndex=1
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final targetTab = _createTextTab('ספר א', index: 12, categoryId: 1);
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר א, פרק א'));
      // Focuses firstTab at index 0 — currentTabIndex changes from 1 to 0
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פוקוס על טאב טקסט קיים מעביר אליו את החיפוש ותוספותיו', () async {
      // פתיחת תוצאה מהחיפוש הגלובלי בספר שכבר פתוח: בלי ההעברה הטאב הנכנס
      // עובר dispose והשאילתה נעלמת — החלונית מציגה "אין תוצאות".
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc(loaded: true);
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: recorder,
      )..currentTitle.value = 'פרק א';

      // טאב שני כדי שהמיקוד יזוז מ-1 ל-0 ויספק סימן סיום להמתנה.
      bloc.add(AddTab(existingTab));
      bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      const policy = SearchMatchPolicy(
        proximityScope: SearchScope.sameSection,
        wordMatchMode: WordMatchMode.atLeast,
        wordMatchCount: 3,
      );
      final targetTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 12,
        searchText: 'תדע זרעך',
        searchOrigin: InBookSearchOrigin.globalResult,
        searchOptions: const {
          'תדע_0': {'ראשי תיבות': true},
        },
        alternativeWords: const {
          0: ['ידע'],
        },
        spacingValues: const {'0-1': '2'},
        searchMode: SearchMode.advanced,
        searchDistance: 3,
        matchPolicy: policy,
      );

      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר א, פרק א'));
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      final searchEvents = recorder.received.whereType<UpdateSearchText>();
      expect(searchEvents, hasLength(1));
      final searchEvent = searchEvents.single;
      expect(searchEvent.text, 'תדע זרעך');
      expect(searchEvent.searchOrigin, InBookSearchOrigin.globalResult);
      expect(searchEvent.searchMode, SearchMode.advanced);
      expect(searchEvent.searchDistance, 3);
      expect(searchEvent.matchPolicy, policy);
      expect(searchEvent.searchOptions, targetTab.searchOptions);
      expect(searchEvent.alternativeWords, targetTab.alternativeWords);
      expect(searchEvent.spacingValues, targetTab.spacingValues);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    for (final split in [false, true]) {
      test('פתיחת כל המפרשים ממחזרת את המקור (פיצול: $split)', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final recorder = _RecordingTextBookBloc(loaded: !split);
        final book = TextBook(title: 'ספר א', categoryId: 1);
        final existing = TextBookTab(
          book: book,
          index: 0,
          blocOverride: recorder,
        );
        final other = _createTextTab('ספר ב', categoryId: 2);
        final topLevel = split
            ? CombinedTab(rightTab: other, leftTab: existing)
            : existing;
        bloc.add(AddTab(topLevel));
        bloc.add(AddTab(_createTextTab('ספר ג', categoryId: 3)));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        final selection = split ? <String>[] : ['מפרש א', 'מפרש ב'];
        final focused = bloc.stream.firstWhere(
          (s) => identical(s.currentTab, topLevel),
        );
        bloc.add(
          OpenOrFocusTab(
            TextBookTab(
              book: book,
              index: 2,
              linkSelectedLine: 2,
              commentators: selection,
              openCommentaryPane: true,
            ),
            navigateToPositionIfReused: true,
          ),
        );
        await focused;

        expect(bloc.state.tabs, hasLength(2));
        if (split) expect(bloc.state.rawActivePane, same(existing));
        expect(
          recorder.received.whereType<SelectLineWhenVisible>().single.line,
          2,
        );
        expect(
          recorder.received.whereType<UpdateCommentators>().single.commentators,
          selection,
        );
        expect(existing.openCommentaryPane, isTrue);
        existing.commentaryPaneRequest.value = false;
        recorder.received.clear();
        final leave = bloc.stream.firstWhere((s) => s.currentTabIndex == 1);
        bloc.add(const SetCurrentTab(1));
        await leave;
        final returnToSource = bloc.stream.firstWhere(
          (s) => identical(s.currentTab, topLevel),
        );
        bloc.add(
          OpenOrFocusTab(
            TextBookTab(book: book, index: 2, linkSelectedLine: 2),
            navigateToPositionIfReused: true,
          ),
        );
        await returnToSource;
        expect(recorder.received.whereType<UpdateCommentators>(), isEmpty);
        expect(existing.openCommentaryPane, isFalse);
        expect(existing.commentators, selection);
        await _closeBlocAndAllowDeferredDispose(bloc);
      });
    }

    for (final (name, line) in [('בחירה', 12), ('ביטול בחירה ממתינה', null)]) {
      test('ניווט בטאב פתוח מעביר $name', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final recorder = _RecordingTextBookBloc(loaded: true);
        final existingTab = TextBookTab(
          book: TextBook(title: 'ספר א', categoryId: 1),
          index: 0,
          blocOverride: recorder,
        );

        bloc.add(AddTab(existingTab));
        bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        bloc.add(
          OpenOrFocusTab(
            TextBookTab(
              book: TextBook(title: 'ספר א', categoryId: 1),
              index: 12,
              linkSelectedLine: line,
            ),
            navigateToPositionIfReused: true,
          ),
        );
        await bloc.stream.firstWhere(
          (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
        );

        expect(
          recorder.received.whereType<SelectLineWhenVisible>().map(
            (e) => e.line,
          ),
          [line],
        );

        await _closeBlocAndAllowDeferredDispose(bloc);
      });
    }

    test('פתיחה חוזרת של יעד בבלי בוחרת את השורה בטאב טקסט חלופי', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc(loaded: true);
      final book = TextBook(title: 'ברכות', categoryId: 1);
      const key = 'talmud-bavli-pdf:berakhot.pdf|0';
      final existing = TextBookTab(
        book: book,
        index: 40,
        dedupeKey: key,
        blocOverride: recorder,
      );
      bloc.add(AddTab(existing));
      bloc.add(AddTab(_createTextTab('ספר ב', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final fallback = TextBookTab(
        book: book,
        index: 0,
        dedupeKey: key,
        linkSelectedLine: 0,
      );
      bloc.add(
        OpenOrFocusTab(
          ResolvingTab(
            fallbackTab: fallback,
            dedupeKey: key,
            resolve: () async => throw StateError('Unexpected resolution'),
          ),
        ),
      );
      await bloc.stream.firstWhere((s) => identical(s.currentTab, existing));

      expect(existing.index, 0);
      expect(
        recorder.received.whereType<SelectLineWhenVisible>().single.line,
        0,
      );
      expect(bloc.state.tabs, hasLength(2));
      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סימניה בטאב פתוח מבקשת הדגשה רק אחרי שפורסם יעד הגלילה, '
        'וההדגשה ממתינה להופעת השורה (issue #4455)', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc(loaded: true);
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: recorder,
      );
      ReadingPosition? positionAtRequest;
      recorder.onAdd = (event) {
        if (event is HighlightLineWhenVisible) {
          positionAtRequest = existingTab.lines.position.value;
        }
      };

      bloc.add(AddTab(existingTab));
      bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(
        OpenOrFocusTab(
          TextBookTab(
            book: TextBook(title: 'ספר א', categoryId: 1),
            index: 12,
          )..highlightLineWhenVisible(12),
          navigateToPositionIfReused: true,
        ),
      );
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      expect(
        recorder.received.whereType<HighlightLineWhenVisible>().map(
          (e) => e.line,
        ),
        [12],
      );
      expect(recorder.received.whereType<HighlightLine>(), isEmpty);
      expect(
        recorder.received
            .whereType<HighlightLineWhenVisible>()
            .single
            .navigationEpoch,
        existingTab.lines.navigationEpoch.value,
      );
      expect(positionAtRequest?.isTarget, isTrue);
      expect(positionAtRequest?.topLine, 12);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('טאב טקסט שטרם נטען מקבל את החיפוש רק כשהוא מגיע ל-Loaded', () async {
      // טאב ששוחזר ולא נצפה עדיין נשאר ב-TextBookInitial, ושם UpdateSearchText
      // נזרק בשקט — כל התצורה הייתה נעלמת.
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc();
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: recorder,
      )..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final targetTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 12,
        searchText: 'תדע זרעך',
        searchDistance: 3,
      );

      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר א, פרק א'));
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      expect(
        recorder.received.whereType<UpdateSearchText>(),
        isEmpty,
        reason: 'ב-Initial העברת החיפוש חייבת להמתין, לא להישלח לריק',
      );

      recorder.emitLoadedForTesting();
      await Future<void>.delayed(Duration.zero);

      final searchEvents = recorder.received.whereType<UpdateSearchText>();
      expect(searchEvents, hasLength(1));
      expect(searchEvents.single.text, 'תדע זרעך');
      expect(searchEvents.single.searchDistance, 3);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פוקוס על טאב קיים בלי חיפוש אינו משדר UpdateSearchText', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc();
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: recorder,
      )..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(
        OpenOrFocusTab(
          _createTextTab('ספר א', index: 12, categoryId: 1),
          targetTitle: 'ספר א, פרק א',
        ),
      );
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      expect(recorder.received.whereType<UpdateSearchText>(), isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פותח טאב חדש כשאותו ספר נפתח בכותרת אחרת', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
        ..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = _createTextTab('ספר א', index: 25, categoryId: 1);
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'פרק ב'));
      // No existing tab matches 'פרק ב' — a new tab is added
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('שליפת TOC תקועה אינה חוסמת את פתיחת הספר (issue #853)', () async {
      final previousTimeout = TabsBloc.locationTitleResolveTimeout;
      TabsBloc.locationTitleResolveTimeout = const Duration(milliseconds: 50);
      addTearDown(
        () => TabsBloc.locationTitleResolveTimeout = previousTimeout,
      );

      final bloc = _newBloc(_FakeTabsRepository());
      bloc.add(AddTab(_createTextTab('ספר תקוע', index: 9, categoryId: 1)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      final tab = TextBookTab(
        book: _HangingTocBook(title: 'ספר תקוע', categoryId: 1),
        index: 3,
      );

      // בלי targetTitle וללא currentTitle — הרזולוציה נופלת לשליפת ה-TOC,
      // שכאן לעולם אינה מסתיימת; בלי תקרת-הזמן הטאב לא היה נפתח לעולם.
      bloc.add(OpenOrFocusTab(tab));
      await bloc.stream
          .firstWhere((s) => s.tabs.length == 2)
          .timeout(const Duration(seconds: 5));

      expect(bloc.state.tabs.last, same(tab));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פתיחת ספר שאינו פתוח בטאב אינה טוענת את תוכן העניינים', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      bloc.add(AddTab(_createTextTab('ספר אחר', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final book = _CountingTocBook(title: 'ספר חדש', categoryId: 1);
      bloc.add(OpenOrFocusTab(TextBookTab(book: book, index: 0)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // הקורא טוען את תוכן העניינים בעצמו; כאן הוא נדרש רק מול אותו ספר.
      expect(book.tocLoads, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ספר שפתוח בטאב מושווה לפי הכותרת מתוכן העניינים', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final toc = [TocEntry(text: 'פרק א', index: 0, level: 1)];
      bloc.add(
        AddTab(
          TextBookTab(
            book: _CountingTocBook(title: 'ספר א', categoryId: 1, toc: toc),
            index: 0,
          ),
        ),
      );
      bloc.add(AddTab(_createTextTab('ספר ב', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final book = _CountingTocBook(title: 'ספר א', categoryId: 1, toc: toc);
      bloc.add(OpenOrFocusTab(TextBookTab(book: book, index: 0)));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      expect(bloc.state.tabs, hasLength(2));
      expect(book.tocLoads, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'navigateToPositionIfReused ממקד טאב קיים של אותו ספר גם בכותרת אחרת',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
          ..currentTitle.value = 'פרק א';

        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        final targetTab = _createTextTab('ספר א', index: 25, categoryId: 1);
        bloc.add(
          OpenOrFocusTab(
            targetTab,
            targetTitle: 'פרק ב',
            navigateToPositionIfReused: true,
          ),
        );
        // עם הדגל, ההתאמה לפי זהות הספר בלבד — הטאב הקיים ממוקד ומנווט,
        // לא נפתח טאב חדש. הטאב כבר פעיל באינדקס 0 ולכן אין emission חדש.
        await pumpEventQueue();

        expect(bloc.state.tabs, hasLength(1));
        expect(bloc.state.currentTabIndex, 0);
        // הניווט בשורות מקור: הקורא טרם הוצג, ולכן היעד ממתין לחיבורו.
        expect(existingTab.index, 25);
        expect(existingTab.lines.hasPendingTarget, isTrue);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test(
      'איתור למקום אחר בספר פתוח פותח טאב חדש ומשאיר את הקיים במקומו (#6798)',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
          ..currentTitle.value = 'דף ג.';
        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(
          OpenOrFocusTab(
            _createTextTab('ספר א', index: 25, categoryId: 1),
            targetTitle: 'דף כח.',
            navigateToPositionIfReused: true,
            reuseOnlyAtSameLocation: true,
          ),
        );
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        expect(bloc.state.currentTabIndex, 1);
        expect(existingTab.index, 0);
        expect(existingTab.lines.hasPendingTarget, isFalse);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test(
      'איתור לאותה כותרת עובר לטאב הקיים וגולל ליעד (#2587, #6798)',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
          ..currentTitle.value = 'סימן א';
        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(
          OpenOrFocusTab(
            _createTextTab('ספר א', index: 12, categoryId: 1),
            targetTitle: 'סימן א',
            navigateToPositionIfReused: true,
            reuseOnlyAtSameLocation: true,
          ),
        );
        await pumpEventQueue();

        expect(bloc.state.tabs, hasLength(1));
        expect(existingTab.index, 12);
        expect(existingTab.lines.hasPendingTarget, isTrue);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    // #5748: כמה סעיפים בשורה אחת — הטאב הקיים מגיע לסמן שבתוך השורה.
    test('טאב קיים מנווט למקום בתוך שורת היעד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: _RecordingTextBookBloc(
          loaded: true,
          content: const ['', '[סעיף א] אלף בית [סעיף ו] גימל'],
        ),
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(
        OpenOrFocusTab(
          TextBookTab(
            book: TextBook(title: 'ספר א', categoryId: 1),
            index: 1,
            markerReference: 'ספר א סימן שח סעיף ו',
          ),
          navigateToPositionIfReused: true,
        ),
      );
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      final anchor = existingTab.lines.captureAnchor()!;
      expect(anchor.line, 1);
      expect(anchor.intraLineFraction, greaterThan(0.4));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פתיחת תוצאת חיפוש בטאב קיים גוללת להתאמה המלאה', () async {
      if (!await tryInitSearchEngine()) {
        markTestSkipped(searchEngineSkipReason);
        return;
      }
      const query = 'אלף בית גימל';
      const line = 'פתיחה בית גימל תוכן נוסף אלף בית גימל סוף';
      final bloc = _newBloc(_FakeTabsRepository());
      addTearDown(() => _closeBlocAndAllowDeferredDispose(bloc));
      final book = TextBook(title: 'ספר א', categoryId: 1);
      final existingTab = TextBookTab(
        book: book,
        index: 0,
        blocOverride: _RecordingTextBookBloc(
          loaded: true,
          content: const ['', line],
        ),
      )..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      bloc.add(
        OpenOrFocusTab(
          TextBookTab(
            book: book,
            index: 1,
            searchText: query,
            searchOrigin: InBookSearchOrigin.globalResult,
            initialSearchResultLines: const {1},
            searchMode: SearchMode.advanced,
            matchPolicy: const SearchMatchPolicy(
              proximityScope: SearchScope.sameParagraph,
            ),
          ),
          targetTitle: 'ספר א, פרק א',
        ),
      );
      await pumpEventQueue();

      expect(bloc.state.tabs, [existingTab]);
      final anchor = existingTab.lines.captureAnchor()!;
      expect(anchor.line, 1);
      expect(anchor.intraLineFraction, line.indexOf(query) / line.length);
    });

    // #2587: סעיף בשו"ע אינו בתוכן העניינים, ולכן כותרת הטאב זהה לכותרת היעד.
    group('טאב פתוח באותה כותרת עם יעד בשורה אחרת', () {
      Future<(TabsBloc, TextBookTab)> openAndRetarget({
        required bool navigateToPositionIfReused,
      }) async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
          ..currentTitle.value = 'סימן א';

        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(
          OpenOrFocusTab(
            _createTextTab('ספר א', index: 12, categoryId: 1),
            targetTitle: 'סימן א',
            navigateToPositionIfReused: navigateToPositionIfReused,
          ),
        );
        await pumpEventQueue();
        return (bloc, existingTab);
      }

      test('עם navigateToPositionIfReused הטאב הקיים מנווט ליעד', () async {
        final (bloc, existingTab) = await openAndRetarget(
          navigateToPositionIfReused: true,
        );

        expect(bloc.state.tabs, hasLength(1));
        expect(bloc.state.currentTabIndex, 0);
        expect(existingTab.index, 12);
        expect(existingTab.lines.hasPendingTarget, isTrue);

        await _closeBlocAndAllowDeferredDispose(bloc);
      });

      test('עמוד צורת הדף שביעד עובר לטאב הקיים', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1);
        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(
          OpenOrFocusTab(
            TextBookTab(
              book: TextBook(title: 'ספר א', categoryId: 1),
              index: 12,
              initialReadingAnchor: const ReadingAnchor(
                line: 12,
                intraLineFraction: 0.7,
                alignment: 0.3,
                viewHint: 'page-3',
              ),
            ),
            navigateToPositionIfReused: true,
          ),
        );
        await pumpEventQueue();

        expect(existingTab.lines.captureAnchor()?.viewHint, 'page-3');
        expect(existingTab.lines.captureAnchor()?.intraLineFraction, 0.7);
        expect(existingTab.lines.captureAnchor()?.alignment, 0.3);
        await _closeBlocAndAllowDeferredDispose(bloc);
      });

      test('בלי הדגל הטאב הקיים רק ממוקד ונשאר במקומו', () async {
        final (bloc, existingTab) = await openAndRetarget(
          navigateToPositionIfReused: false,
        );

        expect(bloc.state.tabs, hasLength(1));
        expect(existingTab.index, 0);
        expect(existingTab.lines.hasPendingTarget, isFalse);

        await _closeBlocAndAllowDeferredDispose(bloc);
      });
    });

    for (final split in [false, true]) {
      test('פתיחת הערת טקסט מכוונת רק לקורא שנבחר (split=$split)', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final recorder = _RecordingTextBookBloc(loaded: true);
        final book = TextBook(title: 'ספר א', categoryId: 1);
        final existing = TextBookTab(
          book: book,
          index: 0,
          blocOverride: recorder,
          commentaryPaneOpen: false,
        )..currentTitle.value = 'ספר א, פרק א';
        final other = _createTextTab('ספר ב', categoryId: 2)
          ..commentaryPaneOpen = false;
        final top = split
            ? CombinedTab(rightTab: other, leftTab: existing)
            : existing;
        final previouslyActive = _createTextTab('ספר ג', categoryId: 3)
          ..commentaryPaneOpen = false;
        bloc.add(AddTab(top));
        bloc.add(AddTab(previouslyActive));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        final incoming = TextBookTab(book: book, index: 2, linkSelectedLine: 2)
          ..highlightLineWhenVisible(2)
          ..requestPersonalNotesPane();
        final focused = bloc.stream.firstWhere(
          (s) => identical(s.activePane, existing),
        );
        bloc.add(OpenOrFocusTab(incoming, targetTitle: 'ספר א, פרק א'));
        await focused;

        expect(bloc.state.tabs, hasLength(2));
        expect(existing.index, 2);
        expect(
          recorder.received.whereType<SelectLineWhenVisible>().single.line,
          2,
        );
        expect(
          recorder.received.whereType<HighlightLineWhenVisible>().single.line,
          2,
        );
        expect(existing.takePersonalNotesPaneRequest(), isTrue);
        expect(existing.takePersonalNotesPaneRequest(), isFalse);
        expect(other.personalNotesPaneRequest.value, isFalse);
        expect(other.commentaryPaneOpen, isFalse);
        expect(previouslyActive.personalNotesPaneRequest.value, isFalse);
        expect(previouslyActive.commentaryPaneOpen, isFalse);

        final newTab = _createTextTab('ספר ד', categoryId: 4)
          ..requestPersonalNotesPane();
        final added = bloc.stream.firstWhere(
          (s) => identical(s.activePane, newTab),
        );
        bloc.add(OpenOrFocusTab(newTab));
        await added;
        expect(newTab.takePersonalNotesPaneRequest(), isTrue);
        expect(existing.personalNotesPaneRequest.value, isFalse);

        if (!split) other.dispose();
        await _closeBlocAndAllowDeferredDispose(bloc);
      });

      for (final hasLayout in [false, true]) {
        test('קפיצה ל-PDF קיים (layout=$hasLayout, split=$split)', () async {
          final bloc = _newBloc(_FakeTabsRepository());
          final controller = _JumpController(hasLayout: hasLayout);
          final existing = PdfBookTab(
            book: PdfBook(id: 42, title: 'מסמך PDF', path: 'jump.pdf'),
            pageNumber: 3,
          )..pdfViewerController = controller;
          final OpenedTab top = split
              ? CombinedTab(
                  rightTab: existing,
                  leftTab: _createTextTab('ספר נוסף', categoryId: 2),
                )
              : existing;
          bloc.add(AddTab(top));
          await bloc.stream.firstWhere((s) => s.tabs.length == 1);
          final incoming = PdfBookTab(
            book: PdfBook(id: 42, title: 'מסמך PDF', path: 'jump.pdf'),
            pageNumber: 12,
          );
          bloc.add(OpenOrFocusTab(incoming, navigateToPositionIfReused: true));
          await pumpEventQueue();

          expect(existing.pageNumber, 12);
          expect(controller.jumps, hasLayout ? [12] : isEmpty);
          expect(existing.takePendingPageJump(), hasLayout ? isNull : 12);
          expect(existing.takePendingPageJump(), isNull);
          await _closeBlocAndAllowDeferredDispose(bloc);
        });
      }

      test('נקודת הערה ממתינה בקורא PDF קיים (split=$split)', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existing = PdfBookTab(
          book: PdfBook(id: 42, title: 'מסמך PDF', path: 'points.pdf'),
          pageNumber: 3,
        );
        final OpenedTab top = split
            ? CombinedTab(
                rightTab: existing,
                leftTab: _createTextTab('ספר נוסף', categoryId: 2),
              )
            : existing;
        bloc.add(AddTab(top));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);
        const anchor = PdfNoteAnchor(pageNumber: 12, x: .2, y: .9);
        final incoming = PdfBookTab(
          book: PdfBook(id: 42, title: 'מסמך PDF', path: 'points.pdf'),
          pageNumber: anchor.pageNumber,
        )..requestPersonalNoteNavigation(anchor);
        bloc.add(OpenOrFocusTab(incoming, navigateToPositionIfReused: true));
        await pumpEventQueue();

        expect(bloc.state.tabs, hasLength(1));
        expect(existing.takePersonalNoteNavigationRequest(), anchor);
        expect(existing.takePersonalNoteNavigationRequest(), isNull);
        await _closeBlocAndAllowDeferredDispose(bloc);
      });

      test(
        'תוצאה גלובלית מעבירה בקשת מירכוז ל-PDF קיים (split=$split)',
        () async {
          final bloc = _newBloc(_FakeTabsRepository());
          final existing = PdfBookTab(
            book: PdfBook(id: 42, title: 'ספר PDF', path: 'a.pdf'),
            pageNumber: 3,
          )..currentTitle.value = 'שער ראשון';
          final OpenedTab top = split
              ? CombinedTab(
                  rightTab: existing,
                  leftTab: _createTextTab('ספר נוסף', categoryId: 2),
                )
              : existing;
          bloc.add(AddTab(top));
          await bloc.stream.firstWhere((s) => s.tabs.length == 1);
          final incoming = PdfBookTab(
            book: PdfBook(id: 42, title: 'ספר PDF', path: 'a.pdf'),
            pageNumber: 3,
            searchText: 'ממון תובעין',
            searchOrigin: InBookSearchOrigin.globalResult,
            centerSearchMatchPage: 3,
          );
          bloc.add(OpenOrFocusTab(incoming, targetTitle: 'ספר PDF, שער ראשון'));
          await pumpEventQueue();
          expect(bloc.state.tabs, hasLength(1));
          expect(
            existing.incomingSearchConfiguration.value?.searchText,
            'ממון תובעין',
          );
          expect(existing.takeCenterSearchMatchPage(), 3);
          expect(existing.takeCenterSearchMatchPage(), isNull);
          await _closeBlocAndAllowDeferredDispose(bloc);
        },
      );
    }

    test('ממקד טאב PDF קיים לפי כותרת גם אם העמוד שונה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 10,
      )..currentTitle.value = 'שער ראשון';

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 14,
      );
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר PDF, שער ראשון'));
      // Tab is already active at index 0 — state.currentTabIndex stays 0, no new emission.
      // pumpEventQueue drains all microtasks to guarantee the handler has completed.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ממקד CombinedTab כשאחת החלוניות תואמת', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final combinedTab = CombinedTab(
        rightTab: _createTextTab('ספר ימין', index: 0, categoryId: 1)
          ..currentTitle.value = 'פרק א',
        leftTab: _createTextTab('ספר שמאל', index: 0, categoryId: 2)
          ..currentTitle.value = 'פרק ג',
      );

      bloc.add(AddTab(combinedTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = _createTextTab('ספר שמאל', index: 99, categoryId: 2);
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר שמאל, פרק ג'));
      // CombinedTab is already active at index 0 — no state change.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);
      expect(bloc.state.currentTab, same(combinedTab));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פתיחה חוזרת של ספר טקסט בחלונית השנייה ממקדת אותה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final targetPane = _createTextTab('ספר שמאל', index: 0, categoryId: 2)
        ..currentTitle.value = 'פרק ג';
      final combinedTab = CombinedTab(
        rightTab: _createTextTab('ספר ימין', index: 0, categoryId: 1)
          ..currentTitle.value = 'פרק א',
        leftTab: targetPane,
      );

      bloc.add(AddTab(combinedTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(
        OpenOrFocusTab(
          _createTextTab('ספר שמאל', index: 99, categoryId: 2),
          targetTitle: 'ספר שמאל, פרק ג',
        ),
      );
      await bloc.stream.firstWhere(
        (state) => identical(state.activePane, targetPane),
      );

      expect(bloc.state.currentTab, same(combinedTab));
      expect(bloc.state.activePane, same(targetPane));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ניווט לספר PDF בחלונית השנייה ממקד ומעדכן אותה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final targetPane = PdfBookTab(
        book: PdfBook(title: 'ספר PDF שמאל', path: 'left.pdf'),
        pageNumber: 10,
      );
      final history = targetPane.navigationHistory;
      const before = PdfReadingLocation(
        pageNumber: 10,
        pageOffset: Offset.zero,
        zoom: 1,
      );
      const later = PdfReadingLocation(
        pageNumber: 12,
        pageOffset: Offset.zero,
        zoom: 1,
      );
      history.remember(before);
      expect(history.takePrevious(later), before);
      expect(history.next, later);
      var historyChanges = 0;
      history.addListener(() => historyChanges++);
      final combinedTab = CombinedTab(
        rightTab: PdfBookTab(
          book: PdfBook(title: 'ספר PDF ימין', path: 'right.pdf'),
          pageNumber: 1,
        ),
        leftTab: targetPane,
      );

      bloc.add(AddTab(combinedTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(
        OpenOrFocusTab(
          PdfBookTab(
            book: PdfBook(title: 'ספר PDF שמאל', path: 'left.pdf'),
            pageNumber: 25,
          ),
          navigateToPositionIfReused: true,
        ),
      );
      await bloc.stream.firstWhere(
        (state) => identical(state.activePane, targetPane),
      );

      expect(bloc.state.currentTab, same(combinedTab));
      expect(bloc.state.activePane, same(targetPane));
      expect(targetPane.pageNumber, 25);
      expect(history.canGoForward, isFalse);
      expect(historyChanges, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ממקד טאב טקסט קיים גם בלי targetTitle לפי אינדקס', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = _createTextTab('ספר א', index: 12, categoryId: 1);

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = _createTextTab('ספר א', index: 12, categoryId: 1);
      bloc.add(OpenOrFocusTab(targetTab));
      // Tab is already active at index 0 — no state change.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('לא ממקד ספר טקסט אחר כשיש רק התאמת כותרת ללא מזהה יציב', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר זהה', categoryId: 1),
        index: 12,
      )..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = TextBookTab(
        book: TextBook(title: 'ספר זהה'),
        index: 12,
      );
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר זהה, פרק א'));
      // No stable identity match — a new tab is added
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('לא ממקד ספר אחר רק כי הוא באותה קטגוריה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(
          id: 101,
          title: 'משנה ברכות',
          categoryId: 7,
        ),
        index: 0,
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = TextBookTab(
        book: TextBook(
          id: 102,
          title: 'משנה פאה',
          categoryId: 7,
        ),
        index: 0,
      );
      bloc.add(OpenOrFocusTab(targetTab));
      // Different book IDs — a new tab is added
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ספר אישי עם id של ספר רשמי נפתח בטאב נפרד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(id: 101, title: 'משנה ברכות', categoryId: 7),
        index: 0,
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = TextBookTab(
        book: TextBook(
          id: 101,
          title: 'משנה ברכות',
          categoryId: 7,
          source: BookSource.user,
        ),
        index: 0,
      );
      bloc.add(OpenOrFocusTab(targetTab, navigateToPositionIfReused: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ספר אישי שכבר פתוח ממוקד ולא נפתח שוב', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      TextBookTab userTab() => TextBookTab(
        book: TextBook(id: 101, title: 'משנה ברכות', source: BookSource.user),
        index: 0,
      );

      bloc.add(AddTab(userTab()));
      bloc.add(AddTab(_createTextTab('ספר אחר', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(OpenOrFocusTab(userTab(), navigateToPositionIfReused: true));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      expect(bloc.state.tabs, hasLength(2));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ממקד טאב PDF קיים גם כשהכותרת עוד לא נטענה לפי מספר עמוד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 10,
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 10,
      );
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר PDF, שער ראשון'));
      // Tab already active at index 0 — no state change.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ממקד טאב חיפוש קיים לפי dedupeKey גם בלי מזהה ספר יציב', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר זהה'),
        index: 12,
        dedupeKey: 'search:text|ספר זהה|ספר זהה, פרק א|12',
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = TextBookTab(
        book: TextBook(title: 'ספר זהה'),
        index: 12,
        dedupeKey: 'search:text|ספר זהה|ספר זהה, פרק א|12',
      );
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר זהה, פרק א'));
      // dedupeKey matches, tab already active at index 0 — no state change.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc — איחוד שמירות בפתיחה מרובה', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('פתיחת עשרות טאבים ברצף אינה כותבת לדיסק בכל פתיחה', () async {
      // הכתיבה מושהית כמו כתיבה אמיתית לדיסק; בלי ההשהיה הכתיבה מסתיימת בין
      // אירוע לאירוע ואין מה לאחד.
      final repository = _CountingTabsRepository(
        writeDelay: const Duration(milliseconds: 5),
      );
      final bloc = _newBloc(repository);

      const tabCount = 60;
      for (var i = 0; i < tabCount; i++) {
        bloc.add(AddTab(_createTextTab('ספר $i', categoryId: i + 1)));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == tabCount);
      await bloc.close();

      // כל שמירה מקודדת את כל הטאבים; בלי האיחוד זו הייתה כתיבה לכל פתיחה.
      expect(repository.saveCount, lessThan(5));
      expect(repository.lastSavedTabCount, tabCount);

      await _afterDeferredDispose();
    });

    test('סגירת ה-bloc ממתינה לכתיבת המצב האחרון', () async {
      final repository = _CountingTabsRepository();
      final bloc = _newBloc(repository);

      bloc.add(AddTab(_createTextTab('ספר א', categoryId: 1)));
      bloc.add(AddTab(_createTextTab('ספר ב', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      await bloc.close();

      expect(repository.lastSavedTabCount, 2);

      await _afterDeferredDispose();
    });
  });

  group('TabsBloc insert position', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test(
      'AddTab בברירת מחדל מוסיף לסוף הרשימה גם כשהטאב הנוכחי באמצע',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final second = _createTextTab('ספר ב', categoryId: 2);
        final third = _createTextTab('ספר ג', categoryId: 3);

        bloc.add(AddTab(first));
        bloc.add(AddTab(second));
        bloc.add(AddTab(third));
        await bloc.stream.firstWhere((s) => s.tabs.length == 3);

        // ממקדים את הטאב באמצע (ספר ב) כדי לדמות "פתיחה מהאמצע"
        bloc.add(const SetCurrentTab(1));
        await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

        final libraryTab = _createTextTab('ספר ספרייה', categoryId: 4);
        bloc.add(AddTab(libraryTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 4);

        // ברירת המחדל היא הוספה לסוף הרשימה, לא סמוך לטאב הנוכחי.
        // זה מונע את הבאג שבו פתיחה מהספרייה אחרי פתיחה מהאמצע נדחפת לאמצע.
        expect(bloc.state.tabs.last.title, 'ספר ספרייה');
        expect(bloc.state.currentTabIndex, 3);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('AddTab עם insertAdjacent: true מכניס סמוך לטאב הנוכחי', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(const SetCurrentTab(1));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

      final commentator = _createTextTab('מפרש', categoryId: 5);
      bloc.add(AddTab(commentator, insertAdjacent: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 4);

      // cross-reference מתוך ספר פתוח נכנס סמוך לטאב הנוכחי (אינדקס 2)
      // ולא לסוף הרשימה.
      expect(bloc.state.tabs[2].title, 'מפרש');
      expect(bloc.state.currentTabIndex, 2);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'OpenOrFocusTab מעביר את insertAdjacent ל-AddTab כשהטאב חדש',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final second = _createTextTab('ספר ב', categoryId: 2);
        final third = _createTextTab('ספר ג', categoryId: 3);

        bloc.add(AddTab(first));
        bloc.add(AddTab(second));
        bloc.add(AddTab(third));
        await bloc.stream.firstWhere((s) => s.tabs.length == 3);

        bloc.add(const SetCurrentTab(1));
        await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

        // בלי insertAdjacent — ברירת מחדל = הוספה בסוף
        final fromLibrary = _createTextTab('ספר ד', categoryId: 4);
        bloc.add(OpenOrFocusTab(fromLibrary));
        await bloc.stream.firstWhere((s) => s.tabs.length == 4);
        expect(bloc.state.tabs.last.title, 'ספר ד');
        expect(bloc.state.currentTabIndex, 3);

        // עם insertAdjacent: true — סמוך לטאב הנוכחי
        bloc.add(const SetCurrentTab(1));
        await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

        final crossRef = _createTextTab('מפרש ה', categoryId: 5);
        bloc.add(OpenOrFocusTab(crossRef, insertAdjacent: true));
        await bloc.stream.firstWhere((s) => s.tabs.length == 5);
        expect(bloc.state.tabs[2].title, 'מפרש ה');
        expect(bloc.state.currentTabIndex, 2);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );
  });

  // הגנת רגרסיה על הסיור המודרך: בעבר שלב "איתור מהיר" והקריאה סגרו את כל טאבי
  // הטקסט הפתוחים לפני פתיחת "בראשית" (כדי למנוע כפילות GlobalKeys). הסגירה
  // הוסרה מ-main_window_screen, והבטיחות מתבססת על כך שפתיחת הספר (ללא
  // insertAdjacent) משמרת את הטאבים הקיימים ומוסיפה את הספר בסוף הרשימה — כך
  // שב-PageView הוא מעובד אחרון וטאבי הטקסט הקיימים משחררים את מפתחות הסיור לפניו.
  group('TabsBloc — פתיחת ספר לסיור משמרת טאבים פתוחים', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test(
      'פתיחת בראשית לסיור לא סוגרת טאבי טקסט פתוחים ומוסיפה אותו בסוף',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final second = _createTextTab('ספר ב', categoryId: 2);

        bloc.add(AddTab(first));
        bloc.add(AddTab(second));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        // כך הסיור פותח את בראשית: openBook → OpenOrFocusTab ללא insertAdjacent.
        final genesis = _createTextTab('בראשית', categoryId: 99);
        bloc.add(OpenOrFocusTab(genesis));
        await bloc.stream.firstWhere((s) => s.tabs.length == 3);

        expect(
          bloc.state.tabs.map((t) => t.title),
          containsAllInOrder(['ספר א', 'ספר ב']),
          reason: 'הטאבים שהמשתמש פתח לפני הסיור חייבים להישמר',
        );
        expect(
          bloc.state.tabs.last.title,
          'בראשית',
          reason:
              'בראשית מתווסף בסוף → מעובד אחרון ב-PageView ולא יוצר '
              'כפילות GlobalKeys',
        );
        expect(bloc.state.currentTabIndex, 2);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('פתיחת בראשית כשהוא כבר פתוח ממקדת אותו בלי לסגור או לשכפל', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final other = _createTextTab('ספר א', categoryId: 1);
      final genesis = _createTextTab('בראשית', index: 0, categoryId: 99);

      bloc.add(AddTab(other));
      bloc.add(AddTab(genesis));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // ממקדים טאב אחר כדי לוודא שהפוקוס אכן חוזר לבראשית הקיים.
      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      // הסיור פותח שוב את בראשית (אותו ספר, אותו אינדקס) → התמקדות בקיים.
      final reopen = _createTextTab('בראשית', index: 0, categoryId: 99);
      bloc.add(OpenOrFocusTab(reopen));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

      expect(
        bloc.state.tabs,
        hasLength(2),
        reason: 'אסור לשכפל את בראשית או לסגור את הטאב האחר',
      );
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc deferred dispose', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('סגירת טאב דוחה את dispose עד אחרי עדכון ה-state', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final searchTab = SearchingTab('חיפוש', 'בדיקה');

      bloc.add(AddTab(searchTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(RemoveTab(searchTab));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      void titleListener() {}
      expect(
        () => searchTab.titleNotifier.addListener(titleListener),
        returnsNormally,
      );
      searchTab.titleNotifier.removeListener(titleListener);

      await _afterDeferredDispose();

      expect(
        () => searchTab.titleNotifier.addListener(() {}),
        throwsA(isA<FlutterError>()),
      );

      await bloc.close();
    });

    test(
      'ReplaceAllTabs לא משחרר את הטאבים הישנים לפני שה-UI מספיק להתנתק',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final oldTab = SearchingTab('חיפוש ישן', 'ישן');
        final newTab = SearchingTab('חיפוש חדש', 'חדש');

        bloc.add(AddTab(oldTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(ReplaceAllTabs([newTab], 0));
        await bloc.stream.firstWhere(
          (s) => s.tabs.length == 1 && identical(s.tabs.first, newTab),
        );

        void titleListener() {}
        expect(
          () => oldTab.titleNotifier.addListener(titleListener),
          returnsNormally,
        );
        oldTab.titleNotifier.removeListener(titleListener);

        await _afterDeferredDispose();

        expect(
          () => oldTab.titleNotifier.addListener(() {}),
          throwsA(isA<FlutterError>()),
        );

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );
  });

  group('TabsBloc remap book paths', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('RemapBookPaths ממפה נתיב PDF פתוח בזיכרון', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final pdf = PdfBookTab(
        book: PdfBook(title: 'ברכות', path: p.join('/lib', 'old', 'ברכות.pdf')),
        pageNumber: 1,
      );

      bloc.add(AddTab(pdf));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final newPath = p.join('/lib', 'new', 'ברכות.pdf');
      bloc.add(RemapBookPaths(p.join('/lib', 'old'), p.join('/lib', 'new')));
      await bloc.stream.firstWhere(
        (s) =>
            s.tabs.isNotEmpty &&
            (s.tabs.first as PdfBookTab).book.path == newPath,
      );

      expect((bloc.state.tabs.first as PdfBookTab).book.path, newPath);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('רענון כותרת משאיר פתיחת טאב שעדיין פותרת יעד', () {
      final repo = _FakeTabsRepository();
      final manager = LibraryProviderManager.instance;
      addTearDown(manager.resetForTesting);
      final resolving = ResolvingTab(
        fallbackTab: _createTextTab('שות באר מרדכי', categoryId: 7),
        resolve: () async => _createTextTab('יעד מקורי', categoryId: 8),
      );
      addTearDown(resolving.dispose);
      final provider = _CatalogProvider();
      final key = BookCompositeKey.create(
        title: 'שו״ת באר מרדכי',
        categoryId: 7,
      );
      manager.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
        bookIds: {key: 7458},
      );

      expect(repo.refreshCatalogTitles([resolving]).single, same(resolving));
    });

    test('רענון כותרת שומר גם טאב שנוסף בזמן הכתיבה', () async {
      final repo = _BlockedFirstSaveRepository();
      final bloc = _newBloc(repo);
      final manager = LibraryProviderManager.instance;
      addTearDown(manager.resetForTesting);
      try {
        final restored = _createTextTab('שות באר מרדכי', categoryId: 7);
        bloc.add(AddTab(restored));
        await repo.firstSaveStarted.future;

        final provider = _CatalogProvider();
        manager.seedMappingsForTesting(
          mapping: {
            BookCompositeKey.create(title: 'שו״ת באר מרדכי', categoryId: 7):
                provider,
          },
          providers: [provider],
          bookIds: {
            BookCompositeKey.create(title: 'שו״ת באר מרדכי', categoryId: 7):
                7458,
          },
        );
        final refreshed = bloc.stream.firstWhere(
          (s) => !identical(s.tabs.single, restored),
        );
        bloc.add(const RefreshCatalogTitles());
        await refreshed;
        final added = bloc.stream.firstWhere((s) => s.tabs.length == 2);
        bloc.add(AddTab(_createTextTab('נוסף במקביל', categoryId: 8)));
        await added;
        repo.releaseFirstSave.complete();
        await pumpEventQueue();

        expect(repo._tabsJson.map((tab) => tab['book']['title']), [
          'שו״ת באר מרדכי',
          'נוסף במקביל',
        ]);
      } finally {
        if (!repo.releaseFirstSave.isCompleted) {
          repo.releaseFirstSave.complete();
        }
        await _closeBlocAndAllowDeferredDispose(bloc);
      }
    });

    test(
      'RefreshCatalogTitles מעדכן טאב ששוחזר לפני בניית הקטלוג (#2766)',
      () async {
        final repo = _FakeTabsRepository();
        final bloc = _newBloc(repo);
        final restored = TextBookTab(
          book: TextBook(title: 'שות באר מרדכי', categoryId: 7),
          index: 3,
        );
        bloc.add(AddTab(restored));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        final provider = _CatalogProvider();
        LibraryProviderManager.instance.seedMappingsForTesting(
          mapping: {
            BookCompositeKey.create(title: 'שו״ת באר מרדכי', categoryId: 7):
                provider,
          },
          providers: [provider],
          bookIds: {
            BookCompositeKey.create(title: 'שו״ת באר מרדכי', categoryId: 7):
                7458,
          },
        );
        addTearDown(LibraryProviderManager.instance.resetForTesting);

        bloc.add(const RefreshCatalogTitles());
        final state = await bloc.stream.firstWhere(
          (s) => !identical(s.tabs.single, restored),
        );
        final refreshed = state.tabs.single as TextBookTab;

        expect(refreshed.book.title, 'שו״ת באר מרדכי');
        expect(refreshed.title, 'שו״ת באר מרדכי');
        expect(refreshed.index, 3);
        bloc.add(const SaveTabs());
        await pumpEventQueue();
        expect(repo._tabsJson.single['book']['title'], 'שו״ת באר מרדכי');

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test(
      'remapBookPathsAwaitable ממתין לסיום המיפוי (זיכרון + שמירה)',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final pdf = PdfBookTab(
          book: PdfBook(
            title: 'ברכות',
            path: p.join('/lib', 'old', 'ברכות.pdf'),
          ),
          pageNumber: 1,
        );

        bloc.add(AddTab(pdf));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        // ה-Future נפתר רק אחרי שה-state כבר עודכן — בלי race.
        await bloc.remapBookPathsAwaitable(
          p.join('/lib', 'old'),
          p.join('/lib', 'new'),
        );

        expect(
          (bloc.state.tabs.first as PdfBookTab).book.path,
          p.join('/lib', 'new', 'ברכות.pdf'),
        );

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('remapBookPathsAwaitable נכשל אם שמירת הטאבים נכשלה', () async {
      final repo = _ThrowingSaveTabsRepository();
      final bloc = _newBloc(repo);
      final pdf = PdfBookTab(
        book: PdfBook(title: 'ברכות', path: p.join('/lib', 'old', 'ברכות.pdf')),
        pageNumber: 1,
      );

      bloc.add(AddTab(pdf));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      repo.armed = true;
      await expectLater(
        bloc.remapBookPathsAwaitable(
          p.join('/lib', 'old'),
          p.join('/lib', 'new'),
        ),
        throwsA(isA<Exception>()),
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemapBookPaths לא משנה state כשאין נתיב תואם', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final pdf = PdfBookTab(
        book: PdfBook(title: 'אחר', path: p.join('/other', 'book.pdf')),
        pageNumber: 1,
      );

      bloc.add(AddTab(pdf));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      final before = bloc.state;

      bloc.add(RemapBookPaths(p.join('/lib', 'old'), p.join('/lib', 'new')));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(identical(bloc.state.tabs.first, pdf), isTrue);
      expect(bloc.state, same(before));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc close active tab focus', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('סגירת הטאב הפעיל באמצע מעבירה לטאב שהוצג לפניו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(const SetCurrentTab(1));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // ספר ג הוצג לפני ספר ב, ולכן הוא שנבחר.
      expect(bloc.state.currentTabIndex, 1);
      expect(bloc.state.tabs[1].title, 'ספר ג');

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סגירת הטאב הפעיל האחרון מעבירה לטאב שלפניו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // ספר ב פעיל ואחרון — אין טאב הבא, נופלים לטאב שלפניו.
      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.currentTabIndex, 0);
      expect(bloc.state.tabs[0].title, 'ספר א');

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סגירת הפעיל חוזרת לטאב שהוצג לפניו ולא לשכן', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      bloc.add(RemoveTab(first));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTab, same(third));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('טאב שנפתח ברקע ולא הוצג אינו נבחר בסגירת הפעיל', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final background = _createTextTab('ספר רקע', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(AddTab(background, insertAdjacent: true, inBackground: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);
      expect(bloc.state.currentTab, same(second));

      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTab, same(first));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('כשאף טאב שנותר לא הוצג, הסגירה עוברת לסמוך', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(ReplaceAllTabs([first, second, third], 1));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTab, same(third));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סגירת קבוצה עם הפעיל חוזרת לטאב שהוצג לאחרונה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);
      final fourth = _createTextTab('ספר ד', categoryId: 4);

      for (final tab in [first, second, third, fourth]) {
        bloc.add(AddTab(tab));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == 4);
      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(const SetCurrentTab(2));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 2);

      bloc.add(RemoveTabs([second, third]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTab, same(first));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc remove multiple tabs', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('RemoveTabs סוגר קבוצה ומשאיר את הטאב הפעיל ששרד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);
      final fourth = _createTextTab('ספר ד', categoryId: 4);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      bloc.add(AddTab(fourth));
      await bloc.stream.firstWhere((s) => s.tabs.length == 4);

      bloc.add(const SetCurrentTab(2));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 2);

      bloc.add(RemoveTabs([first, fourth]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs.map((t) => t.title), ['ספר ב', 'ספר ג']);
      expect(bloc.state.currentTab, same(third));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTabs שכולל את הטאב הפעיל מעביר לטאב הסמוך ששרד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(const SetCurrentTab(1));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

      bloc.add(RemoveTabs([first, second]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.tabs.single.title, 'ספר ג');
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTabs של כל הטאבים מרוקן את הרשימה בלי לקרוס', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTabs([first, second]));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTabs מתעלם מטאבים שכבר אינם ברשימה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final ghost = _createTextTab('רפאים', categoryId: 9);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTabs([second, ghost]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.tabs.single, same(first));
      ghost.dispose();

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('שחזור אחרי RemoveTabs מחזיר את הטאבים שנסגרו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTabs([first, second]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      expect(
        bloc.state.tabs.map((t) => t.title).toList(),
        ['ספר א', 'ספר ב', 'ספר ג'],
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc סדר שחזור אחרי סגירה קבוצתית', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    Future<(TabsBloc, List<TextBookTab>)> openFour() async {
      final bloc = _newBloc(_FakeTabsRepository());
      final tabs = [
        for (final (i, title) in ['א', 'ב', 'ג', 'ד'].indexed)
          _createTextTab(title, categoryId: i + 1),
      ];
      for (final tab in tabs) {
        bloc.add(AddTab(tab));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == 4);
      return (bloc, tabs);
    }

    Future<List<String>> restoreAll(TabsBloc bloc, int count) async {
      for (var i = 0; i < count; i++) {
        final length = bloc.state.tabs.length;
        bloc.add(const RestoreLastClosedTab());
        await bloc.stream.firstWhere((s) => s.tabs.length == length + 1);
      }
      return bloc.state.tabs.map((t) => t.title).toList();
    }

    test('CloseAllTabs ושחזור סדרתי מחזירים את הסדר המקורי', () async {
      final (bloc, _) = await openFour();

      bloc.add(CloseAllTabs());
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      expect(await restoreAll(bloc, 4), ['א', 'ב', 'ג', 'ד']);
      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('CloseOtherTabs ושחזור סדרתי מחזירים את הסדר המקורי', () async {
      final (bloc, tabs) = await openFour();

      bloc.add(CloseOtherTabs(tabs[1]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(await restoreAll(bloc, 3), ['א', 'ב', 'ג', 'ד']);
      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'CloseOtherTabs משאיר כרטיסיות מוצמדות, כמו CloseAllTabs (#4950)',
      () async {
        final (bloc, tabs) = await openFour();
        tabs[0].isPinned = true;

        bloc.add(CloseOtherTabs(tabs[2]));
        await bloc.stream.firstWhere((s) => s.tabs.length < 4);

        expect(bloc.state.tabs.map((t) => t.title), ['א', 'ג']);
        expect(bloc.state.currentTab, same(tabs[2]));
        expect(await restoreAll(bloc, 2), ['א', 'ב', 'ג', 'ד']);
        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('AdoptTab ושחזור סדרתי מחזירים את הסדר המקורי', () async {
      final (bloc, _) = await openFour();

      bloc.add(AdoptTab(_createTextTab('מאומצת', categoryId: 9)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(await restoreAll(bloc, 4), ['א', 'ב', 'ג', 'ד', 'מאומצת']);
      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc tab selection', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    Future<TabsBloc> createBlocWithTabs(List<TextBookTab> tabs) async {
      final bloc = _newBloc(_FakeTabsRepository());
      for (final tab in tabs) {
        bloc.add(AddTab(tab));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == tabs.length);
      return bloc;
    }

    test('ToggleTabSelection ראשון מצרף גם את הכרטיסיה הפעילה', () async {
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);
      final bloc = await createBlocWithTabs([first, second, third]);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      bloc.add(ToggleTabSelection(third));
      await bloc.stream.firstWhere((s) => s.selectedTabs.isNotEmpty);

      expect(bloc.state.selectedTabs, containsAll([first, third]));
      expect(bloc.state.selectedTabs, hasLength(2));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('הסרה שמותירה כרטיסיה בודדת מפרקת את הבחירה', () async {
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final bloc = await createBlocWithTabs([first, second]);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      bloc.add(ToggleTabSelection(second));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      bloc.add(ToggleTabSelection(second));
      await bloc.stream.firstWhere((s) => s.selectedTabs.isEmpty);

      expect(bloc.state.selectedTabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('SelectTabRange בוחר טווח מהכרטיסיה הפעילה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
        _createTextTab('ספר ד', categoryId: 4),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(1));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

      bloc.add(SelectTabRange(tabs[3]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.isNotEmpty);

      expect(bloc.state.selectedTabs, [tabs[1], tabs[2], tabs[3]]);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ClearTabSelection מנקה את הבחירה', () async {
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final bloc = await createBlocWithTabs([first, second]);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(second));
      await bloc.stream.firstWhere((s) => s.selectedTabs.isNotEmpty);

      bloc.add(const ClearTabSelection());
      await bloc.stream.firstWhere((s) => s.selectedTabs.isEmpty);

      expect(bloc.state.selectedTabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('CloseCurrentTab סוגר את כל הקבוצה כשהפעילה נבחרה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      bloc.add(ToggleTabSelection(tabs[1]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      // Ctrl+W: הכרטיסיה הפעילה בבחירה — הקיצור סוגר את כל הקבוצה.
      bloc.add(const CloseCurrentTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.tabs.single.title, 'ספר ג');
      expect(bloc.state.selectedTabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('CloseCurrentTab סוגר רק את הפעילה כשאינה חלק מהבחירה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(tabs[1]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      // מעבר לכרטיסיה שמחוץ לבחירה — הקיצור סוגר רק אותה.
      bloc.add(const SetCurrentTab(2));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 2);

      bloc.add(const CloseCurrentTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs.map((t) => t.title), ['ספר א', 'ספר ב']);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTab שמותיר נבחרת יחידה מפרק את הבחירה כולה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(tabs[1]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      // "העבר לחלון חדש" שולח RemoveTab; הנבחרת שנותרה לבדה אינה קבוצה.
      bloc.add(RemoveTab(tabs[1]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.selectedTabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ReplaceTab מנרמל את הבחירה מול הטאב המוחלף', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(tabs[1]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      final replacement = _createTextTab('ספר ב מעודכן', categoryId: 2);
      bloc.add(ReplaceTab(oldTab: tabs[1], newTab: replacement));
      await bloc.stream.firstWhere((s) => identical(s.tabs[1], replacement));

      expect(
        bloc.state.selectedTabs,
        isEmpty,
        reason: 'המוחלף יצא מהבחירה והקבוצה שנותרה בת אחת מתפרקת',
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('CreateCombinedTab מנרמל בחירה שכללה את הטאבים שאוחדו', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(SelectTabRange(tabs[2]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 3);

      bloc.add(CreateCombinedTab(rightTab: tabs[0], leftTab: tabs[1]));
      await bloc.stream.firstWhere((s) => s.currentTab is CombinedTab);

      expect(
        bloc.state.selectedTabs,
        isEmpty,
        reason: 'שני הטאבים שאוחדו הוחלפו ב-CombinedTab; נותרה אחת — מתפרקת',
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTab מנקה את הכרטיסיה שנסגרה מהבחירה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(SelectTabRange(tabs[2]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 3);

      bloc.add(RemoveTab(tabs[1]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.selectedTabs, [tabs[0], tabs[2]]);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'TogglePinTab על קבוצה מחיל את מצב הכרטיסיה על כולן בעדכון אחד (#6739)',
      () async {
        final tabs = [
          _createTextTab('ספר א', categoryId: 1),
          _createTextTab('ספר ב', categoryId: 2),
          _createTextTab('ספר ג', categoryId: 3),
        ];
        tabs[0].isPinned = true;
        final bloc = await createBlocWithTabs(tabs);
        final emitted = <TabsState>[];
        final sub = bloc.stream.listen(emitted.add);

        bloc.add(TogglePinTab(tabs[1], group: tabs));
        await bloc.stream.first;
        await Future<void>.delayed(Duration.zero);

        expect(tabs.map((t) => t.isPinned), [true, true, true]);
        expect(emitted, hasLength(1));

        await sub.cancel();
        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );
  });

  group('TabsBloc restore closed tab', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test(
      'משחזר את הטאב האחרון שנסגר לאינדקס המקורי ומעביר אליו פוקוס',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final second = _createTextTab('ספר ב', index: 14, categoryId: 2);
        final third = _createTextTab('ספר ג', categoryId: 3);

        bloc.add(AddTab(first));
        bloc.add(AddTab(second));
        bloc.add(AddTab(third));
        await bloc.stream.firstWhere((s) => s.tabs.length == 3);

        bloc.add(RemoveTab(second));
        await bloc.stream.firstWhere(
          (s) => s.tabs.length == 2 && s.tabs.every((tab) => tab != second),
        );

        bloc.add(const RestoreLastClosedTab());
        await bloc.stream.firstWhere(
          (s) =>
              s.tabs.length == 3 &&
              s.currentTabIndex == 1 &&
              s.tabs[1].title == 'ספר ב',
        );

        expect(bloc.state.tabs[1], isA<TextBookTab>());
        expect((bloc.state.tabs[1] as TextBookTab).index, 14);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('שחזור סדרתי פותח קודם את האחרון שנסגר ואז את זה שלפניו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 1 && s.tabs.single.title == 'ספר א',
      );

      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere(
        (s) =>
            s.tabs.length == 2 &&
            s.currentTabIndex == 1 &&
            s.tabs[1].title == 'ספר ב',
      );

      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere(
        (s) =>
            s.tabs.length == 3 &&
            s.currentTabIndex == 2 &&
            s.tabs[2].title == 'ספר ג',
      );

      expect(
        bloc.state.tabs.map((tab) => tab.title).toList(),
        ['ספר א', 'ספר ב', 'ספר ג'],
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc replace tab', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test(
      'ReplaceTab מחליף את הטאב באותו מיקום ושומר את האינדקס הנוכחי',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final placeholder = ResolvingTab(
          fallbackTab: _createTextTab('ברכות', categoryId: 2),
          resolve: () async => _createTextTab('ברכות', categoryId: 2),
        );
        final third = _createTextTab('ספר ג', categoryId: 3);

        bloc.add(AddTab(first));
        bloc.add(AddTab(placeholder));
        bloc.add(AddTab(third));
        await bloc.stream.firstWhere((s) => s.tabs.length == 3);

        bloc.add(SetCurrentTab(0));
        await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

        final resolved = _createTextTab('ברכות', index: 7, categoryId: 2);
        bloc.add(ReplaceTab(oldTab: placeholder, newTab: resolved));
        await bloc.stream.firstWhere((s) => identical(s.tabs[1], resolved));

        expect(bloc.state.tabs, hasLength(3));
        expect(bloc.state.currentTabIndex, 0);
        expect(bloc.state.tabs.map((tab) => tab.title).toList(), [
          'ספר א',
          'ברכות',
          'ספר ג',
        ]);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('ReplaceTab על טאב שכבר נסגר לא מוסיף את הטאב החדש', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final placeholder = ResolvingTab(
        fallbackTab: _createTextTab('ברכות', categoryId: 2),
        resolve: () async => _createTextTab('ברכות', categoryId: 2),
      );

      bloc.add(AddTab(first));
      bloc.add(AddTab(placeholder));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(placeholder));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(
        ReplaceTab(
          oldTab: placeholder,
          newTab: _createTextTab('ברכות', categoryId: 2),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.tabs.single.title, 'ספר א');

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('ResolvingTab', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('ensureResolved ממוזכר — הרזולוציה רצה פעם אחת בלבד', () async {
      var calls = 0;
      final tab = ResolvingTab(
        fallbackTab: _createTextTab('ברכות', categoryId: 2),
        resolve: () async {
          calls++;
          return _createTextTab('ברכות', categoryId: 2);
        },
      );

      final firstResult = await tab.ensureResolved();
      final secondResult = await tab.ensureResolved();

      expect(calls, 1);
      expect(identical(firstResult, secondResult), isTrue);
      firstResult.dispose();
      tab.dispose();
    });

    test('כשל ברזולוציה נופל לעותק של טאב היעד החלופי', () async {
      final tab = ResolvingTab(
        fallbackTab: _createTextTab('ברכות', index: 5, categoryId: 2),
        resolve: () async => throw Exception('mapping failed'),
      );

      final resolved = await tab.ensureResolved();

      expect(resolved, isA<TextBookTab>());
      expect(resolved.title, 'ברכות');
      expect((resolved as TextBookTab).index, 5);
      expect(identical(resolved, tab.fallbackTab), isFalse);
      resolved.dispose();
      tab.dispose();
    });

    test('שמירה ושחזור עוברים דרך טאב היעד החלופי', () async {
      final tab = ResolvingTab(
        fallbackTab: _createTextTab('ברכות', index: 12, categoryId: 2),
        resolve: () async => _createTextTab('ברכות', categoryId: 2),
      );

      final json = tab.toJson();
      expect(json['type'], 'TextBookTab');
      expect(json['initalIndex'], 12);

      final clone = OpenedTab.from(tab);
      expect(clone, isA<TextBookTab>());
      expect(clone.title, 'ברכות');
      clone.dispose();
      tab.dispose();
    });
  });

  group('OpenedTab.from for search tabs', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('משכפל SearchingTab למופע חדש עם controllers חדשים', () {
      final original = SearchingTab('חיפוש: שבת', 'שבת');
      original.searchOptions['שבת_0'] = {'קידומות': true};
      original.alternativeWords[0] = ['שבתות'];
      original.spacingValues['0-1'] = '2';

      final cloned = OpenedTab.from(original) as SearchingTab;

      expect(cloned, isNot(same(original)));
      expect(cloned.queryController, isNot(same(original.queryController)));
      expect(
        cloned.searchFieldFocusNode,
        isNot(same(original.searchFieldFocusNode)),
      );
      expect(cloned.queryController.text, original.queryController.text);
      expect(cloned.searchOptions, isNot(same(original.searchOptions)));
      expect(cloned.searchOptions['שבת_0']?['קידומות'], isTrue);
      expect(cloned.alternativeWords[0], ['שבתות']);
      expect(cloned.spacingValues['0-1'], '2');

      original.dispose();

      expect(
        () => cloned.queryController.addListener(() {}),
        returnsNormally,
      );

      cloned.dispose();
    });

    test('TextBookTab משמר pinpointHighlight ו-section index בעת clone', () {
      final original = TextBookTab(
        book: TextBook(title: 'בראשית'),
        index: 12,
        pinpointHighlight: 'אור',
        pinpointHighlightSectionIndex: 7,
      );

      final cloned = OpenedTab.from(original) as TextBookTab;

      expect(cloned.pinpointHighlight, 'אור');
      expect(
        cloned.pinpointHighlightSectionIndex,
        7,
        reason: 'בעת clone או side-by-side חייבים לשמר את הסעיף שעליו הוחלה ההדגשה, אחרת ההדגשה תיעלם או תופיע בסעיף שגוי.',
      );

      original.dispose();
      cloned.dispose();
    });

    test('TextBookTab משמר צורת הדף ותצוגה מפוצלת גם כשה-bloc לא נטען', () {
      // תרחיש החלפת שולחן עבודה: הטאב השמור מעולם לא הוצג (state נשאר
      // TextBookInitial), ובחזרה אליו הוא משוכפל שוב.
      final original = TextBookTab(
        book: TextBook(title: 'בראשית'),
        index: 3,
        splitedView: false,
        showPageShapeView: true,
        openLeftPane: true,
      );

      final cloned = OpenedTab.from(original) as TextBookTab;
      final clonedState = cloned.bloc.state as TextBookInitial;

      expect(
        clonedState.showPageShapeView,
        isTrue,
        reason: 'טאב בשולחן עבודה לא-פעיל נשאר ב-TextBookInitial; בלי קריאת הערכים ממנו צורת הדף מתאפסת בכל החלפת שולחן עבודה.',
      );
      expect(clonedState.splitedView, isFalse);
      expect(clonedState.showLeftPane, isTrue);

      original.dispose();
      cloned.dispose();
    });

    test('TextBookTab.toJson משמר מפרשים ו-showLeftPane כשה-bloc לא נטען', () {
      // saveWorkspaces מסריאלת גם טאבים של שולחנות לא-פעילים שמעולם לא נטענו;
      // בלי נפילה לערכי הטאב הם היו נשמרים לדיסק עם [] ו-false.
      final tab = TextBookTab(
        book: TextBook(title: 'בראשית'),
        index: 3,
        commentators: ['רש"י'],
        openLeftPane: true,
        splitedView: false,
        showPageShapeView: true,
      );

      final json = tab.toJson();

      expect(json['commentators'], ['רש"י']);
      expect(json['showLeftPane'], isTrue);
      expect(json['showPageShapeView'], isTrue);
      expect(json['splitedView'], isFalse);

      tab.dispose();
    });

    test('TextBookTab dispose משחרר גם את openNotesTabNotifier', () {
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
      );

      tab.dispose();

      expect(
        () => tab.openNotesTabNotifier.addListener(() {}),
        throwsA(isA<FlutterError>()),
        reason: 'ה-notifier נוסף בסטייט של הטאב וחייב להשתחרר יחד איתו כדי לא להשאיר מאזינים דולפים.',
      );
    });
  });

  group('OpenOrFocusTab עם highlight על טאב קיים', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    for (final loadedBeforeOpen in [true, false]) {
      test(
        'קישור טווח ממוחזר ושומר את גבולותיו (loaded=$loadedBeforeOpen)',
        () async {
          final tabs = _newBloc(_FakeTabsRepository());
          addTearDown(() => _closeBlocAndAllowDeferredDispose(tabs));
          final book = TextBook(id: 42, title: 'ספר טווח');
          final content = Completer<String>();
          final reader = TextBookBloc(
            repository: _PinpointFakeTextBookRepository(
              pendingContent: content.future,
            ),
            initialState: TextBookInitial.named(book, 0, false, const []),
          );
          reader.add(
            const LoadContent(
              fontSize: 18,
              showSplitView: false,
              removeNikud: false,
              loadCommentators: false,
            ),
          );
          if (loadedBeforeOpen) {
            content.complete('לפני ראשון\nאמצע\nאחרון סוף');
            await reader.stream.firstWhere((state) => state is TextBookLoaded);
          }
          final existing = TextBookTab(
            book: book,
            index: 0,
            blocOverride: reader,
          );
          tabs.add(AddTab(existing));
          await tabs.stream.firstWhere((state) => state.tabs.length == 1);
          const range = TextHighlightRange(
            startLine: 0,
            endLine: 2,
            startOffset: 5,
            endOffset: 5,
          );
          final updated = reader.stream.firstWhere(
            (state) => state is TextBookLoaded && state.highlightRange == range,
          );
          tabs.add(
            OpenOrFocusTab(
              TextBookTab(
                book: book,
                index: 0,
                highlightText: 'ראשון\nאמצע\nאחרון',
                permanentHighlightLine: 0,
                highlightRange: range,
              ),
            ),
          );
          if (!loadedBeforeOpen) {
            await Future<void>.delayed(Duration.zero);
            content.complete('לפני ראשון\nאמצע\nאחרון סוף');
          }
          await updated.timeout(const Duration(seconds: 5));
          expect(tabs.state.tabs.single, same(existing));
          expect((reader.state as TextBookLoaded).highlightRange, range);
          final saved = existing.toJson();
          final restored = TextBookTab.fromJson(saved);
          expect(restored.highlightRange, range);
          restored.dispose();
          final cleared = reader.stream.firstWhere(
            (state) => state is TextBookLoaded && state.highlightRange == null,
          );
          reader.add(
            const ApplyMarkHighlight(
              highlightText: 'ישן',
              permanentHighlightLine: 1,
            ),
          );
          await cleared.timeout(const Duration(seconds: 5));
          expect((reader.state as TextBookLoaded).highlightText, 'ישן');
        },
      );
    }

    test(
      'מחיל ApplyMarkHighlight על ה-bloc של הטאב הקיים במקום לפתוח טאב חדש',
      () async {
        final tabsBloc = _newBloc(_FakeTabsRepository());

        final existingBloc = _createLoadedTextBookBloc(
          book: TextBook(id: 42, title: 'בראשית'),
          initialIndex: 5,
        );
        await existingBloc.stream.firstWhere((s) => s is TextBookLoaded);

        final existingTab = TextBookTab(
          book: TextBook(id: 42, title: 'בראשית'),
          index: 5,
          blocOverride: existingBloc,
        );

        tabsBloc.add(AddTab(existingTab));
        await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

        // אותו ספר מגיע מ‑deep link עם הדגשה ממוקדת לסעיף 5.
        final incomingTab = TextBookTab(
          book: TextBook(id: 42, title: 'בראשית'),
          index: 5,
          highlightText: 'אור',
          permanentHighlightLine: 5,
        );

        tabsBloc.add(OpenOrFocusTab(incomingTab));

        // ה-bloc של הטאב הקיים אמור לקבל ApplyMarkHighlight ולעדכן state.
        final updated =
            await existingBloc.stream
                    .firstWhere(
                      (s) => s is TextBookLoaded && s.highlightText == 'אור',
                    )
                    .timeout(const Duration(seconds: 2))
                as TextBookLoaded;

        expect(updated.permanentHighlightLine, 5);
        expect(updated.highlightText, 'אור');
        expect(
          tabsBloc.state.tabs,
          hasLength(1),
          reason: 'אסור להוסיף טאב חדש; הטאב הקיים אמור להתעדכן.',
        );
        expect(tabsBloc.state.currentTabIndex, 0);

        await _closeBlocAndAllowDeferredDispose(tabsBloc);
      },
    );

    for (final loadedBeforeOpen in [true, false]) {
      for (final inCombinedTab in [false, true]) {
        for (final withPlugin in [false, true]) {
          test(
            'קישור עם מיקום והדגשה שומר יעד בתוך שורה ארוכה '
            '(loaded=$loadedBeforeOpen, combined=$inCombinedTab, plugin=$withPlugin)',
            () async {
              if (!await tryInitSearchEngine()) {
                markTestSkipped(searchEngineSkipReason);
                return;
              }
              final registry = PluginTextReaderRegistry.instance;
              if (withPlugin) {
                await registry.select(reader.plugin(), true);
                addTearDown(() => registry.select(reader.plugin(), false));
              }
              final tabsBloc = _newBloc(_FakeTabsRepository());
              final longLine =
                  '${List.filled(80, 'מילה').join(' ')} יעד ההדגשה סוף';
              final contentReady = Completer<String>();
              final existingBloc = TextBookBloc(
                repository: _PinpointFakeTextBookRepository(
                  pendingContent: contentReady.future,
                ),
                initialState: TextBookInitial.named(
                  TextBook(id: 42, title: 'בראשית'),
                  0,
                  false,
                  const [],
                ),
              );
              existingBloc.add(
                const LoadContent(
                  fontSize: 20,
                  showSplitView: false,
                  removeNikud: false,
                  loadCommentators: false,
                ),
              );
              void completeContent() => contentReady.complete(
                ['שורה', 'שורה', longLine].join('\n'),
              );
              if (loadedBeforeOpen) {
                completeContent();
                await existingBloc.stream.firstWhere(
                  (s) => s is TextBookLoaded,
                );
              }
              final existingTab = TextBookTab(
                book: TextBook(id: 42, title: 'בראשית'),
                index: 0,
                blocOverride: existingBloc,
              );
              tabsBloc.add(
                AddTab(
                  inCombinedTab
                      ? CombinedTab(
                          rightTab: _createTextTab('שמות', categoryId: 2),
                          leftTab: existingTab,
                        )
                      : existingTab,
                ),
              );
              await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

              final navigationStarted = Completer<void>();
              void onPosition() {
                if (existingTab.lines.position.value?.topLine == 2 &&
                    !navigationStarted.isCompleted) {
                  navigationStarted.complete();
                }
              }

              existingTab.lines.position.addListener(onPosition);
              final navigationReady = Completer<void>();
              var navigationCount = 0;
              if (withPlugin) {
                existingTab.lines.externalNavigator = (_) {
                  navigationCount++;
                  return navigationCount == 1
                      ? navigationReady.future
                      : Future<void>.value();
                };
              }
              tabsBloc.add(
                OpenOrFocusTab(
                  TextBookTab(
                    book: TextBook(id: 42, title: 'בראשית'),
                    index: 2,
                    highlightText: 'יעד ההדגשה',
                    permanentHighlightLine: 2,
                  ),
                  navigateToPositionIfReused: true,
                ),
              );
              await navigationStarted.future.timeout(
                const Duration(seconds: 2),
              );
              existingTab.lines.position.removeListener(onPosition);
              if (withPlugin) {
                expect(navigationCount, 1);
                expect(
                  existingTab.lines.position.value?.intraLineFraction,
                  0,
                );
                navigationReady.complete();
              }
              if (!loadedBeforeOpen) {
                await pumpEventQueue();
                expect(existingTab.lines.position.value?.topLine, 2);
                completeContent();
              }
              await existingBloc.stream
                  .firstWhere(
                    (s) => s is TextBookLoaded && s.highlightText.isNotEmpty,
                  )
                  .timeout(const Duration(seconds: 2));

              expect(tabsBloc.state.tabs, hasLength(1));
              expect(existingTab.lines.position.value?.topLine, 2);
              expect(
                existingTab.lines.position.value?.intraLineFraction,
                greaterThan(0.9),
              );
              await _closeBlocAndAllowDeferredDispose(tabsBloc);
            },
          );
        }
      }
    }

    test('בלי מילים שלמות: הדגשה מאמצע מילה בטאב קיים גוללת אליה', () async {
      if (!await tryInitSearchEngine()) {
        markTestSkipped(searchEngineSkipReason);
        return;
      }
      await InBookSearchPreferences.saveWholeWord(false);
      addTearDown(() => InBookSearchPreferences.saveWholeWord(true));
      final tabsBloc = _newBloc(_FakeTabsRepository());
      final longLine = '${List.filled(80, 'מילה').join(' ')} בירושלים סוף';
      final existingBloc = _createLoadedTextBookBloc(
        book: TextBook(id: 42, title: 'בראשית'),
        initialIndex: 2,
        content: ['שורה', 'שורה', longLine].join('\n'),
      );
      final loaded = await existingBloc.stream.firstWhere(
        (s) => s is TextBookLoaded,
      ) as TextBookLoaded;
      expect(loaded.searchWholeWord, isFalse);
      final existingTab = TextBookTab(
        book: TextBook(id: 42, title: 'בראשית'),
        index: 2,
        blocOverride: existingBloc,
      );
      tabsBloc.add(AddTab(existingTab));
      await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

      tabsBloc.add(
        OpenOrFocusTab(
          TextBookTab(
            book: TextBook(id: 42, title: 'בראשית'),
            index: 2,
            highlightText: 'רושלים',
            permanentHighlightLine: 2,
          ),
        ),
      );
      await existingBloc.stream
          .firstWhere((s) => s is TextBookLoaded && s.highlightText.isNotEmpty)
          .timeout(const Duration(seconds: 2));

      expect(
        existingTab.lines.position.value?.intraLineFraction,
        greaterThan(0.9),
      );

      await _closeBlocAndAllowDeferredDispose(tabsBloc);
    });

    test(
      'מחיל ApplyMarkHighlight כש‑bloc הקיים עדיין ב‑Initial וטוען רק אחרי כן',
      () async {
        final tabsBloc = _newBloc(_FakeTabsRepository());

        // bloc חדש שעדיין לא טען — נשאר ב‑TextBookInitial עד שנוסיף LoadContent.
        final repository = _PinpointFakeTextBookRepository();
        final existingBloc = TextBookBloc(
          repository: repository,
          initialState: TextBookInitial.named(
            TextBook(id: 99, title: 'שמות'),
            3,
            false,
            const [],
          ),
        );

        final existingTab = TextBookTab(
          book: TextBook(id: 99, title: 'שמות'),
          index: 3,
          blocOverride: existingBloc,
        );
        tabsBloc.add(AddTab(existingTab));
        await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

        // ההדגשה נשלחת לפני שה‑bloc הגיע ל‑Loaded — חייב להישאר ולהיות
        // מוחל ברגע שה‑Loaded מגיע.
        final incomingTab = TextBookTab(
          book: TextBook(id: 99, title: 'שמות'),
          index: 3,
          highlightText: 'משה',
          permanentHighlightLine: 3,
        );
        tabsBloc.add(OpenOrFocusTab(incomingTab));

        // עכשיו טוענים את התוכן — ה‑bloc יעבור ל‑Loaded וה‑pending יוחל.
        existingBloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        final updated =
            await existingBloc.stream
                    .firstWhere(
                      (s) => s is TextBookLoaded && s.highlightText == 'משה',
                    )
                    .timeout(const Duration(seconds: 2))
                as TextBookLoaded;

        expect(updated.permanentHighlightLine, 3);
        expect(updated.highlightText, 'משה');
        expect(tabsBloc.state.tabs, hasLength(1));

        await _closeBlocAndAllowDeferredDispose(tabsBloc);
      },
    );

    test(
      'pinpointHighlight על טאב קיים — מוחל באמצעות pinpointHighlightSectionIndex',
      () async {
        final tabsBloc = _newBloc(_FakeTabsRepository());

        final existingBloc = _createLoadedTextBookBloc(
          book: TextBook(id: 77, title: 'ויקרא'),
          initialIndex: 8,
        );
        await existingBloc.stream.firstWhere((s) => s is TextBookLoaded);

        final existingTab = TextBookTab(
          book: TextBook(id: 77, title: 'ויקרא'),
          index: 8,
          blocOverride: existingBloc,
        );
        tabsBloc.add(AddTab(existingTab));
        await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

        // pinpoint לסעיף 8 (כפי שזורם מ-coordinator: tab.index == sectionIndex).
        final incomingTab = TextBookTab(
          book: TextBook(id: 77, title: 'ויקרא'),
          index: 8,
          pinpointHighlight: 'אהרן',
          pinpointHighlightSectionIndex: 8,
        );
        tabsBloc.add(OpenOrFocusTab(incomingTab));

        final updated =
            await existingBloc.stream
                    .firstWhere(
                      (s) => s is TextBookLoaded && s.highlightText == 'אהרן',
                    )
                    .timeout(const Duration(seconds: 2))
                as TextBookLoaded;

        expect(updated.highlightText, 'אהרן');
        expect(updated.permanentHighlightLine, 8);
        expect(tabsBloc.state.tabs, hasLength(1));

        await _closeBlocAndAllowDeferredDispose(tabsBloc);
      },
    );

    test(
      'pinpointHighlight בלי sectionIndex — נופל ל-incomingTab.index',
      () async {
        final tabsBloc = _newBloc(_FakeTabsRepository());

        final existingBloc = _createLoadedTextBookBloc(
          book: TextBook(id: 88, title: 'במדבר'),
          initialIndex: 4,
        );
        await existingBloc.stream.firstWhere((s) => s is TextBookLoaded);

        final existingTab = TextBookTab(
          book: TextBook(id: 88, title: 'במדבר'),
          index: 4,
          blocOverride: existingBloc,
        );
        tabsBloc.add(AddTab(existingTab));
        await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

        // pinpointHighlight ללא sectionIndex — fallback ל-incomingTab.index.
        // מגן על הענף `?? incomingTab.index` ב-_propagatePinpointHighlightToExistingTab.
        final incomingTab = TextBookTab(
          book: TextBook(id: 88, title: 'במדבר'),
          index: 4,
          pinpointHighlight: 'מסע',
        );
        tabsBloc.add(OpenOrFocusTab(incomingTab));

        final updated =
            await existingBloc.stream
                    .firstWhere(
                      (s) => s is TextBookLoaded && s.highlightText == 'מסע',
                    )
                    .timeout(const Duration(seconds: 2))
                as TextBookLoaded;

        expect(
          updated.permanentHighlightLine,
          4,
          reason: 'כשאין sectionIndex, נופלים ל-incomingTab.index',
        );

        await _closeBlocAndAllowDeferredDispose(tabsBloc);
      },
    );

    test('pinpointHighlight גובר על highlightText כששניהם קיימים', () async {
      final tabsBloc = _newBloc(_FakeTabsRepository());

      final existingBloc = _createLoadedTextBookBloc(
        book: TextBook(id: 55, title: 'דברים'),
      );
      await existingBloc.stream.firstWhere((s) => s is TextBookLoaded);

      final existingTab = TextBookTab(
        book: TextBook(id: 55, title: 'דברים'),
        index: 0,
        blocOverride: existingBloc,
      );
      tabsBloc.add(AddTab(existingTab));
      await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

      // שניהם קיימים — pinpoint אמור לזכות (סדר עדיפות).
      final incomingTab = TextBookTab(
        book: TextBook(id: 55, title: 'דברים'),
        index: 0,
        pinpointHighlight: 'pinpoint-value',
        pinpointHighlightSectionIndex: 3,
        highlightText: 'mark-value',
        permanentHighlightLine: 9,
      );
      tabsBloc.add(OpenOrFocusTab(incomingTab));

      final updated =
          await existingBloc.stream
                  .firstWhere(
                    (s) => s is TextBookLoaded && s.highlightText.isNotEmpty,
                  )
                  .timeout(const Duration(seconds: 2))
              as TextBookLoaded;

      expect(
        updated.highlightText,
        'pinpoint-value',
        reason: 'pinpoint גובר על mark',
      );
      expect(
        updated.permanentHighlightLine,
        3,
        reason: 'sectionIndex של pinpoint גובר על permanentHighlightLine',
      );

      await _closeBlocAndAllowDeferredDispose(tabsBloc);
    });
  });

  group('TabsBloc כרטיסיות שנסגרו לאחרונה', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('recentlyClosedTabs מחזיר מהאחרונה שנסגרה ואילך', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(first));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      expect(
        bloc.recentlyClosedTabs.map((t) => t.title).toList(),
        ['ספר ב', 'ספר א'],
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RestoreClosedTab משחזר כרטיסיה שאינה האחרונה שנסגרה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(RemoveTab(first));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      final oldest = bloc.recentlyClosedTabs.last;
      expect(oldest.title, 'ספר א');

      bloc.add(RestoreClosedTab(oldest));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.tabs.single.title, 'ספר א');
      expect(
        bloc.recentlyClosedTabs.map((t) => t.title).toList(),
        ['ספר ב'],
        reason: 'הכרטיסיה ששוחזרה יוצאת מרשימת הנסגרות',
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'ClearRecentlyClosedTabs מרוקן את הרשימה ומשחרר אותה (issue #1414)',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final second = _createTextTab('ספר ב', categoryId: 2);

        bloc.add(AddTab(first));
        bloc.add(AddTab(second));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);
        bloc.add(RemoveTab(first));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);
        bloc.add(RemoveTab(second));
        await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

        final stored = bloc.recentlyClosedTabs.cast<TextBookTab>().toList();
        expect(stored, hasLength(2));

        final counterBefore = bloc.state.updateCounter;
        bloc.add(const ClearRecentlyClosedTabs());
        await bloc.stream.firstWhere((s) => s.updateCounter != counterBefore);

        expect(bloc.recentlyClosedTabs, isEmpty);
        expect(bloc.hasRecentlyClosedTabs, isFalse);
        expect(
          stored.every((tab) => tab.bloc.isClosed),
          isTrue,
          reason: 'הניקוי משחרר את המופעים ששמורים ברשימה ולא רק מנתק אותם',
        );

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('אין מה לשחזר אחרי ניקוי הרשימה (issue #1414)', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      bloc.add(AddTab(_createTextTab('ספר א', categoryId: 1)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      bloc.add(RemoveTab(bloc.state.tabs.single));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      final counterBefore = bloc.state.updateCounter;
      bloc.add(const ClearRecentlyClosedTabs());
      await bloc.stream.firstWhere((s) => s.updateCounter != counterBefore);

      bloc.add(const RestoreLastClosedTab());
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(bloc.state.tabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('רשימת הנסגרות מוגבלת ל-10 והישנות ביותר נושרות', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      for (var i = 0; i < 12; i++) {
        bloc.add(AddTab(_createTextTab('ספר $i', categoryId: i)));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == 12);

      for (final tab in List.of(bloc.state.tabs)) {
        bloc.add(RemoveTab(tab));
      }
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      final titles = bloc.recentlyClosedTabs.map((t) => t.title).toList();
      expect(titles, hasLength(10));
      expect(titles.first, 'ספר 11');
      expect(titles.contains('ספר 0'), isFalse);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc שמירה ביציאה', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('סגירת התוכנה שומרת מיקום קריאה שהשתנה בתוך הטאב', () async {
      final repository = _FakeTabsRepository();
      final bloc = _newBloc(repository);
      final pdf = PdfBookTab(
        book: PdfBook(title: 'שבת', path: p.join('/lib', 'שבת.pdf')),
        pageNumber: 1,
      );

      bloc.add(AddTab(pdf));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      await Future<void>.delayed(Duration.zero);
      expect(repository._tabsJson.single['pageNumber'], 1);

      // דפדוף בתוך הטאב אינו מפעיל SaveTabs — זה המצב שאיבד את המיקום.
      pdf.pageNumber = 214;

      await PreCloseRegistry.runAll();

      expect(repository._tabsJson.single['pageNumber'], 214);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('פתיחה ברקע (פתח בכרטיסייה חדשה)', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('AddTab ברקע מוסיף אחרי הנוכחי ומשאיר את המיקוד עליו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      final background = _createTextTab('ספר ג', categoryId: 3);
      bloc.add(AddTab(background, insertAdjacent: true, inBackground: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      expect(bloc.state.currentTabIndex, 0);
      expect(bloc.state.currentTab, same(first));
      expect(bloc.state.tabs[1], same(background));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('AddTab ברקע כשאין טאבים פתוחים ממקד את הטאב החדש', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final tab = _createTextTab('ספר יחיד', categoryId: 1);
      bloc.add(AddTab(tab, inBackground: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.currentTab, same(tab));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('OpenOrFocusTab ברקע פותח טאב חדש גם כשאותו ספר כבר פתוח', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existing = _createTextTab('ספר א', categoryId: 1);
      bloc.add(AddTab(existing));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final duplicate = _createTextTab('ספר א', categoryId: 1);
      bloc.add(
        OpenOrFocusTab(duplicate, insertAdjacent: true, inBackground: true),
      );
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTabIndex, 0);
      expect(bloc.state.currentTab, same(existing));
      expect(duplicate.bloc.isClosed, isFalse);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('Jump List focus queued during an earlier tab switch', () {
    setUp(() => Settings.init(cacheProvider: _MemoryCacheProvider()));

    test(
      'keeps the identity through replacement but not closed-tab restore',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        addTearDown(() => _closeBlocAndAllowDeferredDispose(bloc));
        final original = _createTextTab('א', categoryId: 1);
        bloc.add(AddTab(original));
        await bloc.stream.firstWhere((s) => s.tabs.isNotEmpty);

        final oldId = original.runtimeId;
        final replacement = original.clone();
        bloc.add(ReplaceTab(oldTab: original, newTab: replacement));
        await bloc.stream.firstWhere(
          (s) => identical(s.tabs.single, replacement),
        );
        expect(replacement.runtimeId, oldId);

        bloc.add(RemoveTab(replacement));
        await bloc.stream.firstWhere((s) => s.tabs.isEmpty);
        bloc.add(RestoreLastClosedTab());
        await bloc.stream.firstWhere((s) => s.tabs.isNotEmpty);
        expect(bloc.state.tabs.single.runtimeId, isNot(oldId));
      },
    );

    for (final closeTarget in [false, true]) {
      test(
        closeTarget ? 'ignores a closed target' : 'finds a moved target',
        () async {
          final repository = _BlockedIndexSaveRepository();
          final bloc = _newBloc(repository);
          addTearDown(() async {
            if (!repository.release.isCompleted) repository.release.complete();
            await _closeBlocAndAllowDeferredDispose(bloc);
          });
          final first = _createTextTab('א', categoryId: 1);
          final target = _createTextTab('ב', categoryId: 2);
          final last = _createTextTab('ג', categoryId: 3);
          bloc
            ..add(AddTab(first))
            ..add(AddTab(target))
            ..add(AddTab(last));
          await bloc.stream.firstWhere((s) => s.tabs.length == 3);
          bloc.add(const SetCurrentTab(0));
          await repository.started.future;

          bloc.add(SetCurrentTab(1, targetTabId: target.runtimeId));
          if (closeTarget) {
            bloc.add(RemoveTab(target));
            await bloc.stream.firstWhere((s) => s.tabs.length == 2);
          } else {
            bloc.add(MoveTab(first, 2));
            await bloc.stream.firstWhere(
              (s) => identical(s.tabs.first, target),
            );
          }
          repository.release.complete();
          await pumpEventQueue();

          expect(bloc.state.currentTab, same(closeTarget ? first : target));
          expect(repository.loadCurrentTabIndex(), bloc.state.currentTabIndex);
        },
      );
    }
  });

  group('MoveTab', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('אינדקס שחורג מהרשימה מהודק במקום לזרוק', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // הרצועה הצטמקה בין הריחוף לשחרור — האינדקס שחושב אז כבר אינו קיים.
      bloc.add(MoveTab(first, 5));
      await bloc.stream.firstWhere((s) => s.tabs.last == first);

      expect(bloc.state.tabs, [second, first]);
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('MoveTab על כרטיסיה שאינה ברשימה אינו מחדיר אותה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final kept = _createTextTab('ספר א', categoryId: 1);
      final removed = _createTextTab('ספר ב', categoryId: 2);
      bloc.add(AddTab(kept));
      bloc.add(AddTab(removed));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(removed));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      // ⚠️ ה-`dispose` של `removed` כבר מתוזמן; החדרה חוזרת שלה מכניסה
      // לרשימה כרטיסיה שעומדת להשתחרר.
      bloc.add(MoveTab(removed, 0));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(bloc.state.tabs, [kept]);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('כרטיסיית מפרשים ששרדה יורשת את טאב הספר', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('סגירת טאב הספר אינה משחררת אותו מתחת לכרטיסיית המפרשים', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final book = _createTextTab('ספר א', categoryId: 1);
      final commentators = CommentatorsTab(sourceTab: book);

      bloc.add(AddTab(book));
      bloc.add(AddTab(commentators));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(book));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      await _afterDeferredDispose();

      // רצועת הכרטיסיות קוראת את `sourceTab.currentTitle` דרך
      // `LiveTabTitleBuilder` — notifier משוחרר שם הוא מסך אדום.
      expect(book.bloc.isClosed, isFalse);
      expect(() => book.currentTitle.value, returnsNormally);

      // הבעלות עברה: שחרור כרטיסיית המפרשים משחרר גם את טאב הספר.
      commentators.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(book.bloc.isClosed, isTrue);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('טאב הספר נשאר חי עד סגירת כרטיסיית המפרשים האחרונה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final book = _createTextTab('ספר א', categoryId: 1);
      final first = CommentatorsTab(sourceTab: book);
      final second = CommentatorsTab(sourceTab: book);

      bloc
        ..add(AddTab(book))
        ..add(AddTab(first))
        ..add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTab(book));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      await _afterDeferredDispose();

      first.dispose();
      expect(book.bloc.isClosed, isFalse);
      expect(() => book.currentTitle.value, returnsNormally);

      second.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(book.bloc.isClosed, isTrue);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סגירת טאב PDF אינה משחררת אותו מתחת לכרטיסיית מפרשי PDF', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final book = _TrackedPdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 1,
      );
      final first = PdfCommentatorsTab(sourceTab: book);
      final second = PdfCommentatorsTab(sourceTab: book);

      bloc
        ..add(AddTab(book))
        ..add(AddTab(first))
        ..add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTab(book));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      await _afterDeferredDispose();

      expect(() => book.currentTitle.value, returnsNormally);
      first.dispose();
      expect(book.wasDisposed, isFalse);

      second.dispose();
      expect(book.wasDisposed, isTrue);
      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });
}

class _TrackedPdfBookTab extends PdfBookTab {
  _TrackedPdfBookTab({required super.book, required super.pageNumber});

  bool wasDisposed = false;

  @override
  void dispose() {
    wasDisposed = true;
    super.dispose();
  }
}

TextBookBloc _createLoadedTextBookBloc({
  required TextBook book,
  int initialIndex = 0,
  String? content,
}) {
  final bloc = TextBookBloc(
    repository: _PinpointFakeTextBookRepository(content: content),
    initialState: TextBookInitial.named(book, initialIndex, false, const []),
  );
  bloc.add(
    const LoadContent(
      fontSize: 20,
      showSplitView: false,
      removeNikud: false,
      loadCommentators: false,
    ),
  );
  return bloc;
}

class _PinpointFakeTextBookRepository extends TextBookRepository {
  _PinpointFakeTextBookRepository({this.content, this.pendingContent})
    : super(fileSystem: FileSystemData.instance);

  final String? content;
  final Future<String>? pendingContent;

  @override
  Future<String> getBookContent(TextBook book) async {
    return pendingContent ??
        content ??
        List.generate(20, (index) => 'שורה $index').join('\n');
  }

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  Future<List<String>> getAvailableCommentators(TextBook book) async =>
      const [];
}

/// bloc של ספר טקסט שרק אוסף אירועים — לאימות מה הועבר לטאב הקיים.
class _RecordingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  /// [loaded] — ה-bloc מתחיל ב-TextBookLoaded. נדרש לכל מסלול שמותנה בטעינה:
  /// ב-TextBookInitial המטפלים ב-TextBookBloc יוצאים מיד.
  _RecordingTextBookBloc({
    bool loaded = false,
    List<String> content = const ['שורה'],
  }) : super(
         loaded
             ? _loadedState(content)
             : TextBookInitial.named(
                 TextBook(title: 'ספר א'),
                 0,
                 false,
                 const [],
               ),
       ) {
    on<TextBookEvent>((event, emit) {});
  }

  static TextBookLoaded _loadedState([
    List<String> content = const ['שורה'],
  ]) => TextBookLoaded(
    book: TextBook(title: 'ספר א'),
    showLeftPane: false,
    content: content,
    fontSize: 20,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    searchText: '',
  );

  /// מדמה סיום טעינת התוכן, כדי לבדוק מסלולים שממתינים ל-TextBookLoaded.
  void emitLoadedForTesting() => emit(_loadedState());

  final List<TextBookEvent> received = [];

  /// נקרא ברגע שהאירוע נשלח, לבדיקת המצב שסביבו.
  void Function(TextBookEvent event)? onAdd;

  @override
  void add(TextBookEvent event) {
    received.add(event);
    onAdd?.call(event);
    super.add(event);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// ספר ששליפת תוכן העניינים שלו לעולם אינה מסתיימת — מדמה שכבת DB תקועה.
class _HangingTocBook extends TextBook {
  _HangingTocBook({required super.title, super.categoryId});

  @override
  Future<List<TocEntry>> get tableOfContents =>
      Completer<List<TocEntry>>().future;
}

/// סופר את טעינות תוכן העניינים של הספר.
class _CountingTocBook extends TextBook {
  _CountingTocBook({
    required super.title,
    super.categoryId,
    this.toc = const [],
  });

  final List<TocEntry> toc;
  int tocLoads = 0;

  @override
  Future<List<TocEntry>> get tableOfContents async {
    tocLoads++;
    return toc;
  }
}

TextBookTab _createTextTab(String title, {int index = 0, int? categoryId}) {
  return TextBookTab(
    book: TextBook(title: title, categoryId: categoryId),
    index: index,
  );
}

/// Disposes closed tabs without the production delay; see [_afterDeferredDispose].
TabsBloc _newBloc(TabsRepository repository) =>
    TabsBloc(repository: repository, disposeDelay: Duration.zero);

/// Timers with equal deadlines fire in creation order, so one zero-delay timer
/// runs after every disposal that is already pending.
Future<void> _afterDeferredDispose() => Future<void>.delayed(Duration.zero);

Future<void> _closeBlocAndAllowDeferredDispose(TabsBloc bloc) async {
  await bloc.close();
  await _afterDeferredDispose();
}

class _CatalogProvider implements LibraryProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTabsRepository extends TabsRepository {
  List<Map<String, dynamic>> _tabsJson = const [];
  int _currentTabIndex = 0;

  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) =>
      _tabsJson.map((tab) => TextBookTab.fromJson(tab)).toList();

  @override
  int loadCurrentTabIndex() => _currentTabIndex;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {
    _tabsJson = tabs
        .map<Map<String, dynamic>>((tab) => tab.toJson())
        .toList(growable: false);
    _currentTabIndex = currentTabIndex;
  }

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {
    _currentTabIndex = currentTabIndex;
  }
}

class _BlockedFirstSaveRepository extends _FakeTabsRepository {
  final firstSaveStarted = Completer<void>();
  final releaseFirstSave = Completer<void>();

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {
    if (!firstSaveStarted.isCompleted) {
      firstSaveStarted.complete();
      await releaseFirstSave.future;
    }
    await super.saveTabs(tabs, currentTabIndex);
  }
}

class _BlockedIndexSaveRepository extends _FakeTabsRepository {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {
    await super.saveCurrentTabIndex(tabs, currentTabIndex);
    if (!started.isCompleted) {
      started.complete();
      await release.future;
    }
  }
}

/// סופר את הכתיבות בפועל, לבדיקת איחוד השמירות בפתיחה מרובה.
class _CountingTabsRepository extends _FakeTabsRepository {
  _CountingTabsRepository({this.writeDelay = Duration.zero});

  final Duration writeDelay;
  int saveCount = 0;
  int lastSavedTabCount = -1;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {
    saveCount++;
    lastSavedTabCount = tabs.length;
    if (writeDelay > Duration.zero) {
      await Future<void>.delayed(writeDelay);
    }
    return super.saveTabs(tabs, currentTabIndex);
  }
}

/// כמו _FakeTabsRepository אך זורק ב-saveTabs כשהוא "חמוש" — לבדיקת התפשטות
/// כשל שמירה דרך ה-Future של remapBookPathsAwaitable.
class _ThrowingSaveTabsRepository extends _FakeTabsRepository {
  bool armed = false;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {
    if (armed) throw Exception('save failed');
    return super.saveTabs(tabs, currentTabIndex);
  }
}

class _MemoryCacheProvider extends CacheProvider {
  final Map<String, Object?> _values = {};

  @override
  Future<void> init() async {}

  @override
  bool containsKey(String key) => _values.containsKey(key);

  @override
  Set getKeys() => _values.keys.toSet();

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      _values[key] as bool? ?? defaultValue;

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      _values[key] as double? ?? defaultValue;

  @override
  int? getInt(String key, {int? defaultValue}) =>
      _values[key] as int? ?? defaultValue;

  @override
  String? getString(String key, {String? defaultValue}) =>
      _values[key] as String? ?? defaultValue;

  @override
  T? getValue<T>(String key, {T? defaultValue}) {
    final value = _values[key];
    if (value is T) {
      return value;
    }
    return defaultValue;
  }

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }

  @override
  Future<void> removeAll() async {
    _values.clear();
  }

  @override
  Future<void> setBool(String key, bool? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setDouble(String key, double? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setInt(String key, int? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setObject<T>(String key, T? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setString(String key, String? value) async {
    _values[key] = value;
  }
}
