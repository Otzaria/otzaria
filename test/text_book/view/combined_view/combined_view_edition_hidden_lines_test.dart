import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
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
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// issue #7861: 'תשובות הרמב"ם - מהדורת בלאו' במהדורת 1961 — תשובה קלב
/// (שורות 2–10) עם נוסח, ותשובה רסג (11–31) בלי. כך נטען התוכן של המהדורה.
List<String> _blauEdition() => [
  '<h1>תשובות הרמב"ם</h1>',
  'רמב"ם',
  '<h2>תשובה קלב</h2>',
  for (var i = 3; i <= 10; i++) 'קלב $i',
  '<h2>תשובה רסג</h2>',
  for (var i = 12; i <= 31; i++) '',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> pumpView(
    WidgetTester tester,
    Set<int> hidden, {
    int index = 0,
  }) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final content = _blauEdition();
    final book = TextBook(title: 'ספר בדיקה');
    final textBookBloc = StubTextBookBloc(
      TextBookLoaded(
        book: book,
        showLeftPane: false,
        content: content,
        fontSize: 18,
        showSplitView: false,
        showPageShapeView: false,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        editionHiddenLines: hidden,
        removeNikud: false,
        visibleIndices: const [0],
        selectedIndex: null,
        searchText: '',
      ),
    );
    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: book, index: index);
    addTearDown(textBookBloc.close);
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(tab.dispose);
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
          ],
          child: Scaffold(
            body: CombinedView(
              data: content,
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Set<int> shownLines(WidgetTester tester) => {
    for (final element in find.byType(SmartTextWidget).evaluate())
      (element.widget as SmartTextWidget).highlightSectionIndex!,
  };

  testWidgets('במהדורה: תשובה רסג והשורות הריקות שלה לא מוצגות', (
    tester,
  ) async {
    await pumpView(tester, {for (var i = 11; i <= 31; i++) i});
    final shown = shownLines(tester);
    expect(shown, containsAll(<int>[0, 1, 2, 3, 10]));
    expect(shown.where((line) => line >= 11), isEmpty);
  });

  testWidgets('בלי שורות מוסתרות (התצוגה הממוזגת) הכול מוצג כמו קודם', (
    tester,
  ) async {
    await pumpView(tester, const {});
    expect(shownLines(tester), containsAll(<int>[0, 2, 10, 11, 12]));
  });

  testWidgets('קפיצה לשורה מוסתרת מראה את הנוסח שלפניה, לא מסך ריק', (
    tester,
  ) async {
    await pumpView(tester, {for (var i = 11; i <= 31; i++) i}, index: 11);
    await tester.pumpAndSettle();
    final shown = shownLines(tester);
    expect(shown, contains(10));
    expect(shown.where((line) => line >= 11), isEmpty);
  });

  group('tocWithoutLines', () {
    test('מסיר רשומה מוסתרת וילדיה, ומשאיר את השאר עם אב נכון', () {
      final root = TocEntry(text: 'ספר', index: 0, level: 1);
      final a = TocEntry(text: 'קלב', index: 2, level: 2, parent: root);
      final b = TocEntry(text: 'רסג', index: 11, level: 2, parent: root);
      final b1 = TocEntry(text: 'א', index: 12, level: 3, parent: b);
      b.children = [b1];
      root.children = [a, b];

      final kept = tocWithoutLines([root], {11, 12});
      expect(kept.single.children.map((e) => e.text), ['קלב']);
      expect(kept.single.children.single.parent, same(kept.single));
      // העץ המקורי, ששמור במטמון, לא השתנה.
      expect(root.children, [a, b]);
      expect(tocWithoutLines([root], const {}), [root]);
    });
  });
}
