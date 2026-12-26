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
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// issue #7861: 'תשובות הרמב"ם - מהדורת בלאו' במהדורת 1961 בצורת הדף — תשובה
/// קלב (שורות 2–10) עם נוסח, ותשובה רסג (11–31) בלי.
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

  Future<void> pumpViewer(
    WidgetTester tester,
    Set<int> hidden, {
    bool isMainText = true,
  }) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final content = _blauEdition();
    final textBookBloc = StubTextBookBloc(
      TextBookLoaded(
        book: TextBook(title: 'ספר בדיקה'),
        showLeftPane: false,
        content: content,
        fontSize: 18,
        showSplitView: false,
        showPageShapeView: true,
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
    addTearDown(textBookBloc.close);
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);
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
            body: SimpleTextViewer(
              content: content,
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: isMainText,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  bool shows(String text) => find
      .byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText() == text,
      )
      .evaluate()
      .isNotEmpty;

  testWidgets('צורת הדף במהדורה: תשובה רסג לא מוצגת, תשובה קלב כן', (
    tester,
  ) async {
    await pumpViewer(tester, {for (var i = 11; i <= 31; i++) i});
    expect(shows('תשובה קלב'), isTrue);
    expect(shows('קלב 10'), isTrue);
    expect(shows('תשובה רסג'), isFalse);
  });

  testWidgets('בלי מהדורה, או בעמודת מפרש, הכול מוצג כמו קודם', (
    tester,
  ) async {
    await pumpViewer(tester, const {});
    expect(shows('תשובה רסג'), isTrue);
    await pumpViewer(tester, {
      for (var i = 11; i <= 31; i++) i,
    }, isMainText: false);
    expect(shows('תשובה רסג'), isTrue);
  });
}
