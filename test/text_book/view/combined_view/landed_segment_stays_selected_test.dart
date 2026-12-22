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

/// Alt+חץ מיישר את היעד לראש התצוגה (0), מעל קו העוגן (5%), ושורה קצרה שם
/// נחשבת "שייר". הקטע שהניווט נחת בו נשאר מיקום הקריאה וגלוי גם במדידות
/// שאחרי הנחיתה (שינוי גובה של פריט אחר, טעינת קישורים, מפרשים שנפתחים מתחת
/// לקטע), כדי שהבחירה לא תתבטל ו-Alt+חץ הבא לא ידלג על קטע (issue #7261).
final List<String> _shortLines = [
  for (var i = 0; i < 300; i++) 'שורה $i בספר הבדיקה',
];

List<String> _lines = _shortLines;

TextBookLoaded _state({int? selectedIndex, List<int> visible = const [0]}) =>
    TextBookLoaded(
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });
  tearDown(() => _lines = _shortLines);

  Widget view(
    _RecordingBloc bloc,
    StubPersonalNotesBloc notes,
    StubSettingsBloc settings,
    TextBookTab tab,
  ) => MaterialApp(
    home: MultiBlocProvider(
      providers: [
        BlocProvider<TextBookBloc>.value(value: bloc),
        BlocProvider<PersonalNotesBloc>.value(value: notes),
        BlocProvider<SettingsBloc>.value(value: settings),
      ],
      child: Scaffold(
        body: CombinedView(
          data: _lines,
          openBookCallback: (_) {},
          openLeftPaneTab: (_, {searchText}) {},
          textSize: 18,
          showCommentaryAsExpansionTiles: false,
          tab: tab,
        ),
      ),
    ),
  );

  testWidgets(
    'Alt+חץ: הקטע שהניווט נחת בו נשאר בחור ונראה גם אחרי מדידה נוספת (issue #7261)',
    (tester) async {
      // תצוגה גבוהה: שורה אחת קצרה מ-5% מהגובה, כמו שורת פסוק במסך רגיל.
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final initial = _state();
      final bloc = _RecordingBloc(initial);
      final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
      final settings = StubSettingsBloc(SettingsState.initial());
      final tab = TextBookTab(book: initial.book, index: 0);
      addTearDown(bloc.close);
      addTearDown(notes.close);
      addTearDown(settings.close);
      addTearDown(tab.dispose);
      await tester.pumpWidget(view(bloc, notes, settings, tab));
      await tester.pumpAndSettle();
      bloc.follow(tab.lines.position);
      final jump = tab.lines.jumpToLine(30, alignment: 0);
      await tester.pumpAndSettle();
      await jump;
      await tester.pump(const Duration(milliseconds: 200));
      bloc.emitState(
        _state(
          selectedIndex: 30,
          visible: tab.lines.position.value!.visibleLines,
        ),
      );
      await tester.pump();

      // כמו _scrollByLines: בחירת היעד וגלילה אליו בראש התצוגה.
      bloc.add(const UpdateSelectedIndex(31));
      final navigation = tab.lines.scrollToLine(
        31,
        alignment: 0,
        duration: const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      await navigation;
      await tester.pump(const Duration(milliseconds: 200));
      expect(tab.lines.position.value!.topLine, 31);

      // פריט אחר בתצוגה משנה גובה אחרי הנחיתה, והמיקום נמדד מחדש.
      _lines = [
        for (var i = 0; i < 300; i++)
          i == 36
              ? List.filled(60, 'מילה ארוכה בשורה שנטענה').join(' ')
              : _shortLines[i],
      ];
      await tester.pumpWidget(view(bloc, notes, settings, tab));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 200));

      // הבחירה לא בוטלה, והקטע הבחור הוא עדיין מיקום הקריאה (ממנו ימשיך
      // Alt+חץ הבא, בלי לדלג על קטע).
      expect(bloc.events.map((e) => e.index), [31]);
      expect((bloc.state as TextBookLoaded).selectedIndex, 31);
      final position = tab.lines.position.value!;
      expect(position.visibleLines, contains(31));
      expect(position.topLine, 31);
    },
  );
}
