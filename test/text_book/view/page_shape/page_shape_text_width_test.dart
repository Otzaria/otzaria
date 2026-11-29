import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// הגדרת "רוחב הטקסט" חלה בצורת הדף רק כשהמתג בהגדרות צורת הדף דלוק —
/// ואז על כל תוכן הדף, ממורכז עם שוליים (issue #889, מתג מ-issue #1005).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bookTitle = 'ספר בדיקה';
  const screenWidth = 2000.0;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    // קונפיגורציה ריקה + טורים מוסתרים → אין _CommentaryPane ואין גישה ל-DB.
    await Settings.setValue<String>(
      'page_shape_book_$bookTitle',
      'left|null||right|null||bottom|null||bottomRight|null',
    );
    await Settings.setValue<bool>('page_shape_global_visibility_left', false);
    await Settings.setValue<bool>('page_shape_global_visibility_right', false);
    await Settings.setValue<bool>('page_shape_global_visibility_bottom', false);
  });

  Future<StubSettingsBloc> pumpScreen(
    WidgetTester tester, {
    required double textMaxWidth,
    bool applyTextMaxWidth = true,
    bool perBook = false,
    double? bookTextMaxWidth,
  }) async {
    await Settings.setValue<bool>(
      'page_shape_apply_text_max_width',
      applyTextMaxWidth,
    );
    tester.view.physicalSize = const Size(screenWidth, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final book = TextBook(title: bookTitle);
    final textBookBloc = StubTextBookBloc(
      _loadedState(book).copyWith(textMaxWidth: bookTextMaxWidth),
    );
    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(
      SettingsState.initial().copyWith(
        textMaxWidth: textMaxWidth,
        enablePerBookSettings: perBook,
      ),
    );
    final tab = TextBookTab(book: book, index: 0, blocOverride: textBookBloc);
    final navigationBloc = StubNavigationBloc(
      const NavigationState(currentScreen: Screen.reading),
    );
    final tabsBloc = StubTabsBloc(
      const TabsState(tabs: [], currentTabIndex: 0).copyWith(tabs: [tab]),
    );

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await textBookBloc.close();
      await personalNotesBloc.close();
      await settingsBloc.close();
      await navigationBloc.close();
      await tabsBloc.close();
      tab.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<NavigationBloc>.value(value: navigationBloc),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
            ],
            child: PageShapeScreen(openBookCallback: (_) {}, tab: tab),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return settingsBloc;
  }

  testWidgets('ללא הגבלה (0) — תוכן הדף מתפרס על כל הרוחב', (tester) async {
    await pumpScreen(tester, textMaxWidth: 0);

    final size = tester.getSize(find.byType(SimpleTextViewer));
    expect(size.width, greaterThan(screenWidth * 0.9));
  });

  testWidgets('רוחב יעד — תוכן הדף מוגבל וממורכז עם שוליים', (tester) async {
    await pumpScreen(tester, textMaxWidth: 900);

    final rect = tester.getRect(find.byType(SimpleTextViewer));
    expect(rect.width, lessThanOrEqualTo(900 + 1));
    // ממורכז: שוליים דומים משני הצדדים.
    expect((rect.left - (screenWidth - rect.right)).abs(), lessThan(40));
  });

  testWidgets('רוחב הספר חל על כל הדף וכיבוי המדיניות משעה אותו', (
    tester,
  ) async {
    final settings = await pumpScreen(
      tester,
      textMaxWidth: 900,
      bookTextMaxWidth: 600,
      perBook: true,
    );
    final viewer = find.byType(SimpleTextViewer);
    expect(tester.getSize(viewer).width, inInclusiveRange(500, 601));

    settings.emit(settings.state.copyWith(enablePerBookSettings: false));
    await tester.pumpAndSettle();
    expect(tester.getSize(viewer).width, inInclusiveRange(800, 901));

    settings.emit(settings.state.copyWith(enablePerBookSettings: true));
    await tester.pumpAndSettle();
    expect(tester.getSize(viewer).width, inInclusiveRange(500, 601));
  });

  testWidgets('רוחב מלא מפורש לספר גובר על רוחב כללי מוגבל', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      textMaxWidth: 900,
      bookTextMaxWidth: 0,
      perBook: true,
    );
    expect(
      tester.getSize(find.byType(SimpleTextViewer)).width,
      greaterThan(screenWidth * 0.9),
    );
  });

  testWidgets('ספר ללא התאמה יורש את הרוחב הכללי גם כשהשמירה מופעלת', (
    tester,
  ) async {
    await pumpScreen(tester, textMaxWidth: 900, perBook: true);
    expect(
      tester.getSize(find.byType(SimpleTextViewer)).width,
      inInclusiveRange(800, 901),
    );
  });

  testWidgets('מתג צורת הדף כבוי משעה גם רוחב שנשמר לספר', (tester) async {
    await pumpScreen(
      tester,
      textMaxWidth: 900,
      bookTextMaxWidth: 600,
      perBook: true,
      applyTextMaxWidth: false,
    );
    expect(
      tester.getSize(find.byType(SimpleTextViewer)).width,
      greaterThan(screenWidth * 0.9),
    );
  });

  testWidgets('המתג כבוי (ברירת המחדל) — ההגדרה אינה חלה על הדף', (
    tester,
  ) async {
    await pumpScreen(tester, textMaxWidth: 900, applyTextMaxWidth: false);

    final size = tester.getSize(find.byType(SimpleTextViewer));
    expect(size.width, greaterThan(screenWidth * 0.9));
  });
}

TextBookLoaded _loadedState(TextBook book) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['שורה א'],
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const <Link>[],
  visibleLinks: const <Link>[],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  removePunctuation: false,
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
  searchMode: SearchMode.exact,
);
