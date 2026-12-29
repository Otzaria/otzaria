import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart';
import 'package:otzaria/text_book/utils/reading_segments.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/reading_toc.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

/// issue #7961 — אחרי קפיצה, המיקום הנוכחי (כותרת, tab.index, העוגן להיסטוריה)
/// הוא היעד ולא הקטע שלפניו: גם כשהיעד בסוף הספר ולא הגיע לקו העוגן, וגם כשקפיצה
/// מתוצאת חיפוש מיישרת את המילה ל-0.35 ומעליה נשארות שורות של הקטע הקודם.
const int _chapters = 30;
const int _verses = 10;

/// הפרק האחרון קצר ממסך אחד.
const int _lastVerses = 2;
final List<String> _lines = [
  for (var chapter = 1; chapter <= _chapters; chapter++) ...[
    '<h2 id="chapter$chapter">פרק $chapter</h2>',
    for (
      var verse = 1;
      verse <= (chapter == _chapters ? _lastVerses : _verses);
      verse++
    )
      'פסוק $verse בפרק $chapter: דברי הברית אשר צוה לכרת את בני ישראל '
          'בארץ מואב מלבד הברית אשר כרת אתם בחרב',
  ],
];

int _line(int chapter, int verse) => (chapter - 1) * (_verses + 1) + verse;

TextBookLoaded _state({required bool continuous}) {
  return TextBookLoaded(
    book: _NavigationBook(),
    showLeftPane: false,
    content: _lines,
    contentVersion: 1,
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    linksByLine: const {},
    tableOfContents: headerToc(_lines),
    visibleIndices: const [0],
    searchText: '',
    supportsContinuousReadingMode: true,
    continuousReadingMode: continuous,
  );
}

class _NavigationBook extends TextBook {
  _NavigationBook() : super(title: 'ספר ניווט');

  @override
  Future<List<TocEntry>> get tableOfContents async => [
    for (var chapter = 1; chapter <= _chapters; chapter++)
      TocEntry(text: 'פרק $chapter', index: _line(chapter, 0)),
  ];
}

class _Fixture {
  _Fixture(this.tab, this.bloc);
  final TextBookTab tab;
  final _TestTextBookBloc bloc;
  LineScrollController get lines => tab.lines;
}

Future<_Fixture> _mount(
  WidgetTester tester,
  TextBookLoaded initial, {
  int index = 0,
  ReadingAnchor? initialAnchor,
  bool pageShape = false,
  bool preview = false,
  bool outerScope = false,
  void Function(TextBookTab tab)? beforeMount,
}) async {
  final bloc = _TestTextBookBloc(initial);
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final settings = StubSettingsBloc(SettingsState.initial());
  final navigation = StubNavigationBloc(
    const NavigationState(currentScreen: Screen.settings),
  );
  final tab = TextBookTab(
    book: initial.book,
    index: index,
    initialReadingAnchor: initialAnchor,
  );
  addTearDown(bloc.close);
  addTearDown(notes.close);
  addTearDown(settings.close);
  addTearDown(navigation.close);
  addTearDown(tab.dispose);
  beforeMount?.call(tab);
  final view = CombinedView(
    data: initial.content,
    openBookCallback: (_) {},
    openLeftPaneTab: (_, {searchText}) {},
    textSize: 18,
    showCommentaryAsExpansionTiles: true,
    isPreviewMode: preview,
    tab: tab,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<NavigationBloc>.value(value: navigation),
        ],
        child: Scaffold(
          body: pageShape
              ? SimpleTextViewer(
                  content: initial.content,
                  fontSize: 18,
                  openBookCallback: (_) {},
                  isMainText: true,
                  lines: tab.lines,
                  tab: tab,
                )
              : outerScope
              ? LineScrollScope(controller: tab.lines, child: view)
              : view,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _Fixture(tab, bloc);
}

/// מיקום תחילת [line] בתצוגה (חלק מגובהה), או null כשאינה מוצגת.
double? _lineEdge(_Fixture fixture, int line) {
  final state = fixture.bloc.state as TextBookLoaded;
  final segments = readingSegmentsOf(state);
  final item = segments.layout.itemForLine(line);
  final position = fixture.lines.positionsListener.itemPositions.value
      .where((p) => p.index == item)
      .firstOrNull;
  if (position == null) return null;
  return lineEdgesInViewport(
    segments,
    line,
    position,
    measure: fixture.lines.itemBoxes.lineExtent,
  ).leading;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> searchJump(
    _Fixture fixture,
    WidgetTester tester,
    int line,
  ) async {
    final navigation = fixture.lines.scrollToLine(
      line,
      alignment: kSearchResultAnchorAlignment,
      intraLineFraction: 0.5,
    );
    await tester.pumpAndSettle();
    await navigation;
  }

  void expectAtTarget(_Fixture fixture, int target) {
    expect(fixture.lines.position.value?.topLine, target);
    expect(fixture.tab.index, target);
    expect(fixture.lines.captureAnchor()?.line, target);
  }

  testWidgets('מעבר למצב רציף שומר על עוגן החיפוש בתוך השורה', (
    tester,
  ) async {
    final fixture = await _mount(tester, _state(continuous: false));
    final target = _line(21, 1);
    await searchJump(fixture, tester, target);
    const fraction = 0.5;
    const alignment = kSearchResultAnchorAlignment;
    final anchor = ReadingAnchor(
      line: target,
      intraLineFraction: fraction,
      alignment: alignment,
    );
    expect(fixture.lines.captureAnchor(), anchor);

    fixture.bloc.emitForTest(_state(continuous: true));
    await tester.pumpAndSettle();

    expect(fixture.lines.captureAnchor(), anchor);
  });

  testWidgets('טורי צורת הדף נפתחים בפרק האחרון גם בלי סמן', (tester) async {
    final last = _line(_chapters, 0);
    final fixture = await _mount(
      tester,
      _state(continuous: false).copyWith(showPageShapeView: true),
      index: last,
      pageShape: true,
    );
    expect(_lineEdge(fixture, last)!, greaterThan(kReadingAnchorAlignment));
    expectAtTarget(fixture, last);
  });

  testWidgets('טאב שנפתח מעבר לסוף הספר נצמד לשורה האחרונה', (tester) async {
    final fixture = await _mount(
      tester,
      _state(continuous: false),
      index: _lines.length + 10,
    );
    expectAtTarget(fixture, _lines.length - 1);
  });

  testWidgets('עוגן שמור מעבר לסוף ספר שהתקצר נצמד לשורה האחרונה', (
    tester,
  ) async {
    final fixture = await _mount(
      tester,
      _state(continuous: false),
      initialAnchor: ReadingAnchor(line: _lines.length + 10),
    );
    expectAtTarget(fixture, _lines.length - 1);
  });

  testWidgets('ספר שכולו בתצוגה שומר על המיקום שנמדד מתחילתו', (
    tester,
  ) async {
    final content = _lines.take(4).toList();
    final fixture = await _mount(
      tester,
      _state(continuous: false).copyWith(
        content: content,
        tableOfContents: headerToc(content),
      ),
      index: 3,
    );
    expectAtTarget(fixture, 0);
  });

  test('עוגן פתיחה תקין גם בספר ריק או כשהאינדקס עם סמן חורג', () {
    final state = _state(continuous: false);
    for (final (index, expected) in [
      (-1, 0),
      (_lines.length, _lines.length - 1),
    ]) {
      final tab = TextBookTab(
        book: state.book,
        index: index,
        markerReference: 'סימן א סעיף א',
      );
      addTearDown(tab.dispose);

      expect(
        tab.openingReadingAnchor(state.copyWith(content: const [])).line,
        0,
      );
      expect(tab.openingReadingAnchor(state).line, expected);
    }
  });

  for (final continuous in [false, true]) {
    final mode = continuous ? 'רציף' : 'רגיל';
    final last = _line(_chapters, 0);

    testWidgets('טאב שנפתח בפרק האחרון, הקצר ממסך: המיקום הוא היעד ($mode)', (
      tester,
    ) async {
      final fixture = await _mount(
        tester,
        _state(continuous: continuous),
        index: last,
      );

      expect(
        _lineEdge(fixture, last)!,
        greaterThan(kReadingAnchorAlignment + 0.01),
        reason: 'סוף הספר: היעד לא מגיע לקו העוגן',
      );
      expectAtTarget(fixture, last);
    });

    testWidgets('קפיצה לפרק האחרון, הקצר ממסך: המיקום הוא היעד ($mode)', (
      tester,
    ) async {
      final fixture = await _mount(tester, _state(continuous: continuous));

      final navigation = fixture.lines.scrollToLine(last);
      await tester.pumpAndSettle();
      await navigation;

      expectAtTarget(fixture, last);
    });

    testWidgets(
      'קפיצה מתוצאת חיפוש (0.35, אמצע השורה): המיקום הוא היעד ($mode)',
      (
        tester,
      ) async {
        final fixture = await _mount(tester, _state(continuous: continuous));
        final target = _line(21, 1);

        await searchJump(fixture, tester, target);

        expect(
          _lineEdge(fixture, target),
          lessThan(kSearchResultAnchorAlignment),
        );
        expectAtTarget(fixture, target);

        // מדידה נוספת בלי גלילה (פריסה חדשה) משאירה את היעד.
        fixture.bloc.emitForTest(
          _state(continuous: continuous).copyWith(contentVersion: 2),
        );
        await tester.pumpAndSettle();
        expectAtTarget(fixture, target);
      },
    );

    testWidgets('גלילה אחרי הקפיצה מחזירה את כלל קו העוגן ($mode)', (
      tester,
    ) async {
      final fixture = await _mount(tester, _state(continuous: continuous));
      final target = _line(21, 1);
      await searchJump(fixture, tester, target);

      await tester.drag(
        find.byType(ScrollablePositionedList),
        const Offset(0, -40),
      );
      await tester.pumpAndSettle();

      final top = fixture.lines.position.value!.topLine;
      expect(top, lessThan(target), reason: 'השורה שעל קו העוגן, מעל היעד');
      expect(fixture.tab.index, top);
      expect(fixture.lines.captureAnchor()?.line, top);
    });
  }
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }
  void emitForTest(TextBookState state) => emit(state);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
