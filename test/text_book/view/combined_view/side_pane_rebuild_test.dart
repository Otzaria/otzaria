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
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// בחירת שורה בקורא בונה מחדש רק את הפריטים שהבחירה בהם השתנתה, ולא את כל
/// השורות הגלויות (perf2, Refs #1692).
final List<String> _lines = [
  for (var i = 0; i < 100; i++) 'שורה $i בספר הבדיקה',
];

TextBookLoaded _state({bool showLeftPane = false, int? highlightedLine}) =>
    TextBookLoaded(
      book: TextBook(title: 'ספר חלונית'),
      showLeftPane: showLeftPane,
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
      highlightedLine: highlightedLine,
      searchText: '',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<EmittingStubTextBookBloc> mount(
    WidgetTester tester, {
    TextBookLoaded? state,
    ValueNotifier<double>? width,
    StubSettingsBloc? settingsBloc,
  }) async {
    final initial = state ?? _state();
    final bloc = EmittingStubTextBookBloc(initial);
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final settings = settingsBloc ?? StubSettingsBloc(SettingsState.initial());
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
            body: ValueListenableBuilder<double>(
              valueListenable: width ?? ValueNotifier(800),
              builder: (_, w, child) => Align(
                alignment: Alignment.topRight,
                child: SizedBox(width: w, child: child),
              ),
              child: CombinedView(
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

  testWidgets('פתיחת חלונית הצד אינה בונה מחדש את שורות הקורא', (
    tester,
  ) async {
    final bloc = await mount(tester);
    expect(find.byType(SmartTextWidget).evaluate().length, greaterThan(10));

    final opened = await countLineBuilds(() async {
      await emit(tester, bloc, _state(showLeftPane: true));
    });
    expect(opened, 0);

    final closed = await countLineBuilds(() async {
      await emit(tester, bloc, _state());
    });
    expect(closed, 0);
  });

  testWidgets('שינוי רוחב הקורא מתאים את השורות בלי לבנות אותן מחדש', (
    tester,
  ) async {
    final width = ValueNotifier<double>(800);
    addTearDown(width.dispose);
    await mount(tester, width: width);
    final line = find.byType(SmartTextWidget).first;
    expect(tester.getSize(line).width, greaterThan(600));

    final builds = await countLineBuilds(() async {
      width.value = 500;
      await tester.pump();
      await tester.pump();
    });
    expect(builds, 0);
    expect(tester.getSize(line).width, lessThanOrEqualTo(500));
  });

  testWidgets('שמירת רוחב חלוניות הצד אינה בונה מחדש את הקורא', (
    tester,
  ) async {
    final settings = _EmittingSettingsBloc();
    await mount(tester, settingsBloc: settings);
    final line = find.byType(SmartTextWidget).first;
    expect(tester.widget<SmartTextWidget>(line).settings.fontWeight, isNull);

    final builds = await countLineBuilds(() async {
      settings.emitState(settings.state.copyWith(sidebarWidth: 350));
      await tester.pumpAndSettle();
      settings.emitState(settings.state.copyWith(commentaryPaneWidth: 400));
      await tester.pumpAndSettle();
    });
    expect(builds, 0);

    settings.emitState(
      settings.state.copyWith(sidebarWidth: 360, fontBold: true),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SmartTextWidget>(line).settings.fontWeight,
      FontWeight.bold,
    );
  });

  testWidgets('שינוי שאינו רוחב עדיין בונה את כל השורות הגלויות', (
    tester,
  ) async {
    final bloc = await mount(tester);
    final visible = find.byType(SmartTextWidget).evaluate().length;

    final builds = await countLineBuilds(() async {
      await emit(tester, bloc, _state(showLeftPane: true, highlightedLine: 6));
    });
    expect(builds, greaterThanOrEqualTo(visible));
  });
}

class _EmittingSettingsBloc extends StubSettingsBloc {
  void emitState(SettingsState state) => emit(state);
}
