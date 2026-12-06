import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/search_results_layout.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../test_helpers/memory_cache_provider.dart';

/// issue #6080: כשאזור התוצאות צר מ-800 (למשל רשימת כרטיסיות וחלונית ניווט
/// פתוחות במסך רחב) והתצוגה המקדימה מופעלת, לחיצה על תוצאה פותחת תצוגה
/// מקדימה — כשכבה כשאין מקום לצד התוצאות — ולא את הספר כולו.
/// במסך טלפון (צר מ-600, כמו בספרייה) לחיצה אחת ממשיכה לפתוח את הספר.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    final library = Library(categories: const []);
    library.books.add(TextBook(id: 1, title: 'בראשית'));
    DataRepository.instance.library = Future.value(library);
  });

  Future<
    ({
      SearchingTab tab,
      _RecordingTabsBloc tabsBloc,
      ValueNotifier<double?> areaWidth,
    })
  >
  pumpLayout(
    WidgetTester tester, {
    double? width,
    double screenWidth = 1400,
    bool searchShowPreview = true,
    double textScale = 1,
    TextDirection textDirection = TextDirection.rtl,
    bool compact = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(screenWidth, 700);
    final searchBloc = _StaticSearchBloc(_searchState());
    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        searchShowPreview: searchShowPreview,
      ),
    );
    final tabsBloc = _RecordingTabsBloc();
    final tab = SearchingTab('חיפוש', 'תדע זרעך', searchBloc: searchBloc);
    tab.isLeftPaneOpen.value = false;
    final areaWidth = ValueNotifier<double?>(width);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tab.dispose();
      areaWidth.dispose();
      await searchBloc.close();
      await settingsBloc.close();
      await tabsBloc.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: [compact ? AppDensity.compact : AppDensity.regular],
        ),
        builder: (context, child) => Directionality(
          textDirection: textDirection,
          child: MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: Scaffold(
            // אזור התוצאות ברוחב [width] בתוך מסך ברוחב [screenWidth], כמו
            // כשרשימת הכרטיסיות וחלונית הניווט תופסות את שאר המסך.
            body: Align(
              alignment: AlignmentDirectional.centerStart,
              child: ValueListenableBuilder<double?>(
                valueListenable: areaWidth,
                builder: (context, width, child) =>
                    SizedBox(width: width, child: child),
                child: Builder(
                  builder: (context) => SearchResultsLayout(
                    tab: tab,
                    hasQuery: true,
                    onEditSearch: () {},
                    countsBuilder: (context, collapsed) =>
                        const Text('1 תוצאות'),
                    // כמו במסך החיפוש האמיתי (tantivy_full_text_search.dart).
                    results: TantivySearchResults(
                      tab: tab,
                      showPreviewPane: searchPreviewAvailable(context),
                    ),
                    facetPane: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return (tab: tab, tabsBloc: tabsBloc, areaWidth: areaWidth);
  }

  final resultFinder = find.text('בראשית, פרק טו').first;

  /// לחיצה אחת + המתנה לחלוף חלון הלחיצה הכפולה ולפתרון הספר.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> singleTap(WidgetTester tester) async {
    await tester.tap(resultFinder, warnIfMissed: false);
    await settle(tester);
  }

  AdaptiveSidePane previewPane(WidgetTester tester) => tester.widget(
    find.descendant(
      of: find.byType(TantivySearchResults),
      matching: find.byType(AdaptiveSidePane),
    ),
  );

  for (final width in const [220.0, 320.0, 360.0, 799.0, 800.0, 1200.0]) {
    testWidgets(
      'אזור תוצאות ברוחב $width במסך רחב: לחיצה מציגה תצוגה מקדימה ולא פותחת ספר',
      (tester) async {
        final harness = await pumpLayout(tester, width: width);

        await singleTap(tester);

        expect(harness.tab.previewTarget.value?.segment, 389);
        expect(harness.tabsBloc.openedTabs, isEmpty);
        expect(previewPane(tester).isOpen, isTrue);
        expect(find.byType(BookPreviewPanel), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  // מסך ברוחב 600 ומעלה מציג תצוגה מקדימה גם כשהאזור תופס את כולו.
  for (final screenWidth in const [600.0, 799.0]) {
    testWidgets('במסך ברוחב $screenWidth לחיצה מציגה תצוגה מקדימה', (
      tester,
    ) async {
      final harness = await pumpLayout(tester, screenWidth: screenWidth);

      await singleTap(tester);

      expect(harness.tab.previewTarget.value?.segment, 389);
      expect(harness.tabsBloc.openedTabs, isEmpty);
      expect(find.byType(BookPreviewPanel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  // בטלפון התצוגה המקדימה הייתה מכסה את התוצאות, ואין בסרגל הצר כפתור
  // לכבות אותה — לחיצה אחת פותחת את הספר, כמו לפני #6080 (35eb20a22).
  for (final screenWidth in const [360.0, 599.0]) {
    testWidgets('במסך טלפון ברוחב $screenWidth לחיצה פותחת את הספר', (
      tester,
    ) async {
      final harness = await pumpLayout(tester, screenWidth: screenWidth);

      await singleTap(tester);

      expect(harness.tabsBloc.openedTabs, hasLength(1));
      expect(harness.tab.previewTarget.value, isNull);
      expect(find.byType(BookPreviewPanel), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in const [360.0, 799.0, 1200.0]) {
    testWidgets(
      'אזור ברוחב $width כשהתצוגה המקדימה כבויה לחיצה פותחת את הספר',
      (
        tester,
      ) async {
        final harness = await pumpLayout(
          tester,
          width: width,
          searchShowPreview: false,
        );

        await singleTap(tester);

        expect(harness.tab.previewTarget.value, isNull);
        expect(harness.tabsBloc.openedTabs, hasLength(1));
      },
    );
  }

  for (final width in const [220.0, 360.0]) {
    testWidgets(
      'אזור ברוחב $width: התצוגה צפה מעל התוצאות ו-Escape חוזר אליהן',
      (
        tester,
      ) async {
        final harness = await pumpLayout(tester, width: width, textScale: 1.3);

        await singleTap(tester);
        expect(previewPane(tester).isOpen, isTrue);
        // אין מקום לצד התוצאות — החלונית צפה מעליהן עם הצללה.
        expect(
          tester.getSize(find.byType(BookPreviewPanel)).width,
          lessThanOrEqualTo(width),
        );
        expect(tester.takeException(), isNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);

        expect(harness.tab.previewTarget.value, isNull);
        expect(harness.tabsBloc.openedTabs, isEmpty);
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(focused, isNotNull);
        expect(
          find.descendant(
            of: find.byType(TantivySearchResults),
            matching: find.byWidget(focused!.widget),
          ),
          findsWidgets,
          reason: 'הפוקוס חוזר לרשימת התוצאות',
        );
      },
    );
  }

  // Y-PLONI ב-#6727: בפריסת חלוניות נתמכת כפתור הגדלת הטקסט נחתך או יוצא
  // מהאזור הלחיץ של התצוגה. כל פעולה בסרגל התצוגה צריכה להיות בתוכה ולחיצה.
  for (final layout in const [
    (width: 220.0, rtl: true, compact: false, scale: 1.3),
    (width: 320.0, rtl: true, compact: false, scale: 1.3),
    (width: 360.0, rtl: true, compact: false, scale: 1.3),
    (width: 600.0, rtl: true, compact: false, scale: 1.3),
    (width: 799.0, rtl: true, compact: false, scale: 1.3),
    (width: 220.0, rtl: false, compact: true, scale: 1.0),
    (width: 360.0, rtl: false, compact: true, scale: 1.0),
  ]) {
    testWidgets(
      'אזור ברוחב ${layout.width} (${layout.rtl ? 'RTL' : 'LTR'}, '
      '${layout.compact ? 'צפוף' : 'רגיל'}, טקסט ×${layout.scale}): '
      'כל פעולות סרגל התצוגה בתוכה ולחיצות',
      (tester) async {
        final harness = await pumpLayout(
          tester,
          width: layout.width,
          textScale: layout.scale,
          textDirection: layout.rtl ? TextDirection.rtl : TextDirection.ltr,
          compact: layout.compact,
        );

        await singleTap(tester);
        expect(harness.tab.previewTarget.value, isNotNull);
        // סוף אנימציית הפתיחה של החלונית.
        await tester.pump(const Duration(seconds: 1));

        final panel = find.byType(BookPreviewPanel);
        final panelRect = tester.getRect(panel);
        final actions = find.descendant(
          of: panel,
          matching: find.byType(SquareIconButton),
        );
        expect(actions, findsAtLeastNWidgets(4));
        for (final action in actions.evaluate()) {
          final finder = find.byWidget(action.widget);
          final rect = tester.getRect(finder);
          final tooltip = (action.widget as SquareIconButton).tooltip;
          expect(
            panelRect.left <= rect.left + 0.01 &&
                rect.right <= panelRect.right + 0.01 &&
                panelRect.top <= rect.top + 0.01 &&
                rect.bottom <= panelRect.bottom + 0.01,
            isTrue,
            reason: '"$tooltip" ($rect) בתוך התצוגה ($panelRect)',
          );
          final box = tester.renderObject(finder);
          final result = tester.hitTestOnBinding(rect.center);
          expect(
            result.path.any((entry) => identical(entry.target, box)),
            isTrue,
            reason: 'לחיצה על מרכז "$tooltip" מגיעה לכפתור',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  /// הפוקוס הראשי נמצא ברשימת התוצאות (ולא בתצוגה המקדימה או מחוץ לאזור).
  void expectFocusInResults(WidgetTester tester) {
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(
      find.descendant(
        of: find.byType(TantivySearchResults),
        matching: find.byWidget(focused!.widget),
      ),
      findsWidgets,
      reason: 'הפוקוס חוזר לרשימת התוצאות',
    );
    expect(
      find.descendant(
        of: find.byType(BookPreviewPanel),
        matching: find.byWidget(focused.widget),
      ),
      findsNothing,
      reason: 'הפוקוס אינו בתצוגה המקדימה',
    );
  }

  // Y-PLONI ב-#6727: Escape אינו סוגר אחרי שינוי רוחב מפריסה מוצמדת לשכבה.
  for (final resize in const [
    (from: 1200.0, to: 600.0),
    (from: 1200.0, to: 360.0),
    (from: 799.0, to: 600.0),
  ]) {
    testWidgets(
      'תצוגה מוצמדת שהפכה לשכבה בצמצום מ-${resize.from} ל-${resize.to}: '
      'Escape סוגר וחוזר לתוצאות',
      (
        tester,
      ) async {
        final harness = await pumpLayout(tester, width: resize.from);
        await singleTap(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(previewPane(tester).isOpen, isTrue);
        // מוצמדת: התוצאות נשארות גלויות לצד התצוגה.
        expect(
          tester.getRect(find.byType(BookPreviewPanel)).right,
          lessThan(tester.getRect(resultFinder).left),
        );

        harness.areaWidth.value = resize.to;
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(harness.tab.previewTarget.value, isNotNull);
        expect(find.byType(BookPreviewPanel), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);

        expect(harness.tab.previewTarget.value, isNull);
        expect(harness.tabsBloc.openedTabs, isEmpty);
        expectFocusInResults(tester);
      },
    );
  }

  // Y-PLONI ב-#6727: בקשת איתור מושהית עלולה לפתוח תצוגה אחרי שהרוחב ירד
  // מתחת לסף וחזר אליו.
  testWidgets('בקשת תצוגה מושהית מתבטלת כשהמסך יורד מתחת ל-600 וחוזר', (
    tester,
  ) async {
    final harness = await pumpLayout(tester, width: 799);
    final library = Library(categories: const []);
    library.books.add(TextBook(id: 1, title: 'בראשית'));
    final pending = Completer<Library>();
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(library);
    });
    DataRepository.instance.library = pending.future;

    await singleTap(tester);
    expect(harness.tab.previewTarget.value, isNull);

    tester.view.physicalSize = const Size(500, 700);
    await settle(tester);
    tester.view.physicalSize = const Size(1400, 700);
    await settle(tester);

    pending.complete(library);
    await settle(tester);

    expect(
      harness.tab.previewTarget.value,
      isNull,
      reason: 'בקשה שהתחילה לפני מעבר הסף אינה פותחת תצוגה אחריו',
    );
    expect(find.byType(BookPreviewPanel), findsNothing);
    expect(harness.tabsBloc.openedTabs, isEmpty);
  });

  testWidgets('שינוי רוחב אחרי בחירת תוצאה שומר את התצוגה ואת ההעדפה', (
    tester,
  ) async {
    final harness = await pumpLayout(tester, screenWidth: 1200);
    await singleTap(tester);
    expect(previewPane(tester).isOpen, isTrue);

    for (final width in const [799.0, 600.0, 360.0, 1200.0]) {
      tester.view.physicalSize = Size(width, 700);
      await settle(tester);
      expect(harness.tab.previewTarget.value?.segment, 389);
      // בטלפון החלונית אינה מוצגת; בחזרה למסך רחב היא חוזרת לאותה תוצאה.
      expect(
        find.byType(BookPreviewPanel),
        width < 600 ? findsNothing : findsOneWidget,
        reason: 'רוחב $width',
      );
      expect(tester.takeException(), isNull);
    }
    expect(harness.tabsBloc.openedTabs, isEmpty);
  });
}

SearchState _searchState() => SearchState(
  searchQuery: 'תדע זרעך',
  configuration: const SearchConfiguration(currentFacets: ['/']),
  totalResults: 1,
  results: [
    SearchResult(
      id: BigInt.one,
      title: 'בראשית',
      reference: 'בראשית, פרק טו',
      text: 'ידע תדע כי־גר יהיה זרעך',
      segment: BigInt.from(389),
      isPdf: false,
      filePath: 'id:1',
      mergedCount: 1,
      merged: const [],
      textStatus: TextStatus.ok,
      continuesToNextLine: false,
    ),
  ],
);

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialSearchState) {
    emit(initialSearchState);
  }

  @override
  void add(SearchEvent event) {}
}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  @override
  void add(SettingsEvent event) {}
}

class _RecordingTabsBloc extends Bloc<TabsEvent, TabsState>
    implements TabsBloc {
  _RecordingTabsBloc() : super(TabsState.initial()) {
    on<TabsEvent>((event, emit) {
      if (event is OpenOrFocusTab) openedTabs.add(event.tab);
    });
  }

  final List<Object> openedTabs = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
