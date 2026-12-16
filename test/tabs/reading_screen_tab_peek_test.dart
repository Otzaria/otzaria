// issue #7246 (PR #7417, Nathaniel-260): ריחוף על החלונית הממוזערת של
// כרטיסייה מציג את תוכנה באזור הקריאה ("הצצה", כמו בשורת המשימות של Windows),
// בלי לשנות את הכרטיסייה הנוכחית ב-TabsBloc; היציאה מחזירה את התצוגה.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/pdf_headings.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/reading_screen.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:provider/provider.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_settings_bloc.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() => ReadingScreen.debugForceTouchTabs = false);
  tearDown(() {
    ReadingScreen.debugForceTouchTabs = null;
    AppWindowKeys.current.tabPeek.value = null;
  });

  Future<(TabsBloc, List<OpenedTab>, PageController)> pumpScreen(
    WidgetTester tester, {
    int tabCount = 3,
  }) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final bloc = TabsBloc(repository: _FakeTabsRepository());
    addTearDown(bloc.close);
    final tabs = [for (var i = 0; i < tabCount; i++) _tab('ספר $i')];
    addTearDown(() {
      for (final t in tabs) {
        t.dispose();
      }
    });
    bloc.emit(TabsState(tabs: List.of(tabs), currentTabIndex: 0));

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: StubSettingsBloc()),
            BlocProvider<PersonalNotesBloc>.value(
              value: _FakePersonalNotesBloc(),
            ),
            BlocProvider<TabsBloc>.value(value: bloc),
            BlocProvider<HistoryBloc>.value(value: _FakeHistoryBloc()),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: const ReadingScreen(),
        ),
      ),
    );
    await _settle(tester);
    final controller = tester
        .widget<PageView>(find.byKey(const ValueKey('normal_tab_view')))
        .controller!;
    return (bloc, tabs, controller);
  }

  /// מציג את [index] פעם אחת, כמו מעבר רגיל של המשתמש, כדי שתוכנו יצויר.
  Future<void> visit(WidgetTester tester, TabsBloc bloc, int index) async {
    bloc.emit(bloc.state.copyWith(currentTabIndex: index));
    await _settle(tester);
  }

  testWidgets('הצצה מציגה את הכרטיסייה בלי להחליף אותה, ויציאה מחזירה', (
    tester,
  ) async {
    final (bloc, tabs, controller) = await pumpScreen(tester);
    await visit(tester, bloc, 2);
    await visit(tester, bloc, 0);
    expect(controller.page, 0);

    final peek = AppWindowKeys.current.tabPeek;
    peek.value = tabs[2];
    await _settle(tester);
    expect(controller.page, 2, reason: 'התוכן של הכרטיסייה המוצצת מוצג');
    expect(bloc.state.currentTabIndex, 0, reason: 'הכרטיסייה הנוכחית לא משתנה');

    peek.value = null;
    await _settle(tester);
    expect(controller.page, 0, reason: 'היציאה מחזירה לכרטיסייה הנוכחית');
    expect(bloc.state.currentTabIndex, 0);
  });

  testWidgets('כרטיסייה שתוכנה מעולם לא צויר אינה מתעוררת בהצצה', (
    tester,
  ) async {
    final (bloc, tabs, controller) = await pumpScreen(tester);
    AppWindowKeys.current.tabPeek.value = tabs[2];
    await _settle(tester);
    expect(controller.page, 0, reason: 'מוצגת רק החלונית הממוזערת עם השם');
    expect(
      AppWindowKeys.current.tabContentBoundaries
          .maybeKeyFor(tabs[2])
          ?.currentContext,
      isNull,
      reason: 'התוכן שלה לא נבנה',
    );
  });

  testWidgets('לחיצה בזמן הצצה עוברת לכרטיסייה ונשארת בה', (tester) async {
    final (bloc, tabs, controller) = await pumpScreen(tester);
    await visit(tester, bloc, 1);
    await visit(tester, bloc, 0);

    final peek = AppWindowKeys.current.tabPeek;
    peek.value = tabs[1];
    await _settle(tester);
    expect(controller.page, 1);

    // כמו בחלונית: קודם המעבר, ואז סיום ההצצה (החלונית נסגרת).
    bloc.emit(bloc.state.copyWith(currentTabIndex: 1));
    peek.value = null;
    await _settle(tester);
    expect(controller.page, 1);
    expect(bloc.state.currentTabIndex, 1);
  });
}

PdfCommentatorsTab _tab(String title) {
  final sourceTab = PdfBookTab(
    book: PdfBook(title: title, path: '/tmp/$title.pdf'),
    pageNumber: 1,
  );
  sourceTab.pdfHeadings = PdfHeadings(
    bookTitle: title,
    headingsMap: {'פרק א': 1},
  );
  sourceTab.currentTitle.value = 'פרק א';
  sourceTab.currentTextLineNumber = 1;
  sourceTab.currentTextLineNumberEnd = 9;
  return PdfCommentatorsTab(sourceTab: sourceTab);
}

class _FakeTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isMethod) {
      final name = invocation.memberName.toString();
      if (name.contains('save') ||
          name.contains('remap') ||
          name.contains('flush')) {
        return Future<void>.value();
      }
      if (name.contains('loadTabs')) return <OpenedTab>[];
      if (name.contains('loadCurrentTabIndex')) return 0;
    }
    return null;
  }
}

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  _FakeHistoryBloc() : super(HistoryInitial()) {
    on<HistoryEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc()
    : super(
        const PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
