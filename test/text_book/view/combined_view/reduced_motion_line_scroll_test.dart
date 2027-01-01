import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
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
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/reading_toc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

/// motion30b: גלילה לשורה (`LineScrollController.scrollToLine`) קופצת ליעד
/// כשהמערכת מבקשת להפחית אנימציות (Windows "אפקטי הנפשה" כבוי, או
/// disableAnimations), כמו כל גלילה מונפשת אחרת (DD-21, q10 Q12). היעד זהה
/// ליעד של הגלילה המונפשת, גם בשורות בגבהים שונים.
const int _chapters = 30;
const int _verses = 10;
final List<String> _lines = [
  for (var chapter = 1; chapter <= _chapters; chapter++) ...[
    '<h2 id="chapter$chapter">פרק $chapter</h2>',
    for (var verse = 1; verse <= _verses; verse++)
      'פסוק $verse בפרק $chapter: ${'דברי הברית אשר צוה לכרת ' * (1 + (verse * chapter) % 7)}',
  ],
];

int _line(int chapter, int verse) => (chapter - 1) * (_verses + 1) + verse;

TextBookLoaded _state({required bool continuous}) => TextBookLoaded(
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
  loadedLineFlags: [for (final _ in _lines) true],
);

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

Future<_Fixture> _mount(WidgetTester tester, {required bool continuous}) async {
  final initial = _state(continuous: continuous);
  final bloc = _TestTextBookBloc(initial);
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
  final segments = readingSegmentsOf(fixture.bloc.state as TextBookLoaded);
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

/// גלילה של 300ms ל-[target]. מחזיר את המיקום אחרי שני פריימים בלי שעבר
/// זמן, האם הקוד שאחרי ה-await רץ אז, והמיקום הסופי.
Future<({double? early, bool ranEarly, double? landed})> _navigate(
  WidgetTester tester,
  _Fixture fixture,
  int target,
) async {
  var after = false;
  final navigation = fixture.lines
      .scrollToLine(target, duration: const Duration(milliseconds: 300))
      .then((_) => after = true);
  await tester.pump();
  await tester.pump();
  final early = _lineEdge(fixture, target);
  final ranEarly = after;
  await tester.pumpAndSettle();
  await navigation;
  expect(after, isTrue, reason: 'הקוד שאחרי הגלילה רץ');
  return (early: early, ranEarly: ranEarly, landed: _lineEdge(fixture, target));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final continuous in [false, true]) {
    testWidgets(
      'הפחתת אנימציות: גלילה לשורה קופצת ליעד של הגלילה המונפשת '
      '(רציף: $continuous)',
      (tester) async {
        final targets = [_line(4, 3), _line(9, 7), _line(2, 5)];

        final animated = await _mount(tester, continuous: continuous);
        final expected = <double?>[];
        for (final target in targets) {
          final r = await _navigate(tester, animated, target);
          expect(r.ranEarly, isFalse, reason: 'בלי הפחתה הגלילה מונפשת');
          expect(r.landed, closeTo(kReadingAnchorAlignment, 0.01));
          expected.add(r.landed);
        }

        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.pumpWidget(const SizedBox());
        final reduced = await _mount(tester, continuous: continuous);
        for (final (i, target) in targets.indexed) {
          final r = await _navigate(tester, reduced, target);
          expect(r.ranEarly, isTrue, reason: 'קפיצה: נגמרת בלי שעבר זמן');
          expect(r.early, closeTo(expected[i]!, 0.001), reason: '$target');
          expect(r.landed, closeTo(expected[i]!, 0.001), reason: '$target');
        }
      },
    );
  }
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
