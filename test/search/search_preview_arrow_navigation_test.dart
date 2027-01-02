import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/layout/result_card_frame.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../helpers/key_chords.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialState) {
    emit(initialState);
  }

  void showResults(SearchState state) => emit(state);

  @override
  void add(SearchEvent event) {}
}

/// ניווט חיצים בין תוצאות כשהתצוגה המקדימה פתוחה (issue #1045): חץ מטה/מעלה
/// מעביר את התצוגה לתוצאה השכנה, והרשימה נגללת כדי שהתוצאה שנבחרה תישאר
/// בתחום הנראה — גם כשהיא מחוץ לחלון.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const resultCount = 20;

  late _StaticSearchBloc searchBloc;
  late _MockSettingsBloc settingsBloc;
  late SearchingTab tab;

  List<SearchResult> buildResults(
    int count, {
    String Function(int)? snippet,
  }) => [
    for (var i = 0; i < count; i++)
      SearchResult(
        id: BigInt.from(i + 1),
        title: 'בראשית',
        reference: 'בראשית, קטע $i',
        // טקסט ארוך — כרטיסים גבוהים כמו באפליקציה, כדי שהכרטיס השכן
        // ייצא מחוץ לחלון (ואף מחוץ ל-cacheExtent) אחרי צעדים ספורים.
        text:
            snippet?.call(i) ??
            List.filled(
              6,
              'ידע תדע כי־גר יהיה זרעך בארץ לא להם ועבדום וענו אותם '
              'ארבע מאות שנה וגם את הגוי אשר יעבדו דן אנכי',
            ).join('\n'),
        segment: BigInt.from(100 + i),
        isPdf: false,
        filePath: 'id:1',
        mergedCount: 1,
        merged: const [],
        textStatus: TextStatus.ok,
        continuesToNextLine: false,
      ),
  ];

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    final library = Library(categories: const []);
    library.books.add(TextBook(id: 1, title: 'בראשית'));
    DataRepository.instance.library = Future.value(library);

    searchBloc = _StaticSearchBloc(
      SearchState(
        searchQuery: 'תדע',
        totalResults: resultCount,
        results: buildResults(resultCount),
      ),
    );
    settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(searchShowPreview: true),
    );
    tab = SearchingTab('חיפוש', 'תדע', searchBloc: searchBloc);
  });

  tearDown(() async {
    tab.dispose();
    await searchBloc.close();
    await settingsBloc.close();
  });

  Future<void> pumpResults(
    WidgetTester tester, {
    Widget Function(Widget child)? wrap,
  }) async {
    final results = TantivySearchResults(tab: tab, showPreviewPane: true);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 600,
              child: wrap?.call(results) ?? results,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// ממתין להשלמת פעולות אסינכרוניות (זיהוי הספר מול הקטלוג) בין פריימים.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openPreviewOnFirstResult(WidgetTester tester) async {
    await tester.tap(find.text('בראשית, קטע 0').first);
    await settle(tester);
    expect(tab.previewTarget.value?.segment, 100);
  }

  Future<void> pressArrow(
    WidgetTester tester,
    LogicalKeyboardKey key,
  ) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  testWidgets('חץ מטה עובר לתוצאה הבאה וחץ מעלה חוזר', (tester) async {
    await pumpResults(tester);
    await openPreviewOnFirstResult(tester);

    await pressArrow(tester, LogicalKeyboardKey.arrowDown);
    expect(tab.previewTarget.value?.segment, 101);

    await pressArrow(tester, LogicalKeyboardKey.arrowUp);
    expect(tab.previewTarget.value?.segment, 100);
  });

  testWidgets('חץ עם מקש צירוף אינו מחליף תוצאה, והקיצור שעליו פועל', (
    tester,
  ) async {
    var shortcutRuns = 0;
    await pumpResults(
      tester,
      wrap: (child) => CallbackShortcuts(
        bindings: {
          for (final activator in ShortcutHelper.activatorsFromShortcut(
            'alt+arrowdown',
          ))
            activator: () => shortcutRuns++,
        },
        child: child,
      ),
    );
    await openPreviewOnFirstResult(tester);

    await tester.sendKeyChord(LogicalKeyboardKey.arrowDown, const [
      LogicalKeyboardKey.altLeft,
    ]);
    await settle(tester);
    expect(tab.previewTarget.value?.segment, 100);
    expect(shortcutRuns, 1);

    for (final modifier in const [
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      await tester.sendKeyChord(LogicalKeyboardKey.arrowDown, [modifier]);
      await settle(tester);
      expect(
        tab.previewTarget.value?.segment,
        100,
        reason: '${modifier.debugName}',
      );
    }
  });

  testWidgets('החזקת חץ מתקדמת תוצאה בכל אירוע החזקה', (tester) async {
    await pumpResults(tester);
    await openPreviewOnFirstResult(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);

    expect(tab.previewTarget.value?.segment, 102);
  });

  testWidgets('חץ מעלה בתוצאה הראשונה נשאר בה והתצוגה לא נסגרת', (
    tester,
  ) async {
    await pumpResults(tester);
    await openPreviewOnFirstResult(tester);

    await pressArrow(tester, LogicalKeyboardKey.arrowUp);
    expect(tab.previewTarget.value?.segment, 100);
  });

  testWidgets('ניווט מטה מעבר לחלון גולל את הרשימה אל התוצאה שנבחרה', (
    tester,
  ) async {
    await pumpResults(tester);
    await openPreviewOnFirstResult(tester);

    // מספיק צעדים כדי שהתוצאה הנבחרת תצא מגבולות חלון של 600 פיקסלים —
    // ואחרי כל צעד הכותרת של התוצאה שנבחרה חייבת להיות בתוך החלון בפועל.
    for (var i = 1; i <= 8; i++) {
      await pressArrow(tester, LogicalKeyboardKey.arrowDown);
      expect(tab.previewTarget.value?.segment, 100 + i);

      final titleRect = tester.getRect(find.text('בראשית, קטע $i').first);
      expect(
        titleRect.top,
        inInclusiveRange(0, 600),
        reason: 'התוצאה שנבחרה (קטע $i) חייבת להיגלל אל תוך החלון',
      );
      expect(titleRect.bottom, lessThanOrEqualTo(600));
    }

    // ובחזרה מעלה — אותה דרישה בכיוון ההפוך.
    for (var i = 7; i >= 0; i--) {
      await pressArrow(tester, LogicalKeyboardKey.arrowUp);
      expect(tab.previewTarget.value?.segment, 100 + i);

      final titleRect = tester.getRect(find.text('בראשית, קטע $i').first);
      expect(
        titleRect.top,
        inInclusiveRange(0, 600),
        reason: 'התוצאה שנבחרה (קטע $i) חייבת להיגלל אל תוך החלון',
      );
    }
  });

  testWidgets('כשאין תצוגה מקדימה פתוחה החיצים לא נוגעים ברשימה', (
    tester,
  ) async {
    await pumpResults(tester);

    await pressArrow(tester, LogicalKeyboardKey.arrowDown);
    expect(tab.previewTarget.value, isNull);
  });
  testWidgets('חץ בתוך התצוגה המקדימה לא עובר לתוצאה אחרת (issue #5145)', (
    tester,
  ) async {
    await pumpResults(tester);
    await openPreviewOnFirstResult(tester);

    final panel = tester.element(find.byType(BookPreviewPanel));
    final previewNode = FocusManager.instance.rootScope.descendants.firstWhere(
      (node) {
        var inside = false;
        node.context?.visitAncestorElements((e) => !(inside = e == panel));
        return inside;
      },
    );
    previewNode.requestFocus();
    await tester.pump();

    await pressArrow(tester, LogicalKeyboardKey.arrowDown);
    expect(tab.previewTarget.value?.segment, 100);
  });

  /// הקטע של כרטיס התוצאה שבפוקוס; null כשהפוקוס אינו על כרטיס אחד בדיוק
  /// (למשל על כפתור ההעתקה שבשורת הכותרת, או על אזור הרשימה כולו).
  int? focusedCardSegment() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return null;
    final cards = <EngineResultCard>[];
    void visit(Element e) {
      if (e.widget case final EngineResultCard card) {
        cards.add(card);
        return;
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return cards.length == 1 ? cards.single.result.segment.toInt() : null;
  }

  Future<void> expectOnePressPerResult(WidgetTester tester) async {
    await pumpResults(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await settle(tester);
    expect(focusedCardSegment(), 100);

    // כל לחיצה — תוצאה אחת; לא עצירה נוספת בכפתור ההעתקה שבשורת הכותרת.
    for (var i = 1; i <= 4; i++) {
      await pressArrow(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedCardSegment(), 100 + i, reason: 'חץ מטה מספר $i');
    }
    for (var i = 3; i >= 0; i--) {
      await pressArrow(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedCardSegment(), 100 + i);
    }
    expect(tab.previewTarget.value, isNull);
  }

  testWidgets(
    'בלי תצוגה מקדימה פתוחה, חץ מעביר פוקוס בין תוצאות בלחיצה אחת (issue #6559)',
    expectOnePressPerResult,
  );

  testWidgets(
    'כשהתצוגה המקדימה כבויה, חץ מעביר פוקוס בין תוצאות בלחיצה אחת (issue #6559)',
    (tester) async {
      whenListen(
        settingsBloc,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial().copyWith(
          searchShowPreview: false,
        ),
      );
      await expectOnePressPerResult(tester);
    },
  );

  testWidgets('חץ למטה מהרשימה עצמה, בלי Tab, נכנס לתוצאה הראשונה', (
    tester,
  ) async {
    await pumpResults(tester);
    final results = tester.state<TantivySearchResultsState>(
      find.byType(TantivySearchResults),
    );
    const down = KeyDownEvent(
      logicalKey: LogicalKeyboardKey.arrowDown,
      physicalKey: PhysicalKeyboardKey.arrowDown,
      timeStamp: Duration.zero,
    );
    expect(results.handleListKey(down), KeyEventResult.handled);
    await settle(tester);
    expect(focusedCardSegment(), 100);
    await pressArrow(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedCardSegment(), 101);
  });

  testWidgets('חץ למטה כשאין תוצאות עובר הלאה בלי שגיאה', (tester) async {
    searchBloc.emit(searchBloc.state.copyWith(results: const []));
    await pumpResults(tester);
    final results = tester.state<TantivySearchResultsState>(
      find.byType(TantivySearchResults),
    );
    const down = KeyDownEvent(
      logicalKey: LogicalKeyboardKey.arrowDown,
      physicalKey: PhysicalKeyboardKey.arrowDown,
      timeStamp: Duration.zero,
    );
    expect(results.handleListKey(down), KeyEventResult.ignored);
  });

  testWidgets('חץ גולל וממקד כרטיס שכן שטרם נבנה', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    searchBloc.showResults(
      searchBloc.state.copyWith(
        results: buildResults(
          resultCount,
          snippet: (index) =>
              index == 0 ? List.filled(26, 'ידע תדע').join('<br>') : 'ידע תדע',
        ),
      ),
    );
    await pumpResults(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focusedCardSegment(), 100);
    final nextCard = find.widgetWithText(EngineResultCard, 'בראשית, קטע 1');
    expect(nextCard, findsNothing);

    await pressArrow(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedCardSegment(), 101);
    final nextFrame = find.ancestor(
      of: nextCard,
      matching: find.byType(ResultCardFrame),
    );
    expect(tester.getBottomLeft(nextFrame).dy, closeTo(320, 0.01));
    expect(tab.previewTarget.value, isNull);
  });

  testWidgets('Tab ו-Enter עדיין מפעילים העתקה מתוך כרטיס', (tester) async {
    String? copiedText;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await pumpResults(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focusedCardSegment(), 100);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(copiedText, contains('ידע תדע'));
    expect(tab.previewTarget.value, isNull);
    await pressArrow(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedCardSegment(), 101);
  });

  testWidgets('צומתי פוקוס משוחררים בגלילה ובהחלפת החיפוש', (tester) async {
    final disposed = <FocusNode>{};
    void trackDisposals(ObjectEvent event) {
      if (event is ObjectDisposed && event.object is FocusNode) {
        disposed.add(event.object as FocusNode);
      }
    }

    FlutterMemoryAllocations.instance.addListener(trackDisposals);
    addTearDown(
      () => FlutterMemoryAllocations.instance.removeListener(trackDisposals),
    );

    final results = buildResults(400);
    searchBloc.showResults(
      searchBloc.state.copyWith(results: results, totalResults: results.length),
    );
    await pumpResults(tester);

    Set<FocusNode> cardNodes() => {
      for (final card in find.byType(EngineResultCard).evaluate())
        Focus.of(card),
    };

    final visited = cardNodes();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var step = 1; step < 120; step++) {
      position.jumpTo(position.maxScrollExtent * step / 120);
      await tester.pump();
      visited.addAll(cardNodes());
    }

    final removedByScroll = visited.difference(cardNodes());
    expect(removedByScroll.length, greaterThan(50));
    final remainingAfterScroll = removedByScroll.difference(disposed);
    final retainedContexts = remainingAfterScroll
        .where(
          (node) =>
              node.context is Element && !(node.context! as Element).mounted,
        )
        .length;

    searchBloc.showResults(const SearchState(searchQuery: 'חיפוש חדש'));
    await tester.pumpAndSettle();
    expect(find.byType(EngineResultCard), findsNothing);
    expect(
      (
        afterScroll: remainingAfterScroll.length,
        afterReset: visited.difference(disposed).length,
      ),
      (afterScroll: 0, afterReset: 0),
      reason: '$retainedContexts צמתים עדיין מצביעים על Element שפורק',
    );
  });
}
