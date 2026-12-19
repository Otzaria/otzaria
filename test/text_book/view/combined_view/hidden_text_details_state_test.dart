import 'package:flutter/gestures.dart';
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

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

// רקע השורה (הדגשה, סימון קבוע) עוטף את הטקסט. אם הוספת הרקע משנה את עומק
// העץ, ה-Element של HtmlWidget נהרס ו-<details> פתוח נסגר.
const _lines = [
  '<div dir="rtl">הטקסט שלפני כן <details><summary>הצג טקסט מוסתר</summary>'
      'PAYLOAD_VISIBLE</details> המשך הטקסט...</div>',
  'שורה שנייה',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  testWidgets('הדגשת השורה אינה סוגרת טקסט מוסתר שנפתח בה', (tester) async {
    final book = TextBook(title: 'ספר בדיקה');
    final state = TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: _lines,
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
      removeNikud: false,
      visibleIndices: const [0, 1],
      selectedIndex: null,
      searchText: '',
    );
    final bloc = EmittingStubTextBookBloc(state);
    final settings = StubSettingsBloc(SettingsState.initial());
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final tab = TextBookTab(book: book, index: 0);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      tab.dispose();
      await bloc.close();
      await settings.close();
      await notes.close();
    });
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
              data: _lines,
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

    final summary = find.textContaining('הצג טקסט מוסתר', findRichText: true);
    final payload = find.textContaining('PAYLOAD_VISIBLE', findRichText: true);
    expect(payload, findsNothing, reason: 'details מתחיל סגור');
    await tester.tap(summary, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(payload, findsOneWidget, reason: 'נפתח בלחיצה על summary');
    await tester.pump(const Duration(milliseconds: 400));

    bloc.emitState(state.copyWith(highlightedLine: 0));
    await tester.pumpAndSettle();

    expect(payload, findsOneWidget, reason: 'הוספת הרקע לא סגרה את details');
  });
}
