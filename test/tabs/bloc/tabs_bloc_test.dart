import 'dart:async';
import 'dart:ui' show Size;

import 'package:otzaria/search/models/search_engine_types.dart';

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
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/plugins/services/plugin_text_reader_registry.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../../support/search_engine_test_init.dart';
import '../../plugins/services/plugin_text_reader_registry_test.dart' as reader;

part 'tabs_bloc_closing_cases.dart';
part 'tabs_bloc_highlight_cases.dart';
part 'tabs_bloc_open_or_focus_cases.dart';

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

  _openOrFocusTests();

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

  _closingAndSelectionTests();

  _highlightAndRecentTests();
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
