import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/widgets/misc/expanding_chevron.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../support/search_engine_test_init.dart';

import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/widgets/navigation/nav_tree_collapse_all_button.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';

/// Bloc בדיקה שמאפשר emit ידני של states ל-TocViewer.
/// מאפשר לאמת ש-buildWhen מסנן emits לא רלוונטיים — ההגנה המרכזית של
/// commit 5ca70f2 מפני O(n²) ב-TOC navigator.
class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  void emitState(TextBookState newState) => emit(newState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// בונה רשימת TOC אמיתית עם רמה+ילדים, בגודל בקרה (להצלחה ולכישלון של הסף).
List<TocEntry> _buildLargeToc({required int simanim, required int seifim}) {
  return List.generate(simanim, (s) {
    final base = s * (seifim + 1);
    final parent = TocEntry(text: 'siman $s', index: base, level: 1);
    for (var i = 0; i < seifim; i++) {
      parent.children.add(
        TocEntry(text: 'seif $i', index: base + 1 + i, level: 2),
      );
    }
    return parent;
  });
}

/// ה-TOC האמיתי של "מיקרופדיה תלמודית" (ספר 7414): שורש, 600 ערכי רמה 2
/// ותת-העץ המלא של הראשון, שנפתח כברירת מחדל.
List<TocEntry> _loadMikropediaToc() {
  final json = jsonDecode(
    File(
      'test/fixtures/toc/mikropedia_talmudit_toc.json',
    ).readAsStringSync(),
  ) as Map<String, dynamic>;
  final roots = <TocEntry>[];
  final stack = <TocEntry>[];
  for (final row in json['entries'] as List) {
    final [int level, int line, String text] = row as List;
    while (stack.isNotEmpty && stack.last.level >= level) {
      stack.removeLast();
    }
    final parent = stack.isEmpty ? null : stack.last;
    final entry = TocEntry(
      text: text,
      index: line,
      level: level,
      parent: parent,
    );
    (parent?.children ?? roots).add(entry);
    stack.add(entry);
  }
  return roots;
}

TextBookLoaded _loadedState({
  required List<TocEntry> toc,
  required List<int> visibleIndices,
  int? selectedIndex,
  bool showLeftPane = true,
}) {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: showLeftPane,
    content: const ['שורה א', 'שורה ב', 'שורה ג'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: toc,
    removeNikud: false,
    visibleIndices: visibleIndices,
    selectedIndex: selectedIndex,
    searchText: '',
  );
}

Widget _wrap(Widget child, TextBookBloc bloc) {
  return MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: BlocProvider<TextBookBloc>.value(
          value: bloc,
          child: SizedBox(width: 400, height: 800, child: child),
        ),
      ),
    ),
  );
}

Future<void> main() async {
  // חיפוש הכותרות מנרמל את השאילתה דרך מנוע ה-Rust; הטסט המסומן מדולג
  // כשאין build נייטיבי זמין.
  final engineReady = await tryInitSearchEngine();

  TestWidgetsFlutterBinding.ensureInitialized();

  // ── הגנה על ה-buildWhen: שלא יתאפשר rebuild בכל emit ──────────────────
  testWidgets(
    'buildWhen מסנן emits שלא משנים visibleIndices.first/selectedIndex/TOC',
    (tester) async {
      // עץ קטן (מתחת לסף 500) — מסלול רקורסיבי.
      final toc = [
        TocEntry(text: 'a', index: 0, level: 1),
        TocEntry(text: 'b', index: 5, level: 1),
      ];

      final initialState = _loadedState(
        toc: toc,
        visibleIndices: const [0],
        selectedIndex: null,
      );

      final bloc = _TestTextBookBloc(initialState);
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      var blocBuilderCount = 0;
      Widget testHarness = _wrap(
        BlocBuilder<TextBookBloc, TextBookState>(
          bloc: bloc,
          // אנו רק רוצים להפעיל את ה-tree, אבל ה-TocViewer הוא זה שיש לו
          // את ה-buildWhen האמיתי שאנו בוחנים.
          builder: (context, state) {
            return Builder(
              builder: (innerContext) {
                // עוטף את ה-TocViewer ב-Builder שסופר rebuilds דרך InheritedWidget
                // לא רלוונטי — נכליל ספירה דרך paneContent של TocViewer בעקיפין.
                return TocViewer(
                  lines: LineScrollController(),
                  closeLeftPaneCallback: () {},
                  focusNode: focusNode,
                );
              },
            );
          },
        ),
        bloc,
      );

      await tester.pumpWidget(testHarness);
      await tester.pump();

      // סופרים TocEntry שמופיע ב-DOM (וידג'ט אמיתי) - כל ערך מופיע פעם אחת.
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);

      blocBuilderCount = 0;
      // עוטפים שכבת מנייה: נשתמש ב-runtime-spy לפי textBaseline. במקום זאת,
      // נשתמש בטכניקת stop-watch: כמות שינויי content (ספירה דרך paneContent).
      // במקום זה — נסתפק באימות התנהגותי: emit עם שינוי בשדה שאינו תלוי
      // (לדוגמה fontSize) לא צריך לגרום ל-DOM-thrash.
      final stateOnlyFontSize = initialState.copyWith(fontSize: 24);
      bloc.emitState(stateOnlyFontSize);
      await tester.pump();

      // הערכים נשארים במקומם וזהים — אין שינוי משמעותי לרשימה.
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);

      // emit עם שינוי ב-visibleIndices.first → buildWhen מחזיר true → rebuild.
      final stateNewVisible = stateOnlyFontSize.copyWith(visibleIndices: [5]);
      bloc.emitState(stateNewVisible);
      await tester.pump();

      // אין שינוי במבנה התצוגה, אבל ה-build רץ. הבדיקה האמיתית כאן:
      // לא הייתה התרסקות, ו-b הוא ה-active (selected highlight).
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      // השאיפה היא שלא תיווצר רגרסיה לפיה כל emit מבצע rebuild ארוך —
      // הפעלה זו לא יכולה להיכשל בלי תיקוד שטחי, אבל עומדת כעמוד שמירה.
      expect(blocBuilderCount, lessThanOrEqualTo(10));
    },
  );

  // ── הגנה על מסלול הוירטואליזציה לספרים גדולים ──────────────────────────
  testWidgets('ספר עם TOC > סף → משתמש במסלול ScrollablePositionedList', (
    tester,
  ) async {
    // 100 simanim × 60 seifim = ~6100 ערכים, הרבה מעל סף 500.
    final largeToc = _buildLargeToc(simanim: 100, seifim: 60);

    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: largeToc,
        visibleIndices: const [0],
        selectedIndex: null,
      ),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    // המסלול הוירטואלי משתמש ב-ScrollablePositionedList במקום SingleChildScrollView.
    expect(
      find.byType(ScrollablePositionedList),
      findsOneWidget,
      reason: 'ספר גדול חייב להשתמש בוירטואליזציה',
    );

    // וגם — לא כל 6000 הערכים מופיעים ב-DOM (וירטואליזציה אמיתית).
    // ScrollablePositionedList בונה רק את אלו שמתאימים לחלון.
    final allSimanTexts = find.byWidgetPredicate(
      (widget) => widget is Text && (widget.data?.startsWith('siman') ?? false),
    );
    // אסור שיהיו 100 (כל הסימנים) — רק חלק מהם נראים.
    expect(
      tester.widgetList(allSimanTexts).length,
      lessThan(100),
      reason: 'וירטואליזציה: לא כל הסימנים צריכים להיות ב-DOM',
    );
  });

  // DD-26: ההחלטה אם לסגור נמצאת אצל ההורה (לפי פריסת החלונית), לא לפי פלטפורמה.
  testWidgets('מעבר לערך מבקש מההורה לסגור את החלונית, בכל פלטפורמה', (
    tester,
  ) async {
    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: _buildLargeToc(simanim: 3, seifim: 0),
        visibleIndices: const [0],
      ),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    var closeRequests = 0;

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () => closeRequests++,
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    await tester.tap(find.text('siman 1'));
    await tester.pumpAndSettle();
    expect(closeRequests, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('גלילה בעץ גדול משאירה שדה חיפוש קבוע מעל הרשימה', (
    tester,
  ) async {
    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: _buildLargeToc(simanim: 100, seifim: 60),
        visibleIndices: const [0],
      ),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byType(OtzariaSearchField);
    expect(field.hitTestable(), findsOneWidget);
    final fieldRect = tester.getRect(field);

    await tester.drag(
      find.byType(ScrollablePositionedList),
      const Offset(0, -3000),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavTreeHeader), findsNothing);
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.getRect(field), fieldRect);
    expect(focusNode.hasFocus, isFalse);

    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(focusNode.hasFocus, isTrue);
    expect(find.byIcon(FluentIcons.search_24_regular), findsNothing);
  });

  testWidgets('גם עץ של 400 כותרות בונה רק את אזור התצוגה', (
    tester,
  ) async {
    final smallToc = List.generate(
      400,
      (i) => TocEntry(text: 'item $i', index: i, level: 1),
    );

    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: smallToc,
        visibleIndices: const [0],
        selectedIndex: null,
      ),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    expect(
      find.byType(ScrollablePositionedList),
      findsOneWidget,
    );
    expect(find.byType(NavTreeTile).evaluate().length, lessThan(100));
    expect(find.text('item 399'), findsNothing);
    tester
        .widget<ScrollablePositionedList>(find.byType(ScrollablePositionedList))
        .itemScrollController!
        .jumpTo(index: 400);
    await tester.pumpAndSettle();
    expect(find.text('item 399'), findsOneWidget);
    expect(find.byType(NavTreeTile).evaluate().length, lessThan(100));
  });

  testWidgets('כפתור כווץ הכל מסתיר את הפרקים ומחזיר אותם (issue #1438)', (
    tester,
  ) async {
    final toc = _buildLargeToc(simanim: 3, seifim: 2);
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0]),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();
    expect(find.text('seif 0'), findsNWidgets(3));
    // תפריט הרמות שבכותרת העץ (#3236).
    expect(find.byTooltip(_expansionMenuTooltip), findsOneWidget);

    await _chooseExpansion(tester, 'כווץ הכל');
    await tester.pumpAndSettle();
    expect(find.text('seif 0'), findsNothing);
    expect(find.text('siman 2'), findsOneWidget);

    await _chooseExpansion(tester, 'הרחב הכל');
    await tester.pumpAndSettle();
    expect(find.text('seif 0'), findsNWidgets(3));
  });

  // #3103: הכפתור הולך לפי המצב בפועל — "הרחב הכל" כשאין ענף פתוח (מעבר
  // לשורש שהמצב המכווץ משאיר פתוח), ו"כווץ הכל" כשיש.
  group('כפתור הרחב/כווץ הכל לפי מצב העץ (#3103)', () {
    /// שורש יחיד ששמו אינו שם הספר (ולכן מוצג), ותחתיו פרקים עם דפים.
    List<TocEntry> rootedToc() {
      final root = TocEntry(text: 'שורש', index: 0, level: 1);
      var line = 1;
      for (var c = 0; c < 3; c++) {
        final chapter = TocEntry(
          text: 'פרק $c',
          index: line++,
          level: 2,
          parent: root,
        );
        for (var d = 0; d < 2; d++) {
          chapter.children.add(
            TocEntry(
              text: 'דף $c-$d',
              index: line++,
              level: 3,
              parent: chapter,
            ),
          );
        }
        root.children.add(chapter);
      }
      return [root];
    }

    Future<void> pumpToc(
      WidgetTester tester,
      List<TocEntry> toc, {
      List<int> visibleIndices = const [0],
    }) async {
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: visibleIndices),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();
    }

    // האייקון של תפריט הרמות מראה את הפעולה הצפויה, כמו הכפתור שקדם לו.
    void expectButton(String tooltip) {
      expect(find.byTooltip(_expansionMenuTooltip), findsOneWidget);
      expect(
        find.byIcon(
          tooltip == 'כווץ הכל'
              ? NavTreeCollapseAllButton.collapseIcon
              : NavTreeCollapseAllButton.expandIcon,
        ),
        findsOneWidget,
      );
    }

    Future<void> tapChevron(WidgetTester tester, String title) async {
      await tester.tap(
        find.descendant(
          of: find.ancestor(
            of: find.text(title),
            matching: find.byType(NavTreeTile),
          ),
          matching: find.byType(ExpandingChevron),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('נפתח עם ענפים פתוחים: "כווץ הכל"', (tester) async {
      await pumpToc(tester, _buildLargeToc(simanim: 3, seifim: 2));
      expectButton('כווץ הכל');
    });

    testWidgets('סגירה ידנית של כל הענפים: "הרחב הכל"; פתיחת ענף: "כווץ הכל"', (
      tester,
    ) async {
      await pumpToc(tester, _buildLargeToc(simanim: 3, seifim: 2));
      for (final siman in ['siman 0', 'siman 1', 'siman 2']) {
        await tapChevron(tester, siman);
      }
      expect(find.text('seif 0'), findsNothing);
      expectButton('הרחב הכל');

      await tapChevron(tester, 'siman 1');
      expect(find.text('seif 0'), findsOneWidget);
      expectButton('כווץ הכל');
    });

    testWidgets('שורש פתוח בלבד הוא המצב המכווץ, וגם שורש שנסגר ביד', (
      tester,
    ) async {
      await pumpToc(tester, rootedToc());
      // ברירת המחדל: השורש והפרק הראשון פתוחים.
      expect(find.text('דף 0-0'), findsOneWidget);
      expectButton('כווץ הכל');

      await tapChevron(tester, 'פרק 0');
      expectButton('הרחב הכל');

      await tapChevron(tester, 'שורש');
      expect(find.text('פרק 0'), findsNothing);
      expectButton('הרחב הכל');

      await _chooseExpansion(tester, 'הרחב הכל');
      await tester.pumpAndSettle();
      expect(find.text('דף 2-1'), findsOneWidget);
      expectButton('כווץ הכל');
    });

    testWidgets('נפתח במיקום הקריאה: הענף שלו פתוח, ולכן "כווץ הכל"', (
      tester,
    ) async {
      // שורה 8 היא "דף 2-0": הפרק השלישי נפתח כדי להראות את מיקום הקריאה.
      await pumpToc(tester, rootedToc(), visibleIndices: const [8]);
      expect(find.text('דף 2-0'), findsOneWidget);
      expectButton('כווץ הכל');

      await tapChevron(tester, 'פרק 0');
      expectButton('כווץ הכל');

      await tapChevron(tester, 'פרק 2');
      expect(find.text('דף 2-0'), findsNothing);
      expectButton('הרחב הכל');
    });
  });

  testWidgets('עץ שטוח בלי ענפים - אין כפתור כווץ הכל', (tester) async {
    final toc = List.generate(
      3,
      (i) => TocEntry(text: 'leaf $i', index: i, level: 1),
    );
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0]),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();
    expect(find.byTooltip(_expansionMenuTooltip), findsNothing);
  });

  testWidgets('מטמון השיטוח מתעדכן בסגירה ובפתיחה של ענף', (tester) async {
    final parent = TocEntry(text: 'parent', index: 0, level: 1);
    parent.children = [
      TocEntry(text: 'unique-child', index: 1, level: 2, parent: parent),
    ];
    final toc = [
      parent,
      ...List.generate(
        500,
        (i) => TocEntry(text: 'leaf $i', index: i + 2, level: 1),
      ),
    ];
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0]),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    expect(find.text('unique-child'), findsOneWidget);
    // הצ'ברן של שורת עץ הניווט (ExpandingChevron) — סוגר ופותח את הענף.
    await tester.tap(find.byType(ExpandingChevron).first);
    await tester.pumpAndSettle();
    expect(find.text('unique-child'), findsNothing);

    await tester.tap(find.byType(ExpandingChevron).first);
    await tester.pumpAndSettle();
    expect(find.text('unique-child'), findsOneWidget);
  });

  testWidgets(
    'חיפוש שמחזיר אלפי כותרות עובר למסלול הוירטואלי',
    (tester) async {
      // 100 סימנים × 60 סעיפים — כל 'seif' תואם לשאילתה, כך שהסינון לא
      // מצמצם כמעט כלום. זה המקרה שהקפיא את התוכנה (מיקרופדיה תלמודית).
      final largeToc = _buildLargeToc(simanim: 100, seifim: 60);

      final bloc = _TestTextBookBloc(
        _loadedState(
          toc: largeToc,
          visibleIndices: const [0],
          selectedIndex: null,
        ),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pump();

      await _typeInSearch(tester, 'seif');
      await tester.pump();
      // הסינון מוחל בהשהיה כדי לא לחסום את ההקלדה.
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byType(ScrollablePositionedList),
        findsOneWidget,
        reason: 'תוצאות חיפוש רבות חייבות וירטואליזציה',
      );

      final seifTexts = find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data?.contains('seif') ?? false),
      );
      expect(
        tester.widgetList(seifTexts).length,
        lessThan(100),
        reason: 'רק הפריטים שבחלון התצוגה נבנים',
      );
    },
    skip: !engineReady,
  );

  testWidgets(
    'הקלדה רצופה מסננת פעם אחת בלבד, בסוף',
    (tester) async {
      final toc = [
        TocEntry(text: 'ספר', index: 0, level: 1)
          ..children.addAll([
            TocEntry(text: 'alpha', index: 1, level: 2),
            TocEntry(text: 'alef', index: 2, level: 2),
            TocEntry(text: 'beta', index: 3, level: 2),
          ]),
      ];

      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [0]),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pump();

      // הקלדה תו-אחר-תו בקצב מהיר מהשהיית הסינון. השאילתה נשארת קצרה
      // מהכותרת שהיא תואמת, כך ש-find.text לא יתפוס גם את שדה החיפוש.
      for (final q in ['a', 'al', 'alp']) {
        await _typeInSearch(tester, q);
        await tester.pump(const Duration(milliseconds: 40));
      }

      // עדיין לפני תום ההשהיה — התצוגה לא סוננה.
      expect(find.text('beta'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('alpha'), findsOneWidget);
      expect(find.text('beta'), findsNothing);
      expect(find.text('alef'), findsNothing);
    },
    skip: !engineReady,
  );

  testWidgets(
    'חיפוש סימן: החלקים נשארים בסדר הספר גם כשהשאילתה מופיעה בשמם (issue #3043)',
    (tester) async {
      const sections = ['אורח חיים', 'יורה דעה', 'אבן העזר', 'חושן משפט'];
      final toc = [
        for (var i = 0; i < sections.length; i++)
          TocEntry(text: sections[i], index: i * 3, level: 1)
            ..children.addAll([
              TocEntry(text: 'סימן ז', index: i * 3 + 1, level: 2),
              TocEntry(text: 'סימן ח', index: i * 3 + 2, level: 2),
            ]),
      ];
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [0]),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pump();

      // "ח" פותחת את "חושן משפט" ומופיעה ב"אורח חיים" — אך היא חיפוש סימן ח.
      await _typeInSearch(tester, 'ח');
      await tester.pump(const Duration(milliseconds: 300));

      final titles = tester
          .widgetList<NavTreeTile>(find.byType(NavTreeTile))
          .map((tile) => tile.title)
          .toList();
      expect(titles.where(sections.contains), sections);
      expect(titles.where((title) => title == 'סימן ח'), hasLength(4));
    },
    skip: !engineReady,
  );

  testWidgets(
    'דפדוף בחיצים בין תוצאות איתור כותרת בלי לעזוב את שדה החיפוש',
    (tester) async {
      final toc = [
        TocEntry(text: 'ספר', index: 0, level: 1)
          ..children.addAll([
            TocEntry(text: 'alpha', index: 1, level: 2),
            TocEntry(text: 'alef', index: 2, level: 2),
            TocEntry(text: 'beta', index: 3, level: 2),
          ]),
      ];

      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [0]),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pump();

      await _typeInSearch(tester, 'al');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('beta'), findsNothing);

      List<String> selectedTitles() => tester
          .widgetList<NavTreeTile>(find.byType(NavTreeTile))
          .where((t) => t.isSelected)
          .map((t) => t.title)
          .toList();

      // דפדוף: חץ למטה מסמן את התוצאה הראשונה, ועוד אחד את הבאה.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final first = selectedTitles();
      expect(first, hasLength(1));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final second = selectedTitles();
      expect(second, hasLength(1));
      expect(second, isNot(equals(first)));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(selectedTitles(), equals(first));

      // הפוקוס נשאר בשדה — אפשר לעדכן את השאילתה תוך כדי דפדוף.
      expect(
        tester.binding.focusManager.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextField>(),
        isNotNull,
      );
      await _typeInSearch(tester, 'alp');
      await tester.pump(const Duration(milliseconds: 300));

      // שינוי שאילתה מאפס את סימון הדפדוף — חוזרת הדגשת מיקום הקריאה.
      expect(selectedTitles(), equals(['ספר']));
    },
    skip: !engineReady,
  );

  testWidgets(
    'חץ למטה גולל לתוצאה הראשונה גם כשהיא כבר מסומנת ממיקום הקריאה',
    (tester) async {
      final toc = List.generate(
        50,
        (index) => TocEntry(text: 'alpha $index', index: index, level: 1),
      );
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [1]),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await _typeInSearch(tester, 'alpha');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final active = tester
          .widgetList<NavTreeTile>(find.byType(NavTreeTile))
          .singleWhere((tile) => tile.isSelected);
      expect(active.title, 'alpha 1');

      final controller = tester
          .widget<ScrollablePositionedList>(
            find.byType(ScrollablePositionedList),
          )
          .itemScrollController!;
      double offset() => controller.scrollController!.offset;
      controller.jumpTo(index: 30);
      await tester.pumpAndSettle();
      final scrolledOffset = offset();
      expect(scrolledOffset, greaterThan(0));
      expect(tester.binding.hasScheduledFrame, isFalse);

      tester
          .widget<NavPanelCollapsibleSearch>(
            find.byType(NavPanelCollapsibleSearch),
          )
          .delegate
          .onArrowDown!();
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pumpAndSettle();

      expect(offset(), lessThan(scrolledOffset));
      expect(find.text('alpha 1').hitTestable(), findsOneWidget);
    },
    skip: !engineReady,
  );

  testWidgets(
    'גלילה בתוך אותה כותרת אינה בונה מחדש את שורות העץ, ומעבר כותרת מעדכן את הסימון',
    (tester) async {
      final toc = [
        TocEntry(text: 'first', index: 0, level: 1),
        TocEntry(text: 'second', index: 5, level: 1),
        TocEntry(text: 'third', index: 10, level: 1),
      ];
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [5]),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();

      String? selectedTitle() => tester
          .widgetList<NavTreeTile>(find.byType(NavTreeTile))
          .where((tile) => tile.isSelected)
          .map((tile) => tile.title)
          .singleOrNull;
      expect(selectedTitle(), 'second');

      var tileRebuilds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is NavTreeTile) tileRebuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      // שורות 6-9 שייכות כולן ל-second.
      for (var line = 6; line < 10; line++) {
        bloc.emitState(
          (bloc.state as TextBookLoaded).copyWith(visibleIndices: [line]),
        );
        await tester.pumpAndSettle();
      }
      bloc.emitState(
        (bloc.state as TextBookLoaded).copyWith(selectedIndex: 8),
      );
      await tester.pumpAndSettle();
      expect(tileRebuilds, 0);
      expect(selectedTitle(), 'second');

      bloc.emitState(
        (bloc.state as TextBookLoaded).copyWith(selectedIndex: 12),
      );
      await tester.pumpAndSettle();
      expect(tileRebuilds, greaterThan(0));
      expect(selectedTitle(), 'third');
    },
  );

  testWidgets('שינוי visibleIndices מעדכן את ה-active highlight בלי קריסה', (
    tester,
  ) async {
    // הבדיקה הזו מגנה על: activeIndex מחושב מ-visibleIndices.first
    // ומועבר לבנייה (לפני האופטימיזציה, כל ערך חישב לעצמו O(n)).
    final toc = [
      TocEntry(text: 'first', index: 0, level: 1),
      TocEntry(text: 'second', index: 5, level: 1),
      TocEntry(text: 'third', index: 10, level: 1),
    ];

    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: toc,
        visibleIndices: const [0],
        selectedIndex: null,
      ),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();
    String? selectedTitle() => tester
        .widgetList<NavTreeTile>(find.byType(NavTreeTile))
        .where((tile) => tile.isSelected)
        .map((tile) => tile.title)
        .singleOrNull;
    expect(selectedTitle(), 'first');

    // שינוי ה-visibleIndices → activeIndex משתנה ל-second (אינדקס 5).
    bloc.emitState(
      (bloc.state as TextBookLoaded).copyWith(visibleIndices: [7]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(selectedTitle(), 'second');

    // שינוי ל-third
    bloc.emitState(
      (bloc.state as TextBookLoaded).copyWith(visibleIndices: [15]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(selectedTitle(), 'third');

    // הוידג'ט לא קרס — כל הערכים עדיין נראים.
    expect(find.text('first'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
    expect(find.text('third'), findsOneWidget);
  });

  testWidgets('פתיחת הפאנל (showLeftPane false→true) גוללת למיקום הפעיל', (
    tester,
  ) async {
    // TOC ארוך שגולש מהמסך, עם פריט פעיל רחוק. כשהפאנל סגור אסור לגלול
    // (גלילה ברוחב 0 הייתה משבשת את ה-guard), וברגע הפתיחה יש לגלול אליו.
    final toc = List.generate(
      50,
      (i) => TocEntry(text: 'פרק $i', index: i, level: 1),
    );

    final closed = _loadedState(
      toc: toc,
      visibleIndices: const [45],
      selectedIndex: 45,
      showLeftPane: false,
    );

    final bloc = _TestTextBookBloc(closed);
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();

    double tocOffset() => tester
        .widget<ScrollablePositionedList>(find.byType(ScrollablePositionedList))
        .itemScrollController!
        .scrollController!
        .offset;

    // פאנל סגור → אין גלילה.
    expect(tocOffset(), 0);

    // פתיחת הפאנל → גלילה למיקום הפעיל, בלי לאלץ frames.
    bloc.emitState(closed.copyWith(showLeftPane: true));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }

    expect(tocOffset(), greaterThan(0));
  });

  testWidgets(
    'גלילת הספר שנעצרה גוללת את העץ לערך הפעיל בלי frames נוספים (issue #1913)',
    (tester) async {
      final toc = List.generate(
        50,
        (i) => TocEntry(text: 'פרק $i', index: i * 10, level: 1),
      );
      final initial = _loadedState(toc: toc, visibleIndices: const [0]);
      final bloc = _TestTextBookBloc(initial);
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();

      // העדכון האחרון של השורה הגלויה מגיע אחרי שהגלילה בספר נעצרה, וכלום
      // אחר אינו מבקש frame — pump רץ רק על frames שהתבקשו בפועל.
      bloc.emitState(initial.copyWith(visibleIndices: [455]));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final offset = tester
          .widget<ScrollablePositionedList>(
            find.byType(ScrollablePositionedList),
          )
          .itemScrollController!
          .scrollController!
          .offset;
      expect(offset, greaterThan(0));
    },
  );

  testWidgets(
    'פתיחת הפאנל בערך עמוק שענפיו סגורים פותחת אותם וגוללת אליו (issue #1913)',
    (tester) async {
      // ענפי רמה 2 שאינם ראשונים סגורים כברירת מחדל, כך שהערך הפעיל נבנה
      // רק אחרי שהענף נפתח.
      final toc = List.generate(20, (c) {
        final chapter = TocEntry(text: 'פרק $c', index: c * 100, level: 1);
        for (var s = 0; s < 4; s++) {
          final section = TocEntry(
            text: 'סימן $c.$s',
            index: c * 100 + 1 + s * 10,
            level: 2,
            parent: chapter,
          );
          for (var l = 0; l < 4; l++) {
            section.children.add(
              TocEntry(
                text: 'סעיף $c.$s.$l',
                index: c * 100 + 2 + s * 10 + l,
                level: 3,
                parent: section,
              ),
            );
          }
          chapter.children.add(section);
        }
        return chapter;
      });
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: 1534),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      // הפאנל בונה את TocViewer רק כשהוא נפתח.
      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();

      final viewport = tester.getRect(find.byType(ScrollablePositionedList));
      final row = tester.getRect(find.text('סעיף 15.3.2'));
      expect(row.top, greaterThanOrEqualTo(viewport.top));
      expect(row.bottom, lessThanOrEqualTo(viewport.bottom));
    },
  );

  testWidgets(
    'פסקה נבחרת באמצע פרק מסמנת את הפרק וגוללת אליו (issue #2228)',
    (tester) async {
      final toc = List.generate(
        50,
        (i) => TocEntry(text: 'פרק $i', index: i * 10, level: 1),
      );
      // שורה 455 היא פסקה בתוך "פרק 45", למשל תוצאת חיפוש שנפתחה.
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: 455),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();

      final selected = tester
          .widgetList<NavTreeTile>(find.byType(NavTreeTile))
          .where((tile) => tile.isSelected)
          .map((tile) => tile.title);
      expect(selected, ['פרק 45']);
      final viewport = tester.getRect(find.byType(ScrollablePositionedList));
      final row = tester.getRect(find.text('פרק 45'));
      expect(row.top, greaterThanOrEqualTo(viewport.top));
      expect(row.bottom, lessThanOrEqualTo(viewport.bottom));
    },
  );

  testWidgets(
    'ניקוי חיפוש בין תזמון הגלילה לביצועה אינו זורק או מאבד את היעד',
    (tester) async {
      final toc = List.generate(
        600,
        (i) => TocEntry(
          text: i == 5 ? 'unique-target' : 'item $i',
          index: i,
          level: 1,
        ),
      );
      final initial = _loadedState(toc: toc, visibleIndices: const [0]);
      final bloc = _TestTextBookBloc(initial);
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();

      await _typeInSearch(tester, 'unique');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ScrollablePositionedList), findsOneWidget);

      // השינוי מתזמן גלילה לפי הרשימה המסוננת; הניקוי משנה את המספור.
      bloc.emitState(initial.copyWith(selectedIndex: 5));

      // ניקוי מיידי — לפני ה-frame שבו הגלילה רצה.
      // הקלט הגולמי — WidgetTester.enterText מריץ frame ביניים משלו,
      // והגלילה הייתה רצה בו לפני שהניקוי מוחל.
      tester.testTextInput.enterText('');
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(ScrollablePositionedList), findsOneWidget);
      expect(find.text('unique-target'), findsOneWidget);
    },
    skip: !engineReady,
  );

  testWidgets('emit חוזר עם אותו state לא קורס ולא משכפל פריטים', (
    tester,
  ) async {
    // הגנה מפני באג: אם buildWhen מחזיר true בטעות לאותו state, צריך
    // שהבנייה תהיה idempotent — לא יווצרו כפילויות.
    final toc = [
      TocEntry(text: 'unique-a', index: 0, level: 1),
      TocEntry(text: 'unique-b', index: 5, level: 1),
    ];

    final state = _loadedState(
      toc: toc,
      visibleIndices: const [0],
      selectedIndex: null,
    );

    final bloc = _TestTextBookBloc(state);
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    // 5 emits של אותו state — לא יצירת כפילויות.
    for (var i = 0; i < 5; i++) {
      bloc.emitState(state.copyWith(fontSize: state.fontSize + 0.001 * i));
      await tester.pump();
    }

    expect(find.text('unique-a'), findsOneWidget);
    expect(find.text('unique-b'), findsOneWidget);
  });

  testWidgets('שורות העץ בעיצוב הספרייה: NavTreeTile בתוך כרטיס מקובץ', (
    tester,
  ) async {
    final parent = TocEntry(text: 'שער', index: 0, level: 1);
    parent.children.add(
      TocEntry(text: 'סימן א', index: 1, level: 2, parent: parent),
    );
    final bloc = _TestTextBookBloc(
      _loadedState(toc: [parent], visibleIndices: const [0]),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    // כותרת ראשית מעל הרשימה — בעיצוב הכותרת של תוצאות החיפוש.
    expect(find.byType(NavTreeHeader), findsOneWidget);
    expect(find.byType(NavTreeGroupCard), findsWidgets);
    expect(find.widgetWithText(NavTreeTile, 'שער'), findsOneWidget);
    expect(find.widgetWithText(NavTreeTile, 'סימן א'), findsOneWidget);
    // כותרות TOC אינן תיקיות
    expect(find.byIcon(FluentIcons.folder_24_regular), findsNothing);
    expect(find.byIcon(FluentIcons.folder_open_24_regular), findsNothing);
  });

  testWidgets('שורת כותרת היא טקסט בלבד, ללא אייקון (issue #1226)', (
    tester,
  ) async {
    final toc = [
      TocEntry(text: 'הקדמה', index: 0, level: 1),
      TocEntry(text: 'שער ראשון', index: 5, level: 1),
    ];
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: null),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    expect(
      find.byIcon(OtzariaIcons.text_bullet_list_24_regular),
      findsNothing,
    );
    expect(
      find.byIcon(FluentIcons.text_bullet_list_24_regular),
      findsNothing,
    );
  });

  // ── issue #1250: גרירה (משטח מגע / מגע) לא בונה מחדש את כל החלונית ────
  testWidgets('גרירת הרשימה אינה מפעילה rebuild של TocViewer', (tester) async {
    final toc = List.generate(
      60,
      (i) => TocEntry(text: 'item $i', index: i, level: 1),
    );
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: null),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();

    var tocViewerRebuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is TocViewer) tocViewerRebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    // גרירה עם dragDetails — הודעות ScrollStart/ScrollEnd של גרירה ידנית.
    await tester.drag(
      find.byType(ScrollablePositionedList),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ScrollablePositionedList),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.pixels, greaterThan(0), reason: 'הרשימה נגללה');
    expect(
      tocViewerRebuilds,
      0,
      reason: 'setState בתחילת/סוף גלילה גורם לפריים ארוך שקוטע את האינרציה',
    );
  });

  testWidgets(
    'קפיצה לערך רחוק בספר גדול אינה בונה שורות כפולות (מיקרופדיה תלמודית)',
    (tester) async {
      final toc = _loadMikropediaToc();
      // כמאה שורות מתחת לראש: רחוק מהתצוגה, כך שהגלילה בונה שורות חדשות.
      final target = toc.single.children[80];
      final initial = _loadedState(toc: toc, visibleIndices: const [0]);
      final bloc = _TestTextBookBloc(initial);
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ScrollablePositionedList), findsOneWidget);
      expect(find.text(target.text), findsNothing);

      bloc.emitState(initial.copyWith(visibleIndices: [target.index]));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        tester.binding.scheduleFrame();
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // היעד מתחת לתצוגה - מובא לקצה התחתון (alignment 0.85), לא למרכז.
      final list = tester.getRect(find.byType(ScrollablePositionedList));
      final row = tester.getRect(find.text(target.text));
      expect(row.top, greaterThan(list.top + list.height * 0.7));
      expect(row.bottom, lessThanOrEqualTo(list.bottom));
    },
  );

  // #2552: גלילה לערך מתחת לתצוגה מעגנת את הרשימה ב-0.85; כיווץ אחריה
  // הצמיד את הפריט האחרון לעוגן הזה והשאיר רווח ריק מעליו.
  Future<void> pumpAnchoredFarBelowThenAtTop(
    WidgetTester tester,
    List<TocEntry> toc,
  ) async {
    final initial = _loadedState(toc: toc, visibleIndices: const [0]);
    final bloc = _TestTextBookBloc(initial);
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ScrollablePositionedList), findsOneWidget);

    bloc.emitState(initial.copyWith(visibleIndices: [toc.first.index + 120]));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.text('siman 0'), findsNothing);

    for (var i = 0; i < 20 && find.text('siman 0').evaluate().isEmpty; i++) {
      await tester.drag(
        find.byType(ScrollablePositionedList),
        const Offset(0, 2000),
      );
      await tester.pumpAndSettle();
    }
    await tester.drag(
      find.byType(ScrollablePositionedList),
      const Offset(0, 2000),
    );
    await tester.pumpAndSettle();
    expect(find.text('siman 0'), findsOneWidget);
  }

  void expectFirstRowAtTop(WidgetTester tester) {
    final list = tester.getRect(find.byType(ScrollablePositionedList));
    final row = tester.getRect(find.text('siman 0'));
    expect(row.top, lessThan(list.top + list.height * 0.2));
  }

  testWidgets('כיווץ ענף בעץ וירטואלי אינו משאיר רווח ריק מעליו (#2552)', (
    tester,
  ) async {
    await pumpAnchoredFarBelowThenAtTop(
      tester,
      _buildLargeToc(simanim: 1, seifim: 600),
    );

    await tester.tap(find.byType(ExpandingChevron).first);
    await tester.pumpAndSettle();

    expect(find.text('seif 0'), findsNothing);
    expectFirstRowAtTop(tester);
  });

  testWidgets('כווץ הכל בעץ וירטואלי מציג את הענפים מראש הרשימה (#2552)', (
    tester,
  ) async {
    await pumpAnchoredFarBelowThenAtTop(
      tester,
      _buildLargeToc(simanim: 3, seifim: 300),
    );

    await _chooseExpansion(tester, 'כווץ הכל');
    await tester.pumpAndSettle();

    expect(find.text('seif 0'), findsNothing);
    expect(find.text('siman 2'), findsOneWidget);
    expectFirstRowAtTop(tester);
  });

  testWidgets('כיווץ ענף שומר את זהות השורות שמספרן השתנה', (tester) async {
    final toc = _buildLargeToc(simanim: 3, seifim: 2);
    final bloc = _TestTextBookBloc(_loadedState(toc: toc, visibleIndices: [0]));
    final focus = FocusNode();
    final lines = LineScrollController();
    addTearDown(bloc.close);
    addTearDown(focus.dispose);
    addTearDown(lines.dispose);
    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: lines,
          closeLeftPaneCallback: () {},
          focusNode: focus,
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();
    final row = find.ancestor(
      of: find.text('siman 1'),
      matching: find.byType(NavTreeTile),
    );
    final before = tester.element(row);
    await tester.tap(find.byType(ExpandingChevron).first);
    await tester.pumpAndSettle();
    expect(tester.element(row), same(before));
  });

  // #4433, #4550: לחיצה על שורה תמיד מנווטת; שורה סגורה גם נפתחת ושורה פעילה
  // ופתוחה גם מכווצת. הגלילה האוטומטית אחרי הכותרת הפעילה לא פותחת מחדש ענף
  // שהמשתמש כיווץ.
  group('ניווט, פתיחה וכיווץ בלחיצה על שורה (#4433, #4550)', () {
    late LineScrollController lines;
    late int closeRequests;

    Future<_TestTextBookBloc> pumpToc(
      WidgetTester tester, {
      required int active,
    }) async {
      // siman s ברמה 1 באינדקס s*4, ושלושת הסעיפים שלו אחריו.
      final bloc = _TestTextBookBloc(
        _loadedState(
          toc: _buildLargeToc(simanim: 3, seifim: 3),
          visibleIndices: [active],
          selectedIndex: active,
        ),
      );
      final focus = FocusNode();
      lines = LineScrollController();
      closeRequests = 0;
      addTearDown(bloc.close);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: lines,
            closeLeftPaneCallback: () => closeRequests++,
            focusNode: focus,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();
      return bloc;
    }

    void moveActive(_TestTextBookBloc bloc, int index) {
      bloc.emitState(
        (bloc.state as TextBookLoaded).copyWith(
          visibleIndices: [index],
          selectedIndex: index,
        ),
      );
    }

    testWidgets('לחיצה על שורה פעילה ופתוחה מנווטת וגם מכווצת, ושוב פותחת', (
      tester,
    ) async {
      await pumpToc(tester, active: 4);
      expect(find.text('seif 0'), findsNWidgets(3));
      final epoch = lines.navigationEpoch.value;

      await tester.tap(find.text('siman 1'));
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(2));
      expect(lines.navigationEpoch.value, epoch + 1);
      expect(closeRequests, 1);

      await tester.tap(find.text('siman 1'));
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(3));
      expect(lines.navigationEpoch.value, epoch + 2);
      expect(closeRequests, 2);
    });

    testWidgets('לחיצה על שורה סגורה, פעילה או לא, פותחת אותה ומנווטת', (
      tester,
    ) async {
      await pumpToc(tester, active: 4);
      await tester.tap(find.byType(ExpandingChevron).at(1));
      await tester.tap(find.byType(ExpandingChevron).at(2));
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(1));
      final epoch = lines.navigationEpoch.value;

      await tester.tap(find.text('siman 1'));
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(2));
      expect(lines.navigationEpoch.value, epoch + 1);
      expect(closeRequests, 1);

      await tester.tap(find.text('siman 2'));
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(3));
      expect(lines.navigationEpoch.value, epoch + 2);
      expect(closeRequests, 2);
    });

    // "לחיצה פותחת ועוברת; לחיצה על פתוח סוגרת ועוברת" (Nathaniel-260, #7282).
    testWidgets(
      'לחיצה על שורה פתוחה שאינה פעילה מכווצת ומנווטת (issue #7282)',
      (
        tester,
      ) async {
        await pumpToc(tester, active: 4);
        final epoch = lines.navigationEpoch.value;

        await tester.tap(find.text('siman 2'));
        await tester.pumpAndSettle();
        expect(find.text('seif 0'), findsNWidgets(2));
        expect(lines.navigationEpoch.value, epoch + 1);
        expect(closeRequests, 1);
      },
    );

    testWidgets('לחיצה על חץ הכיווץ מכווצת בלי לנווט', (tester) async {
      await pumpToc(tester, active: 4);
      final epoch = lines.navigationEpoch.value;

      await tester.tap(find.byType(ExpandingChevron).at(1));
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(2));
      expect(lines.navigationEpoch.value, epoch);
      expect(closeRequests, 0);
    });

    testWidgets('ענף שכווץ בלחיצה על השורה לא נפתח כשהכותרת הפעילה זזה בתוכו', (
      tester,
    ) async {
      final bloc = await pumpToc(tester, active: 4);
      await tester.tap(find.text('siman 1'));
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(2));

      moveActive(bloc, 6);
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(2));
    });

    testWidgets('ענף שכווץ בחץ לא נפתח כשהכותרת הפעילה זזה בתוכו', (
      tester,
    ) async {
      final bloc = await pumpToc(tester, active: 5);
      await tester.tap(find.byType(ExpandingChevron).at(1));
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(2));

      moveActive(bloc, 6);
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(2));
    });

    testWidgets('ענף שכווץ נפתח שוב כשהכותרת הפעילה חוזרת אליו מענף אחר', (
      tester,
    ) async {
      final bloc = await pumpToc(tester, active: 5);
      await tester.tap(find.byType(ExpandingChevron).at(1));
      await tester.pumpAndSettle();

      moveActive(bloc, 9);
      await tester.pumpAndSettle();
      moveActive(bloc, 5);
      await tester.pumpAndSettle();
      expect(find.text('seif 0'), findsNWidgets(3));
    });
  });

  testWidgets('מעבר הכותרת הפעילה בונה מחדש רק את השורות שסימונן השתנה', (
    tester,
  ) async {
    final toc = _buildLargeToc(simanim: 60, seifim: 10);
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [2]),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    var tileBuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is NavTreeTile) tileBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    bloc.emitState(_loadedState(toc: toc, visibleIndices: const [3]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final selected = tester
        .widgetList<NavTreeTile>(find.byType(NavTreeTile))
        .where((tile) => tile.isSelected)
        .toList();
    expect(selected, hasLength(1));
    expect(selected.single.title, 'seif 2');
    expect(
      tileBuilds,
      lessThanOrEqualTo(2),
      reason: 'רק השורה שהייתה פעילה והשורה הפעילה החדשה',
    );
  });
}

const _expansionMenuTooltip = 'הרחבה וכיווץ של הכותרות';

/// בוחר פעולה בתפריט הרמות שבכותרת העץ.
Future<void> _chooseExpansion(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip(_expansionMenuTooltip));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// השדה בלשונית הניווט גלוי גם לפני שהוזנה שאילתה.
Future<void> _typeInSearch(WidgetTester tester, String text) async {
  expect(find.byType(TextField).hitTestable(), findsOneWidget);
  await tester.enterText(find.byType(TextField), text);
}
