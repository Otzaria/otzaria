import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/navigation/search_pane_base.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';

import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

Future<void> main() async {
  // sanitizeQuery/splitQueryWords מאצילים למנוע ה-Rust; הטסטים שלהם דורשים
  // את הספרייה הנייטיבית ומדולגים כשאין build זמין.
  final engineReady = await tryInitSearchEngine();

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  testWidgets('תו בודד מריץ חיפוש גם בהתאמה חלקית (issue #1546)', (
    tester,
  ) async {
    await InBookSearchPreferences.saveWholeWord(false);
    addTearDown(() => InBookSearchPreferences.saveWholeWord(false));

    final textBookBloc = _TestTextBookBloc(_loadedState());
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();

    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    final queries = <String>[];
    Future<List<TextSearchResult>> simpleSearchRunner(
      List<String> content,
      String query,
    ) async {
      queries.add(query);
      return const [];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              contentLoader: () async => ['את השמים ואת הארץ'],
              lines: LineScrollController(),
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: '',
              simpleSearchRunner: simpleSearchRunner,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'ש');
    await tester.pump(kSearchFieldDebounce + const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));

    expect(queries, ['ש']);
    expect(textBookBloc.events.whereType<UpdateSearchText>().last.text, 'ש');
  });

  testWidgets('מתג "מילים שלמות" מריץ את החיפוש מחדש ומעדכן את ההדגשה', (
    tester,
  ) async {
    await InBookSearchPreferences.saveWholeWord(false);
    addTearDown(() => InBookSearchPreferences.saveWholeWord(false));

    final textBookBloc = _TestTextBookBloc(_loadedState());
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();

    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    var searchRuns = 0;
    Future<List<TextSearchResult>> simpleSearchRunner(
      List<String> content,
      String query,
    ) async {
      searchRuns++;
      return const [];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              contentLoader: () async => ['את השמים ואת הארץ'],
              lines: LineScrollController(),
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: 'שמים',
              simpleSearchRunner: simpleSearchRunner,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // ההעדפה כבויה — המתג מתחיל במצב "חצאי מילים".
    expect(
      find.byIcon(OtzariaIcons.alef_mix_24_regular),
      findsOneWidget,
    );
    final runsBeforeToggle = searchRuns;

    await tester.tap(find.byIcon(OtzariaIcons.alef_mix_24_regular));
    await tester.pumpAndSettle();

    expect(find.byIcon(OtzariaIcons.alef_24_regular), findsOneWidget);
    expect(searchRuns, greaterThan(runsBeforeToggle));
    expect(InBookSearchPreferences.loadWholeWord(), isTrue);

    final lastUpdate = textBookBloc.events.whereType<UpdateSearchText>().last;
    expect(lastUpdate.searchWholeWord, isTrue);
  });

  testWidgets('איפוס initialQuery חיצוני מנקה תוצאות חיפוש קיימות', (
    tester,
  ) async {
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();

    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    Future<List<TextSearchResult>> simpleSearchRunner(
      List<String> content,
      String query,
    ) async {
      if (query.isEmpty) return const [];
      return [
        TextSearchResult(
          snippet: 'תוצאה עבור $query',
          index: 0,
          query: query,
          address: 'כתובת-$query',
        ),
      ];
    }

    String queryProp = '';
    late StateSetter outerSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return Scaffold(
                body: TextBookSearchView(
                  contentLoader: () async => ['אב אברהם'],
                  lines: LineScrollController(),
                  focusNode: focusNode,
                  closeLeftPaneCallback: () {},
                  initialQuery: queryProp,
                  simpleSearchRunner: simpleSearchRunner,
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.pump();

    // ההורה מחיל חיפוש דרך initialQuery
    outerSetState(() {
      queryProp = 'אב';
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('כתובת-אב'), findsOneWidget);

    // ההורה מאפס את initialQuery לריק — צריך לנקות תוצאות
    outerSetState(() {
      queryProp = '';
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('כתובת-אב'), findsNothing);
  }, skip: !engineReady);

  testWidgets('כשל טעינת תוכן בחיפוש פשוט מציג שגיאה ולא "אין תוצאות"', (
    tester,
  ) async {
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();

    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              contentLoader: () async => throw Exception('טעינה נכשלה'),
              lines: LineScrollController(),
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: '',
              simpleSearchRunner: (content, query) async => const [],
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.enterText(find.byType(TextField), 'אב');
    await tester.pump(kSearchFieldDebounce + const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text(TextBookMessages.searchContentLoadFailed), findsWidgets);
    expect(find.text('אין תוצאות'), findsNothing);
  });

  testWidgets(
    'didUpdateWidget מונע חיפוש כפול בהד הקלדה אך מריץ על שינוי חיצוני',
    (tester) async {
      final textBookBloc = _TestTextBookBloc(_loadedState());
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final focusNode = FocusNode();

      addTearDown(textBookBloc.close);
      addTearDown(settingsBloc.close);
      addTearDown(focusNode.dispose);
      addTearDown(resetSectionSearchWorkerForTesting);

      int runnerCalls = 0;
      final List<String> queriesSeen = [];
      Future<List<TextSearchResult>> simpleSearchRunner(
        List<String> content,
        String query,
      ) async {
        runnerCalls++;
        queriesSeen.add(query);
        if (query.isEmpty) return const [];
        return [
          TextSearchResult(
            snippet: 'תוצאה עבור $query',
            index: 0,
            query: query,
            address: 'כתובת-$query',
          ),
        ];
      }

      String queryProp = '';
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return Scaffold(
                  body: TextBookSearchView(
                    contentLoader: () async => ['אב אברהם'],
                    lines: LineScrollController(),
                    focusNode: focusNode,
                    closeLeftPaneCallback: () {},
                    initialQuery: queryProp,
                    simpleSearchRunner: simpleSearchRunner,
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.pump();

      // הקלדה אמיתית → onSearchTextChanged מריץ חיפוש פעם אחת.
      // ההמתנה ארוכה מ-debounce שדה החיפוש (200ms).
      await tester.enterText(find.byType(TextField), 'אב');
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      final callsAfterTyping = runnerCalls;
      expect(callsAfterTyping, greaterThan(0));

      // ההורה בונה מחדש עם initialQuery == controller.text — הד ה-roundtrip של
      // ההקלדה דרך ה-bloc. שינוי שכבר משוקף ב-controller אסור שיריץ חיפוש נוסף.
      outerSetState(() => queryProp = 'אב');
      await tester.pump();
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      expect(
        runnerCalls,
        callsAfterTyping,
        reason: 'הד הקלדה (controller מסונכרן) לא אמור להריץ חיפוש כפול',
      );

      // שינוי חיצוני אמיתי: ה-query שונה מתוכן ה-controller → חיפוש כן רץ.
      outerSetState(() => queryProp = 'אברהם');
      await tester.pump();
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      expect(
        runnerCalls,
        callsAfterTyping + 1,
        reason: 'שינוי query חיצוני אמור להריץ חיפוש פעם אחת בלבד',
      );
      expect(queriesSeen.last, 'אברהם');
    },
    skip: !engineReady,
  );

  testWidgets('חיפוש ישן לא דורס תוצאות של חיפוש חדש יותר', (tester) async {
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();

    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    Future<List<TextSearchResult>> simpleSearchRunner(
      List<String> content,
      String query,
    ) async {
      if (query == 'אב') {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      } else if (query == 'אברהם') {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      return [
        TextSearchResult(
          snippet: 'תוצאה עבור $query',
          index: 0,
          query: query,
          address: query == 'אב' ? 'ישן' : 'חדש',
        ),
      ];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              contentLoader: () async => ['אב אברהם'],
              lines: LineScrollController(),
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: '',
              simpleSearchRunner: simpleSearchRunner,
            ),
          ),
        ),
      ),
    );

    await tester.pump();

    final textField = find.byType(TextField);

    await tester.enterText(textField, 'אב');
    await tester.pump(kSearchFieldDebounce + const Duration(milliseconds: 50));

    await tester.enterText(textField, 'אברהם');
    await tester.pump(kSearchFieldDebounce + const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('חדש'), findsOneWidget);
    expect(find.text('ישן'), findsNothing);

    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('חדש'), findsOneWidget);
    expect(find.text('ישן'), findsNothing);
  }, skip: !engineReady);

  Future<void> pumpSearchWithResults({
    required WidgetTester tester,
    required List<int> visibleIndices,
    required List<TextSearchResult> results,
  }) async {
    final textBookBloc = _TestTextBookBloc(
      _loadedState(visibleIndices: visibleIndices),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();

    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    Future<List<TextSearchResult>> simpleSearchRunner(
      List<String> content,
      String query,
    ) async {
      if (query.isEmpty) return const [];
      return results;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              contentLoader: () async => ['שורה'],
              lines: LineScrollController(),
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: '',
              simpleSearchRunner: simpleSearchRunner,
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.enterText(find.byType(TextField), 'xa');
    await tester.pump(kSearchFieldDebounce + const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets(
    'גלילה לתוצאה האחרונה כשהמיקום הנוכחי אחרי כל התוצאות',
    (tester) async {
      // visibleIndices = [1000] — אחרי כל התוצאות (0, 5, 10).
      // לפני התיקון: לא הייתה גלילה בכלל ו-_selectedSearchResultIndex
      // נשאר null. הציפייה: התוצאה האחרונה (index 2) נבחרת.
      await pumpSearchWithResults(
        tester: tester,
        visibleIndices: const [1000],
        results: [
          TextSearchResult(
            snippet: 'מוקדם',
            index: 0,
            query: 'xa',
            address: 'א',
          ),
          TextSearchResult(
            snippet: 'אמצע',
            index: 5,
            query: 'xa',
            address: 'ב',
          ),
          TextSearchResult(
            snippet: 'מאוחר',
            index: 10,
            query: 'xa',
            address: 'ג',
          ),
        ],
      );

      // אימות שכפתור "התוצאה הבאה" מנוטרל — כלומר _selectedSearchResultIndex
      // מצביע על התוצאה האחרונה.
      final nextInkWell = tester.widget<InkWell>(
        find.descendant(
          of: find.byTooltip('התוצאה הבאה'),
          matching: find.byType(InkWell),
        ),
      );
      expect(
        nextInkWell.onTap,
        isNull,
        reason: 'התוצאה הנבחרת אמורה להיות האחרונה',
      );

      final prevInkWell = tester.widget<InkWell>(
        find.descendant(
          of: find.byTooltip('התוצאה הקודמת'),
          matching: find.byType(InkWell),
        ),
      );
      expect(
        prevInkWell.onTap,
        isNotNull,
        reason: 'אמורות להיות לפחות 2 תוצאות לפני הנבחרת',
      );
    },
    skip: !engineReady,
  );

  testWidgets(
    'גלילה לתוצאה הראשונה מהמיקום הנוכחי והלאה',
    (tester) async {
      // visibleIndices = [6] — באמצע. התוצאה ב-index 10 היא הראשונה
      // מהשורה הנוכחית והלאה, ויש אחריה עוד תוצאה — כלומר
      // _selectedSearchResultIndex == 2 ולא התוצאה האחרונה.
      await pumpSearchWithResults(
        tester: tester,
        visibleIndices: const [6],
        results: [
          TextSearchResult(snippet: 'a', index: 0, query: 'xa', address: 'א'),
          TextSearchResult(snippet: 'b', index: 5, query: 'xa', address: 'ב'),
          TextSearchResult(snippet: 'c', index: 10, query: 'xa', address: 'ג'),
          TextSearchResult(snippet: 'd', index: 15, query: 'xa', address: 'ד'),
        ],
      );

      expect(
        find.text('3/4'),
        findsOneWidget,
        reason: 'התוצאה הנבחרת היא index 10, הראשונה שאינה לפני שורה 6',
      );
      final nextInkWell = tester.widget<InkWell>(
        find.descendant(
          of: find.byTooltip('התוצאה הבאה'),
          matching: find.byType(InkWell),
        ),
      );
      expect(nextInkWell.onTap, isNotNull);
    },
    skip: !engineReady,
  );

  testWidgets(
    'שמירת בחירה לפי שורה בספר כשהשאילתה משתנה',
    (tester) async {
      // משתמש בוחר תוצאה ב-line=50. לאחר עידכון שאילתה, התוצאות החדשות
      // מכילות תוצאה אחרת ב-line=50. הציפייה: הבחירה תועבר לאינדקס
      // החדש של אותה שורה (לפי זהות), לא תיתקע על האינדקס הסידורי הישן.
      final textBookBloc = _TestTextBookBloc(
        _loadedState(visibleIndices: const [0]),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final focusNode = FocusNode();

      addTearDown(textBookBloc.close);
      addTearDown(settingsBloc.close);
      addTearDown(focusNode.dispose);
      addTearDown(resetSectionSearchWorkerForTesting);

      Future<List<TextSearchResult>> simpleSearchRunner(
        List<String> content,
        String query,
      ) async {
        if (query == 'xa') {
          // 3 תוצאות, line=50 באינדקס 1.
          return [
            TextSearchResult(
              snippet: 'a',
              index: 10,
              query: 'xa',
              address: 'א',
            ),
            TextSearchResult(
              snippet: 'b',
              index: 50,
              query: 'xa',
              address: 'ב',
            ),
            TextSearchResult(
              snippet: 'c',
              index: 100,
              query: 'xa',
              address: 'ג',
            ),
          ];
        }
        if (query == 'xy') {
          // 2 תוצאות, line=50 באינדקס 0 — אותה שורה במיקום סידורי אחר.
          return [
            TextSearchResult(
              snippet: 'b',
              index: 50,
              query: 'xy',
              address: 'ב',
            ),
            TextSearchResult(
              snippet: 'd',
              index: 200,
              query: 'xy',
              address: 'ד',
            ),
          ];
        }
        return const [];
      }

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: TextBookSearchView(
                contentLoader: () async => ['שורה'],
                lines: LineScrollController(),
                focusNode: focusNode,
                closeLeftPaneCallback: () {},
                initialQuery: '',
                simpleSearchRunner: simpleSearchRunner,
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.enterText(find.byType(TextField), 'xa');
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // ניווט לתוצאה האמצעית (index 1, line=50) דרך כפתור החץ למטה.
      await tester.tap(find.byTooltip('התוצאה הבאה'));
      await tester.pump();
      // ה-ItemScrollController של הספר אינו מחובר לרשימה אמיתית בטסט;
      // ה-assertion שזורק scrollControler.scrollTo מנוטרל כאן בכוונה.
      tester.takeException();

      // עידכון השאילתה ל-'xy' — תוצאות חדשות שבהן line=50 נמצא ב-index 0.
      await tester.enterText(find.byType(TextField), 'xy');
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // התוצאה הנבחרת היא הראשונה (line=50 שנשמרה). כפתור "הקודם" מנוטרל,
      // כפתור "הבא" מאופשר.
      final prevInkWell = tester.widget<InkWell>(
        find.descendant(
          of: find.byTooltip('התוצאה הקודמת'),
          matching: find.byType(InkWell),
        ),
      );
      expect(
        prevInkWell.onTap,
        isNull,
        reason: 'הבחירה אמורה לעבור לאינדקס 0 של תוצאות xy (line=50)',
      );
    },
    skip: !engineReady,
  );

  testWidgets(
    'ניווט בחצים גולל את רשימת התוצאות כשהתוצאה הנבחרת יוצאת מהאזור הגלוי',
    (tester) async {
      // הרבה תוצאות עם כתובות ייחודיות, כך שתוצאה רחוקה לא תהיה ברנדור
      // ההתחלתי של ה-ScrollablePositionedList. ללא התיקון לחיצה על "הבא"
      // הייתה משאירה את הרשימה במקומה והתוצאה הנבחרת הייתה נשארת מחוץ
      // לאזור הגלוי.
      final results = List.generate(
        40,
        (i) => TextSearchResult(
          snippet: 'snippet $i',
          index: i,
          query: 'xa',
          address: 'קטע_$i',
        ),
      );

      await pumpSearchWithResults(
        tester: tester,
        visibleIndices: const [0],
        results: results,
      );

      // מצב התחלתי: תוצאה מרוחקת לא ברנדור.
      expect(
        find.text('קטע_30'),
        findsNothing,
        reason: 'תוצאה מרוחקת לא אמורה להיות מורנדרת בתחילה',
      );

      // ניווט קדימה עד שהבחירה מגיעה לתוצאה 30.
      final nextButton = find.byTooltip('התוצאה הבאה');
      for (var i = 0; i < 30; i++) {
        await tester.tap(nextButton);
        await tester.pump();
        // ה-ItemScrollController של הספר אינו מחובר לרשימה אמיתית בטסט.
        tester.takeException();
      }
      await tester.pump();

      // אחרי הניווט — הרשימה גוללה ותוצאה 30 גלויה.
      expect(
        find.text('קטע_30'),
        findsOneWidget,
        reason: 'הרשימה צריכה לגלול כדי שהתוצאה הנבחרת תהיה גלויה',
      );
    },
  );

  testWidgets(
    'ניווט בחצים בין תוצאות סמוכות לא מזיז את הרשימה כשהיעד כבר גלוי',
    (tester) async {
      // מעט תוצאות שכולן נכנסות לאזור הגלוי. ניווט קדימה לא אמור לקפוץ —
      // הכותרת הראשונה צריכה להישאר ברנדור באותו מיקום וויזואלי.
      final results = List.generate(
        4,
        (i) => TextSearchResult(
          snippet: 'snippet $i',
          index: i,
          query: 'xa',
          address: 'כתובת_$i',
        ),
      );

      await pumpSearchWithResults(
        tester: tester,
        visibleIndices: const [0],
        results: results,
      );

      final firstHeader = find.text('כתובת_0');
      expect(firstHeader, findsOneWidget);
      final initialTopLeft = tester.getTopLeft(firstHeader);

      await tester.tap(find.byTooltip('התוצאה הבאה'));
      await tester.pump();
      tester.takeException();
      await tester.pump();

      expect(
        find.text('כתובת_0'),
        findsOneWidget,
        reason: 'הכותרת הראשונה אמורה להישאר גלויה כשכל התוצאות בתוך הוויופורט',
      );
      expect(
        tester.getTopLeft(find.text('כתובת_0')),
        initialTopLeft,
        reason: 'אסור לגלול את רשימת התוצאות אם היעד כבר גלוי',
      );
    },
    skip: !engineReady,
  );

  testWidgets(
    'חיצים מהמקלדת מדפדפים בין התוצאות בלי לעזוב את שדה החיפוש',
    (tester) async {
      // visibleIndices = [0] → התוצאה הראשונה נבחרת אוטומטית.
      await pumpSearchWithResults(
        tester: tester,
        visibleIndices: const [0],
        results: [
          TextSearchResult(snippet: 'a', index: 0, query: 'xa', address: 'א'),
          TextSearchResult(snippet: 'b', index: 5, query: 'xa', address: 'ב'),
          TextSearchResult(snippet: 'c', index: 10, query: 'xa', address: 'ג'),
        ],
      );

      InkWell buttonInkWell(String tooltip) => tester.widget<InkWell>(
        find.descendant(
          of: find.byTooltip(tooltip),
          matching: find.byType(InkWell),
        ),
      );

      // הפוקוס נשאר בשדה מההקלדה; שני חיצים למטה מגיעים לתוצאה האחרונה.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      tester.takeException();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      tester.takeException();

      expect(
        buttonInkWell('התוצאה הבאה').onTap,
        isNull,
        reason: 'אחרי שני חיצים למטה הבחירה על התוצאה האחרונה',
      );

      // חץ למעלה חוזר אחורה — הכפתור "הבאה" שב להיות פעיל.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      tester.takeException();
      expect(buttonInkWell('התוצאה הבאה').onTap, isNotNull);

      // הפוקוס לא יצא מהשדה — אפשר להמשיך להקליד.
      expect(
        tester.binding.focusManager.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextField>(),
        isNotNull,
      );
    },
    skip: !engineReady,
  );

  testWidgets(
    'שימור בחירה מבחין בין הופעות באותה שורה לפי matchOffset',
    (tester) async {
      final textBookBloc = _TestTextBookBloc(_loadedState());
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final focusNode = FocusNode();

      addTearDown(textBookBloc.close);
      addTearDown(settingsBloc.close);
      addTearDown(focusNode.dispose);
      addTearDown(resetSectionSearchWorkerForTesting);

      Future<List<TextSearchResult>> simpleSearchRunner(
        List<String> content,
        String query,
      ) async {
        if (query == 'xa') {
          // שתי הופעות באותה שורה (50) והופעה נוספת לפניהן.
          return [
            TextSearchResult(
              snippet: 'a',
              index: 10,
              query: 'xa',
              address: 'א',
            ),
            TextSearchResult(
              snippet: 'b1',
              index: 50,
              query: 'xa',
              address: 'ב',
              matchOffset: 0,
            ),
            TextSearchResult(
              snippet: 'b2',
              index: 50,
              query: 'xa',
              address: 'ב',
              matchOffset: 30,
            ),
          ];
        }
        if (query == 'xy') {
          // רק שתי ההופעות של שורה 50 — הנבחרת (offset 30) עכשיו אחרונה.
          return [
            TextSearchResult(
              snippet: 'b1',
              index: 50,
              query: 'xy',
              address: 'ב',
              matchOffset: 0,
            ),
            TextSearchResult(
              snippet: 'b2',
              index: 50,
              query: 'xy',
              address: 'ב',
              matchOffset: 30,
            ),
          ];
        }
        return const [];
      }

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: TextBookSearchView(
                contentLoader: () async => ['שורה'],
                lines: LineScrollController(),
                focusNode: focusNode,
                closeLeftPaneCallback: () {},
                initialQuery: '',
                simpleSearchRunner: simpleSearchRunner,
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.enterText(find.byType(TextField), 'xa');
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // ניווט להופעה השנייה בשורה 50 (אינדקס 2).
      final nextButton = find.byTooltip('התוצאה הבאה');
      await tester.tap(nextButton);
      await tester.pump();
      tester.takeException();
      await tester.tap(nextButton);
      await tester.pump();
      tester.takeException();

      await tester.enterText(find.byType(TextField), 'xy');
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // הבחירה נשמרה על ההופעה עם offset 30 — האחרונה — ולכן "הבא" מנוטרל.
      // שימור לפי שורה בלבד היה בוחר את ההופעה הראשונה ומאפשר את "הבא".
      final nextInkWell = tester.widget<InkWell>(
        find.descendant(
          of: find.byTooltip('התוצאה הבאה'),
          matching: find.byType(InkWell),
        ),
      );
      expect(
        nextInkWell.onTap,
        isNull,
        reason: 'הבחירה אמורה להישמר על ההופעה עם matchOffset=30',
      );
    },
    skip: !engineReady,
  );

  testWidgets(
    'נפילה ל-closestIndex כשהשורה הנבחרת לא קיימת בתוצאות החדשות',
    (tester) async {
      // line=50 נבחר. שאילתה חדשה לא מכילה line=50 — נפילה ל-closestIndex,
      // התוצאה הראשונה מהשורה הנוכחית בספר (5) והלאה.
      final textBookBloc = _TestTextBookBloc(
        _loadedState(visibleIndices: const [5]),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final focusNode = FocusNode();

      addTearDown(textBookBloc.close);
      addTearDown(settingsBloc.close);
      addTearDown(focusNode.dispose);
      addTearDown(resetSectionSearchWorkerForTesting);

      Future<List<TextSearchResult>> simpleSearchRunner(
        List<String> content,
        String query,
      ) async {
        if (query == 'xa') {
          return [
            TextSearchResult(
              snippet: 'a',
              index: 10,
              query: 'xa',
              address: 'א',
            ),
            TextSearchResult(
              snippet: 'b',
              index: 50,
              query: 'xa',
              address: 'ב',
            ),
          ];
        }
        if (query == 'xy') {
          // אין line=50. visibleIndices=[5] → התוצאה בשורה 5 (אינדקס 0), לא
          // האינדקס הסידורי הקודם (1) ולא האחרונה.
          return [
            for (final (line, address) in const [
              (5, 'א'),
              (20, 'ב'),
              (60, 'ג'),
              (80, 'ד'),
            ])
              TextSearchResult(
                snippet: 'p$line',
                index: line,
                query: 'xy',
                address: address,
              ),
          ];
        }
        return const [];
      }

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: TextBookSearchView(
                contentLoader: () async => ['שורה'],
                lines: LineScrollController(),
                focusNode: focusNode,
                closeLeftPaneCallback: () {},
                initialQuery: '',
                simpleSearchRunner: simpleSearchRunner,
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.enterText(find.byType(TextField), 'xa');
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // ניווט ל-line=50 (אינדקס 1).
      await tester.tap(find.byTooltip('התוצאה הבאה'));
      await tester.pump();
      tester.takeException();

      await tester.enterText(find.byType(TextField), 'xy');
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // line=50 לא קיים בתוצאות xy → הבחירה עוברת לתוצאה הראשונה מהשורה
      // הנוכחית (5) והלאה.
      expect(
        find.text('1/4'),
        findsOneWidget,
        reason: 'הבחירה נפלה ל-closestIndex כי line=50 לא קיים',
      );
    },
    skip: !engineReady,
  );
  testWidgets('מונה התוצאה הנבחרת ליד החיצים מתעדכן במעבר (issue #3235)', (
    tester,
  ) async {
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();
    final navigatedLines = <int>[];
    final fractions = <double?>[];
    final lines = LineScrollController();
    // היעד, כולל מיקום ההתאמה, מתפרסם לפני הקריאה לנווט החיצוני ובלי תלות בבלוק.
    lines.externalNavigator = (line) async {
      navigatedLines.add(line);
      fractions.add(lines.position.value?.intraLineFraction);
    };

    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(lines.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    // שתי התאמות בשורה 9: לכל אחת מיקום משלה בשורה.
    Future<List<TextSearchResult>> simpleSearchRunner(
      List<String> content,
      String query,
    ) async => [
      for (final (line, offset) in const [(3, 0), (7, 0), (9, 2), (9, 80)])
        TextSearchResult(
          snippet: 'שורה $line',
          index: line,
          query: query,
          address: 'א',
          matchOffset: offset,
          lineLength: 100,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              contentLoader: () async => ['שורה'],
              lines: lines,
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: '',
              simpleSearchRunner: simpleSearchRunner,
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.enterText(find.byType(TextField), 'שורה');
    await tester.pump(kSearchFieldDebounce + const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('1/4'), findsOneWidget);

    await tester.tap(find.byTooltip('התוצאה הבאה'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('2/4'), findsOneWidget);
    expect(navigatedLines, [7]);

    for (final counter in ['3/4', '4/4']) {
      await tester.tap(find.byTooltip('התוצאה הבאה'));
      await tester.pump();
      expect(find.text(counter), findsOneWidget);
    }
    await tester.tap(find.byTooltip('התוצאה הקודמת'));
    await tester.pump();
    expect(find.text('3/4'), findsOneWidget);
    expect(navigatedLines, [7, 9, 9, 9]);
    expect(fractions[1], lessThan(fractions[2]!));
    expect(fractions[3], fractions[1]);
  });

  for (final appearance in [
    (
      name: 'בהיר',
      seed: AppSeedColors.defaultLight,
      brightness: Brightness.light,
    ),
    (name: 'כהה', seed: AppSeedColors.defaultDark, brightness: Brightness.dark),
    (name: 'לבן', seed: AppSeedColors.white, brightness: Brightness.light),
  ]) {
    for (final width in [360.0, 800.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets(
          'קיבוץ וניווט בהופעות: ${appearance.name}, RTL, $width, ×$scale '
          '(issue #3083)',
          (tester) async {
            tester.view.physicalSize = Size(width, 800);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final textBookBloc = _TestTextBookBloc(_loadedState());
            final settingsBloc = StubSettingsBloc(SettingsState.initial());
            final focusNode = FocusNode();
            final navigatedLines = <int>[];
            final lines = LineScrollController()
              ..externalNavigator = (line) async => navigatedLines.add(line);

            addTearDown(textBookBloc.close);
            addTearDown(settingsBloc.close);
            addTearDown(focusNode.dispose);
            addTearDown(lines.dispose);
            addTearDown(resetSectionSearchWorkerForTesting);

            TextSearchResult result(int line, int offset) => TextSearchResult(
              snippet: 'אבג מילה אבג',
              index: line,
              query: 'אבג',
              address: 'א',
              matchOffset: offset,
              snippetGroupOffset: offset < 40 ? 0 : 40,
            );

            await tester.pumpWidget(
              MaterialApp(
                theme: AppThemeData.light(
                  AppThemeData.createColorScheme(
                    appearance.seed,
                    appearance.brightness,
                  ),
                  compactMenuMode: false,
                  variant: AppThemeVariant.ofSeed(appearance.seed),
                ),
                builder: (context, child) => Directionality(
                  textDirection: TextDirection.rtl,
                  child: MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                ),
                home: MultiBlocProvider(
                  providers: [
                    BlocProvider<TextBookBloc>.value(value: textBookBloc),
                    BlocProvider<SettingsBloc>.value(value: settingsBloc),
                  ],
                  child: Scaffold(
                    body: TextBookSearchView(
                      contentLoader: () async => ['אבג'],
                      lines: lines,
                      focusNode: focusNode,
                      closeLeftPaneCallback: () {},
                      initialQuery: '',
                      // טקסט זהה בקבוצה אחרת באותה שורה ובשורה אחרת נשאר נפרד.
                      simpleSearchRunner: (content, query) async => [
                        result(2, 0),
                        result(2, 9),
                        result(2, 40),
                        result(5, 0),
                      ],
                    ),
                  ),
                ),
              ),
            );

            await tester.pump();
            await tester.enterText(find.byType(TextField), 'אבג');
            await tester.pump(
              kSearchFieldDebounce + const Duration(milliseconds: 50),
            );
            await tester.pump(const Duration(milliseconds: 100));

            expect(find.byType(NavTreeContentRow), findsNWidgets(3));
            expect(find.text('נמצאו 4 הופעות ב־3 מקומות'), findsOneWidget);
            expect(find.text('1/4'), findsOneWidget);
            bool selected(int row) => tester
                .widgetList<NavTreeContentRow>(find.byType(NavTreeContentRow))
                .elementAt(row)
                .isSelected;
            expect(selected(0), isTrue);

            await tester.tap(find.byTooltip('התוצאה הבאה'));
            await tester.pump();
            expect(find.text('2/4'), findsOneWidget);
            expect(navigatedLines, [2]);
            expect(selected(0), isTrue);

            await tester.tap(find.byTooltip('התוצאה הבאה'));
            await tester.pump();
            expect(find.text('3/4'), findsOneWidget);
            expect(navigatedLines, [2, 2]);
            expect(selected(1), isTrue);
            expect(selected(0), isFalse);

            await tester.tap(find.byTooltip('התוצאה הבאה'));
            await tester.pump();
            expect(find.text('4/4'), findsOneWidget);
            expect(navigatedLines, [2, 2, 5]);
            expect(selected(2), isTrue);

            await tester.tap(find.byTooltip('התוצאה הקודמת'));
            await tester.pump();
            expect(find.text('3/4'), findsOneWidget);
            expect(navigatedLines, [2, 2, 5, 2]);
            expect(selected(1), isTrue);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}

TextBookLoaded _loadedState({List<int> visibleIndices = const [0]}) {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: visibleIndices,
    selectedIndex: 0,
    searchText: '',
  );
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  final List<TextBookEvent> events = [];

  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) => events.add(event));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
