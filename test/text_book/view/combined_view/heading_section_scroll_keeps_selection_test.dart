import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// לחיצה על כותרת (למשל "דף כו:") מסמנת את כל הקטע שתחתיה בפס בצד.
/// גלילה שמוציאה רק את שורת הכותרת מהתצוגה, כשהקטע המסומן עדיין נראה,
/// לא מבטלת את הסימון (issue #7278).
final List<String> _lines = [
  for (var i = 0; i < 300; i++) 'שורה $i בספר הבדיקה',
];

TextBookLoaded _state({
  int? selectedIndex,
  Set<int> selectedIndices = const {},
  int? sectionEnd,
  List<int> visible = const [0],
}) => TextBookLoaded(
  book: TextBook(title: 'ספר קטעים'),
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
  visibleIndices: visible,
  selectedIndex: selectedIndex,
  selectedIndices: selectedIndices,
  selectedHeadingSectionEnd: sectionEnd,
  searchText: '',
);

/// בלוק שרושם את אירועי הבחירה, ומעדכן את visibleIndices מהמיקום הנמדד
/// באיחור של 160ms, כמו ה-debounce של הבלוק האמיתי.
class _RecordingBloc extends EmittingStubTextBookBloc {
  _RecordingBloc(super.initialState) {
    on<UpdateSelectedIndex>((event, emit) {
      events.add(event);
      emit(_state(selectedIndex: event.index, visible: _loaded.visibleIndices));
    });
  }

  final List<UpdateSelectedIndex> events = [];
  Timer? _debounce;

  TextBookLoaded get _loaded => state as TextBookLoaded;

  void follow(ValueListenable<ReadingPosition?> position) {
    position.addListener(() {
      final measured = position.value;
      if (measured == null || measured.isTarget) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 160), () {
        if (isClosed) return;
        emitState(
          _state(
            selectedIndex: _loaded.selectedIndex,
            selectedIndices: _loaded.selectedIndices,
            sectionEnd: _loaded.selectedHeadingSectionEnd,
            visible: measured.visibleLines,
          ),
        );
      });
    });
  }

  @override
  Future<void> close() {
    _debounce?.cancel();
    return super.close();
  }
}

const _heading = 30;
const _sectionEnd = 90;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<(_RecordingBloc, TextBookTab)> mount(WidgetTester tester) async {
    final initial = _state();
    final bloc = _RecordingBloc(initial);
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
    bloc.follow(tab.lines.position);
    final jump = tab.lines.jumpToLine(_heading, alignment: 0);
    await tester.pumpAndSettle();
    await jump;
    await tester.pump(const Duration(milliseconds: 200));
    final top = tab.lines.position.value!;
    expect(top.topLine, _heading);
    // הקטע ארוך מהמסך: סופו מחוץ לתצוגה.
    expect(top.visibleLines, isNot(contains(_sectionEnd)));
    // לחיצה על הכותרת: הכותרת היא העוגן, וכל הקטע מסומן.
    bloc.emitState(
      _state(
        selectedIndex: _heading,
        selectedIndices: {for (var i = _heading; i <= _sectionEnd; i++) i},
        sectionEnd: _sectionEnd,
        visible: top.visibleLines,
      ),
    );
    await tester.pump();
    return (bloc, tab);
  }

  Future<void> scrollBy(WidgetTester tester, double dy) async {
    final list = find.byType(Scrollable).first;
    await tester.drag(list, Offset(0, -dy));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('גלילה שמוציאה רק את הכותרת משאירה את הקטע מסומן (#7278)', (
    tester,
  ) async {
    final (bloc, tab) = await mount(tester);

    await scrollBy(tester, 200);
    await scrollBy(tester, 40);

    final visible = tab.lines.position.value!.visibleLines;
    expect(visible, isNot(contains(_heading)));
    expect(visible, contains(_heading + 20));
    expect(bloc.events, isEmpty);
    final state = bloc.state as TextBookLoaded;
    expect(state.selectedIndex, _heading);
    expect(state.selectedIndices, contains(_heading + 20));
  });

  testWidgets('גלילה אל מעבר לסוף הקטע מבטלת את הסימון', (tester) async {
    final (bloc, tab) = await mount(tester);

    for (var i = 0; i < 6; i++) {
      await scrollBy(tester, 500);
    }

    final visible = tab.lines.position.value!.visibleLines;
    expect(visible.every((line) => line > _sectionEnd), isTrue);
    expect(bloc.events.map((e) => e.index), [null]);
  });
}
