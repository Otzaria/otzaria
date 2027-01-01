import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// PR #7839: the "continue to part 2" bar must appear only at the END of
/// part 1. An inline commentary card (a nested vertical list inside the
/// reading list) must not make it appear at the top of the book.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final nextButton = find.byKey(const ValueKey('split-book-next-part'));

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> pump(
    WidgetTester tester, {
    required bool expansionTiles,
    String title = 'שמואל א',
    bool cardAtEnd = false,
  }) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const lineCount = 200;
    final book = TextBook(title: title);
    final card =
        'פסוק<sup>1</sup><i class="footnote">${List.filled(600, 'הערה').join(' ')}</i>';
    final last = lineCount - 1;
    final state = TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: [
        for (var i = 0; i < lineCount; i++)
          if (i == (cardAtEnd ? last : 0)) card else 'פסוק $i',
      ],
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: false,
      activeCommentators: const ['הערות'],
      commentatorGroups: const [],
      availableCommentators: const ['הערות'],
      links: const <Link>[],
      visibleLinks: const <Link>[],
      linksByLine: const {},
      tableOfContents: const [],
      removeNikud: false,
      removePunctuation: false,
      visibleIndices: List.generate(lineCount, (i) => i),
      selectedIndex: cardAtEnd ? last : 0,
      selectedIndices: {cardAtEnd ? last : 0},
      searchText: '',
      searchMode: SearchMode.exact,
      isTanach: true,
    );
    final textBookBloc = StubTextBookBloc(state);
    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: book, index: 0, blocOverride: textBookBloc);
    final tabsBloc = StubTabsBloc(
      const TabsState(tabs: [], currentTabIndex: 0).copyWith(tabs: [tab]),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await textBookBloc.close();
      await personalNotesBloc.close();
      await settingsBloc.close();
      await tabsBloc.close();
      tab.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('he', 'IL'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('he', 'IL')],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: Scaffold(
            body: CombinedView(
              data: state.content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: expansionTiles,
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('control: no inline card -> no next-part bar at top of book', (
    tester,
  ) async {
    await pump(tester, expansionTiles: false);
    expect(nextButton, findsNothing);
  });

  testWidgets(
    'inline commentary card at top of שמואל א must not show "המשך לשמואל ב"',
    (tester) async {
      await pump(tester, expansionTiles: true);
      // the inline card of line 0 is shown (nested vertical list)
      final scrollables = find.byType(Scrollable);
      expect(scrollables, findsNWidgets(2)); // reading list + inline card
      final outer = tester.state<ScrollableState>(scrollables.first).position;
      final inner = tester.state<ScrollableState>(scrollables.last).position;
      expect(nextButton, findsNothing);
      // The reader scrolls inside the commentary card to read the rest of it.
      var framesWithBar = 0;
      for (var i = 1; i <= 10; i++) {
        inner.jumpTo(inner.maxScrollExtent * i / 10);
        await tester.pump();
        if (nextButton.evaluate().isNotEmpty) framesWithBar++;
      }
      expect(
        framesWithBar,
        0,
        reason: 'next-part bar flashed while reading the top of part 1',
      );
      // Still at the top of a 200-line book: not at its end.
      expect(outer.extentAfter, greaterThan(1000));
      expect(
        nextButton,
        findsNothing,
        reason: 'next-part bar shown while reading the top of part 1',
      );
    },
  );

  for (final title in ['שמואל א', 'שמואל ב']) {
    testWidgets('$title: at the end of the part, scrolling the inline card '
        'keeps the bars as they are', (tester) async {
      await pump(tester, expansionTiles: true, title: title, cardAtEnd: true);
      final outer = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final previousButton = find.byKey(
        const ValueKey('split-book-previous-part'),
      );
      for (var i = 0; i < 20 && outer.position.extentAfter > 0; i++) {
        outer.position.jumpTo(outer.position.maxScrollExtent);
        await tester.pump();
      }
      final scrollables = find.byType(Scrollable);
      expect(scrollables, findsNWidgets(2)); // reading list + inline card
      final inner = tester.state<ScrollableState>(scrollables.last).position;
      final hasNext = title == 'שמואל א';
      expect(nextButton, hasNext ? findsOneWidget : findsNothing);
      expect(previousButton, findsNothing);
      var wrongFrames = 0;
      for (var i = 10; i >= 0; i--) {
        inner.jumpTo(inner.maxScrollExtent * i / 10);
        await tester.pump();
        if (nextButton.evaluate().isNotEmpty != hasNext ||
            previousButton.evaluate().isNotEmpty) {
          wrongFrames++;
        }
      }
      expect(wrongFrames, 0);
    });
  }
}
