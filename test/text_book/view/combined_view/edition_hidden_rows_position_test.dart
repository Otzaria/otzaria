import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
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

/// issue #7861 אחרי #8031: במהדורה חלקית קטע בלי נוסח המהדורה בנוי בגובה
/// אפס. שורה כזו אינה מצוירת, ולכן לעולם אינה המיקום הנוכחי (כותרת, tab.index,
/// העוגן להיסטוריה ולמעבר תצוגה) — גם כשהקצה שלה, בגובה אפס, יושב על קו העוגן.
const int _chapters = 30;
const int _verses = 10;

/// פרק 15 כולו (כותרת ופסוקים) אינו במהדורה.
const int _hiddenChapter = 15;

final List<String> _lines = [
  for (var chapter = 1; chapter <= _chapters; chapter++) ...[
    '<h2 id="chapter$chapter">פרק $chapter</h2>',
    for (var verse = 1; verse <= _verses; verse++)
      'פסוק $verse בפרק $chapter: דברי הברית אשר צוה לכרת את בני ישראל '
          'בארץ מואב מלבד הברית אשר כרת אתם בחרב',
  ],
];

int _line(int chapter, int verse) => (chapter - 1) * (_verses + 1) + verse;

final Set<int> _hidden = {
  for (var verse = 0; verse <= _verses; verse++) _line(_hiddenChapter, verse),
};

/// השורה המצוירת הראשונה אחרי הקטע המוסתר.
final int _afterHidden = _line(_hiddenChapter + 1, 0);

TextBookLoaded _state({required bool continuous}) => TextBookLoaded(
  book: TextBook(title: 'ספר מהדורה'),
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
  tableOfContents: tocWithoutLines(headerToc(_lines), _hidden),
  editionHiddenLines: _hidden,
  visibleIndices: const [0],
  searchText: '',
  supportsContinuousReadingMode: true,
  continuousReadingMode: continuous,
);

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
              : CombinedView(
                  data: initial.content,
                  openBookCallback: (_) {},
                  openLeftPaneTab: (_, {searchText}) {},
                  textSize: 18,
                  showCommentaryAsExpansionTiles: true,
                  tab: tab,
                ),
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

  Future<void> jump(_Fixture fixture, WidgetTester tester, int line) async {
    final navigation = fixture.lines.scrollToLine(line);
    await tester.pumpAndSettle();
    await navigation;
  }

  /// המיקום — מכל שלושת המקורות — הוא [expected], שורה מצוירת.
  void expectAt(_Fixture fixture, int expected) {
    expect(_hidden, isNot(contains(expected)));
    expect(fixture.lines.position.value?.topLine, expected);
    expect(fixture.tab.index, expected);
    expect(fixture.lines.captureAnchor()?.line, expected);
  }

  for (final continuous in [false, true]) {
    final mode = continuous ? 'רציף' : 'רגיל';

    testWidgets('הקטע המוסתר בגובה אפס, והשורה שאחריו על קו העוגן ($mode)', (
      tester,
    ) async {
      final fixture = await _mount(tester, _state(continuous: continuous));
      await jump(fixture, tester, _afterHidden);

      final edge = _lineEdge(fixture, _afterHidden)!;
      expect(edge, closeTo(kReadingAnchorAlignment, 0.01));
      final segments = readingSegmentsOf(fixture.bloc.state as TextBookLoaded);
      final hiddenItems = {
        for (final line in _hidden) segments.layout.itemForLine(line),
      };
      final positions = fixture.lines.positionsListener.itemPositions.value
          .where((p) => hiddenItems.contains(p.index))
          .toList();
      expect(positions, hasLength(hiddenItems.length));
      for (final p in positions) {
        expect(p.itemTrailingEdge, p.itemLeadingEdge, reason: 'גובה אפס');
        expect(p.itemLeadingEdge, closeTo(edge, 0.01), reason: 'על קו העוגן');
      }
      expectAt(fixture, _afterHidden);
    });

    for (final (name, target) in [
      ('כותרת', _line(_hiddenChapter, 0)),
      ('פסוק', _line(_hiddenChapter, 5)),
      ('פסוק אחרון', _line(_hiddenChapter, _verses)),
    ]) {
      testWidgets('קפיצה ל$name מוסתר: המיקום הוא השורה שעל קו העוגן ($mode)', (
        tester,
      ) async {
        final fixture = await _mount(tester, _state(continuous: continuous));
        await jump(fixture, tester, target);

        expect(
          _lineEdge(fixture, _afterHidden)!,
          closeTo(kReadingAnchorAlignment, 0.01),
        );
        expectAt(fixture, _afterHidden);
      });
    }

    testWidgets('שורה מוסתרת על קו העוגן אחרי גלילה (בלי יעד שנחת) ($mode)', (
      tester,
    ) async {
      final fixture = await _mount(tester, _state(continuous: continuous));
      await jump(fixture, tester, _afterHidden);
      final list = find.byType(ScrollablePositionedList);
      await tester.drag(list, const Offset(0, -60));
      await tester.pumpAndSettle();
      await tester.drag(list, const Offset(0, 60));
      await tester.pumpAndSettle();

      expect(
        _lineEdge(fixture, _afterHidden)!,
        closeTo(kReadingAnchorAlignment, 0.01),
      );
      expectAt(fixture, _afterHidden);
    });

    testWidgets('טאב שנפתח בשורה מוסתרת ($mode)', (tester) async {
      final fixture = await _mount(
        tester,
        _state(continuous: continuous),
        index: _line(_hiddenChapter, 3),
      );
      expectAt(fixture, _afterHidden);
    });

    testWidgets('עוגן שמור על שורה מוסתרת ($mode)', (tester) async {
      final fixture = await _mount(
        tester,
        _state(continuous: continuous),
        initialAnchor: ReadingAnchor(line: _line(_hiddenChapter, 3)),
      );
      expectAt(fixture, _afterHidden);
    });

    testWidgets('חזרה (goBack) אחרי קפיצה לשורה מוסתרת ($mode)', (
      tester,
    ) async {
      final fixture = await _mount(tester, _state(continuous: continuous));
      await jump(fixture, tester, _line(_hiddenChapter, 0));
      await jump(fixture, tester, _line(25, 1));
      expect(
        fixture.lines.history.value.back?.line,
        _afterHidden,
        reason: 'נקודת החזרה היא מה שהיה מצויר על קו העוגן',
      );

      final back = fixture.lines.goBack();
      await tester.pumpAndSettle();
      await back;

      expectAt(fixture, _afterHidden);
    });

    testWidgets('חזרה לנקודה שמורה על שורה מוסתרת ($mode)', (tester) async {
      final fixture = await _mount(tester, _state(continuous: continuous));
      // היסטוריה שנשמרה בתצוגה הממוזגת, שבה השורה מצוירת.
      fixture.lines.restoreHistory({
        'back': [ReadingAnchor(line: _line(_hiddenChapter, 4)).toJson()],
        'forward': const <Object>[],
      });
      expect(fixture.lines.history.value.back, isNotNull);

      final back = fixture.lines.goBack();
      await tester.pumpAndSettle();
      await back;

      expectAt(fixture, _afterHidden);
    });

    testWidgets('מעבר בין רגיל לרציף אחרי קפיצה לשורה מוסתרת ($mode)', (
      tester,
    ) async {
      final fixture = await _mount(tester, _state(continuous: continuous));
      await jump(fixture, tester, _line(_hiddenChapter, 2));

      fixture.bloc.emitForTest(_state(continuous: !continuous));
      await tester.pumpAndSettle();
      expectAt(fixture, _afterHidden);

      fixture.bloc.emitForTest(_state(continuous: continuous));
      await tester.pumpAndSettle();
      expectAt(fixture, _afterHidden);
    });
  }

  testWidgets('צורת הדף: טאב שנפתח בשורה מוסתרת', (tester) async {
    final fixture = await _mount(
      tester,
      _state(continuous: false).copyWith(showPageShapeView: true),
      index: _line(_hiddenChapter, 3),
      pageShape: true,
    );
    expectAt(fixture, _afterHidden);
  });

  testWidgets('צורת הדף: קפיצה לשורה מוסתרת', (tester) async {
    final fixture = await _mount(
      tester,
      _state(continuous: false).copyWith(showPageShapeView: true),
      pageShape: true,
    );
    await jump(fixture, tester, _line(_hiddenChapter, 0));
    expectAt(fixture, _afterHidden);
  });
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
