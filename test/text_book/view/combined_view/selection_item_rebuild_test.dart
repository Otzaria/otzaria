import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/text_book/view/widgets/selection_gutter_painter.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// בחירת שורה בקורא בונה מחדש רק את הפריטים שהבחירה בהם השתנתה, ולא את כל
/// השורות הגלויות (perf2, Refs #1692).
final List<String> _lines = [
  for (var i = 0; i < 100; i++) 'שורה $i בספר הבדיקה',
];

TextBookLoaded _state({int? selectedIndex, int? highlightedLine}) =>
    TextBookLoaded(
      book: TextBook(title: 'ספר בחירה'),
      showLeftPane: false,
      content: _lines,
      fontSize: 18,
      showSplitView: true,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      linksByLine: const {},
      tableOfContents: const [],
      visibleIndices: const [0],
      selectedIndex: selectedIndex,
      selectedIndices: {?selectedIndex},
      highlightedLine: highlightedLine,
      searchText: '',
    );

/// מחיל בחירת שורה כמו הבלוק האמיתי, כדי שלחיצה תגיע עד לקורא.
class _SelectingTextBookBloc extends EmittingStubTextBookBloc {
  _SelectingTextBookBloc(super.initialState) {
    on<UpdateSelectedIndex>((event, emit) {
      final current = state as TextBookLoaded;
      emit(
        current.copyWith(
          selectedIndex: event.index,
          clearSelectedIndex: event.index == null,
          selectedIndices: {?event.index},
        ),
      );
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<EmittingStubTextBookBloc> mount(
    WidgetTester tester, {
    TextBookLoaded? state,
    bool selecting = false,
  }) async {
    final initial = state ?? _state();
    final bloc = selecting
        ? _SelectingTextBookBloc(initial)
        : EmittingStubTextBookBloc(initial);
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final settings = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: initial.book, index: 0);
    addTearDown(bloc.close);
    addTearDown(notes.close);
    addTearDown(settings.close);
    addTearDown(tab.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: Scaffold(
            body: CombinedView(
              data: initial.content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: false,
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return bloc;
  }

  /// ההחלפה מגיעה לקורא בפריים שאחרי ה-emit.
  Future<void> emit(
    WidgetTester tester,
    EmittingStubTextBookBloc bloc,
    TextBookLoaded state,
  ) async {
    bloc.emitState(state);
    await tester.pump();
    await tester.pump();
  }

  /// מספר בניות [SmartTextWidget] בזמן [body].
  Future<int> countLineBuilds(Future<void> Function() body) async {
    var builds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is SmartTextWidget) builds++;
    };
    try {
      await body();
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    return builds;
  }

  Finder gutterOn(int line) => find.descendant(
    of: find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is SelectionGutterPainter,
    ),
    matching: find.byWidgetPredicate(
      (w) => w is ReaderLineBlock && w.lineIndex == line,
    ),
  );

  testWidgets('לחיצת עכבר על שורה בלי בחירת טקסט אינה בונה את כל השורות', (
    tester,
  ) async {
    final bloc = await mount(tester, selecting: true);
    final visible = find.byType(SmartTextWidget).evaluate().length;
    expect(visible, greaterThan(10));

    final builds = await countLineBuilds(() async {
      await tester.tap(
        find.byType(SmartTextWidget).at(5),
        kind: PointerDeviceKind.mouse,
      );
      // לחיצה יחידה מחכה ללחיצה כפולה אפשרית לפני שהיא בוחרת את השורה.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    });
    expect((bloc.state as TextBookLoaded).selectedIndex, 5);
    expect(gutterOn(5), findsOneWidget);
    expect(builds, lessThanOrEqualTo(1));
  });

  testWidgets('בחירת שורה בונה מחדש רק את השורות שהבחירה בהן השתנתה', (
    tester,
  ) async {
    final bloc = await mount(tester);
    final visible = find.byType(SmartTextWidget).evaluate().length;
    expect(visible, greaterThan(10));

    final first = await countLineBuilds(() async {
      await emit(tester, bloc, _state(selectedIndex: 3));
    });
    expect(first, lessThanOrEqualTo(1));
    expect(gutterOn(3), findsOneWidget);

    final second = await countLineBuilds(() async {
      await emit(tester, bloc, _state(selectedIndex: 5));
    });
    expect(second, lessThanOrEqualTo(2));
    expect(gutterOn(5), findsOneWidget);
    expect(gutterOn(3), findsNothing);

    final cleared = await countLineBuilds(() async {
      await emit(tester, bloc, _state());
    });
    expect(cleared, lessThanOrEqualTo(1));
    expect(gutterOn(5), findsNothing);
  });

  testWidgets('בחירת שורת הגבול מעדכנת את הסמן בפריט השכן', (tester) async {
    final initial = _state(selectedIndex: 2).copyWith(
      continuousReadingMode: true,
      tableOfContents: [TocEntry(text: 'כותרת', index: 2)],
      selectedIndices: {0, 2},
    );
    final bloc = await mount(tester, state: initial);
    final neighbor = find.ancestor(
      of: gutterOn(2),
      matching: find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is SelectionGutterPainter,
      ),
    );
    bool joinsPrevious() =>
        (tester.widget<CustomPaint>(neighbor).painter!
                as SelectionGutterPainter)
            .joinTop;

    expect(joinsPrevious(), isFalse);
    await emit(tester, bloc, initial.copyWith(selectedIndices: {0, 1, 2}));
    expect(joinsPrevious(), isTrue);
    await emit(tester, bloc, initial);
    expect(joinsPrevious(), isFalse);
  });

  testWidgets('שינוי שאינו בחירה עדיין בונה את כל השורות הגלויות', (
    tester,
  ) async {
    final bloc = await mount(tester);
    await emit(tester, bloc, _state(selectedIndex: 3));
    final visible = find.byType(SmartTextWidget).evaluate().length;

    final builds = await countLineBuilds(() async {
      await emit(tester, bloc, _state(selectedIndex: 3, highlightedLine: 6));
    });
    expect(builds, greaterThanOrEqualTo(visible));
    expect(gutterOn(3), findsOneWidget);
  });

  testWidgets('גלילה משחררת פריטי קורא שיצאו מהעץ גם בלי שינוי בחירה', (
    tester,
  ) async {
    final bloc = await mount(tester);
    final initial = bloc.state;
    final list = tester.widget<ScrollablePositionedList>(
      find.byType(ScrollablePositionedList),
    );
    final firstItem = find.byWidgetPredicate(
      (widget) => widget is ReaderItemBox && widget.item == 0,
    );
    final original = tester.widget<ReaderItemBox>(firstItem);

    list.itemScrollController!.jumpTo(index: 90);
    await tester.pumpAndSettle();
    expect(firstItem, findsNothing);

    list.itemScrollController!.jumpTo(index: 0);
    await tester.pumpAndSettle();
    expect(bloc.state, same(initial));
    expect(tester.widget<ReaderItemBox>(firstItem), isNot(same(original)));
  });

  testWidgets('בחירה שמגיעה עם החלפת קישור מעדכנת גם שורה מחוץ לבחירה', (
    tester,
  ) async {
    Link link(String path) => Link(
      heRef: '',
      index1: 1,
      path2: path,
      index2: 1,
      connectionType: 'reference',
      start: 0,
      end: 4,
    );
    final before = link('first');
    final after = link('second');
    final initial = _state().copyWith(
      links: [before],
      linksByLine: {
        1: [before],
      },
    );
    final bloc = await mount(tester, state: initial);
    final firstLine = find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is ReaderLineBlock && widget.lineIndex == 0,
      ),
      matching: find.byType(SmartTextWidget),
    );
    String html() => tester.widget<SmartTextWidget>(firstLine).text;
    expect(html(), contains('path=first&'));

    await emit(
      tester,
      bloc,
      initial.copyWith(
        selectedIndex: 3,
        selectedIndices: {3},
        links: [after],
        linksByLine: {
          1: [after],
        },
      ),
    );
    expect(html(), contains('path=second&'));
    expect(gutterOn(3), findsOneWidget);
  });
}
