import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../test_helpers/memory_cache_provider.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialState) {
    emit(initialState);
  }

  void replaceResults(List<SearchResult> results) {
    emit(state.copyWith(results: results));
  }

  @override
  void add(SearchEvent event) {}
}

/// issue #6716: לחיצה אחת על תוצאה פותחת את התצוגה המקדימה לצד הרשימה.
/// הרשימה מצטמצמת, הכרטיסים נשברים לשורות נוספות ומתארכים — והכרטיס שנלחץ
/// נדחף מטה עד שיצא מהחלון. התוצאה שנבחרה חייבת להישאר במקומה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const resultCount = 20;
  const viewportHeight = 700.0;

  late _StaticSearchBloc searchBloc;
  late _MockSettingsBloc settingsBloc;
  late SearchingTab tab;

  final sibling = MergedSibling(
    id: BigInt.from(999),
    title: 'בראשית',
    reference: 'בראשית, תוצאה מאוחדת',
    segment: BigInt.from(999),
    isPdf: false,
    filePath: 'id:1',
  );

  List<SearchResult> buildResults({
    int repetitions = 5,
    bool withSibling = false,
  }) => [
    for (var i = 0; i < resultCount; i++)
      SearchResult(
        id: BigInt.from(i + 1),
        title: 'בראשית',
        reference: 'בראשית, קטע $i',
        // שורה ארוכה אחת: ברוחב מלא היא נשברת למעט שורות, וברוחב המצומצם
        // שליד התצוגה המקדימה — לפי שתיים ויותר.
        text: List.filled(
          repetitions,
          'ידע תדע כי־גר יהיה זרעך בארץ לא להם ועבדום וענו אותם '
          'ארבע מאות שנה וגם את הגוי אשר יעבדו דן אנכי',
        ).join(' '),
        segment: BigInt.from(100 + i),
        isPdf: false,
        filePath: 'id:1',
        mergedCount: withSibling && i == 6 ? 2 : 1,
        merged: withSibling && i == 6 ? [sibling] : const [],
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
        results: buildResults(),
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
    TextDirection direction = TextDirection.rtl,
    double textScale = 1.0,
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = const Size(1280, viewportHeight);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data:
              MediaQuery.of(
                context,
              ).copyWith(
                textScaler: TextScaler.linear(textScale),
                disableAnimations: disableAnimations,
              ),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TantivySearchResults(tab: tab, showPreviewPane: true),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// ממתין לזיהוי הספר מול הקטלוג ולסיום אנימציית החלונית.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder titleOf(int i) => find.text('בראשית, קטע $i').first;

  /// גולל עד שהכרטיס [i] באמצע החלון — כמו "תוצאה 6" בדיווח.
  Future<double> scrollToMiddle(
    WidgetTester tester,
    int i, {
    double alignment = 0.5,
  }) async {
    await tester.scrollUntilVisible(
      find.text('בראשית, קטע $i'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final top = tester.getRect(titleOf(i)).top;
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(position.pixels + top - viewportHeight * alignment);
    await tester.pumpAndSettle();
    return tester.getRect(titleOf(i)).top;
  }

  void expectInPlace(WidgetTester tester, int i, double before) {
    final rect = tester.getRect(titleOf(i));
    expect(
      rect.top,
      closeTo(before, 2),
      reason: 'התוצאה שנבחרה (קטע $i) חייבת להישאר במקומה',
    );
    expect(rect.bottom, lessThanOrEqualTo(viewportHeight));
  }

  Future<void> checkOpenAndClose(WidgetTester tester) async {
    final before = await scrollToMiddle(tester, 6);

    await tester.tap(titleOf(6));
    await settle(tester);
    expect(tab.previewTarget.value?.segment, 106);
    expectInPlace(tester, 6, before);

    // לחיצה חוזרת סוגרת את התצוגה — הרשימה מתרחבת, והכרטיס עדיין במקומו.
    await tester.tap(titleOf(6));
    await settle(tester);
    expect(tab.previewTarget.value, isNull);
    expectInPlace(tester, 6, before);
  }

  testWidgets('לחיצה על תוצאה באמצע הרשימה משאירה אותה במקומה', (
    tester,
  ) async {
    await pumpResults(tester);
    await checkOpenAndClose(tester);
  });

  testWidgets('סגירה בכפתור הסגירה משאירה את התוצאה במקומה', (tester) async {
    await pumpResults(tester);
    final before = await scrollToMiddle(tester, 6);
    await tester.tap(titleOf(6));
    await settle(tester);
    expectInPlace(tester, 6, before);

    await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
    await settle(tester);
    expect(tab.previewTarget.value, isNull);
    expectInPlace(tester, 6, before);
  });

  testWidgets('גלילה של המשתמש אחרי הפתיחה אינה נדרסת', (tester) async {
    await pumpResults(tester);
    await scrollToMiddle(tester, 6);
    await tester.tap(titleOf(6));
    await settle(tester);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(0);
    await tester.pumpAndSettle();
    // שינוי רוחב שאינו קשור לבחירה (גרירת חלון) — הגלילה נשארת בראש.
    tester.view.physicalSize = const Size(1200, viewportHeight);
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
  });

  testWidgets('החלפת תצוגה מקדימה משחררת את העיגון הקודם', (
    tester,
  ) async {
    searchBloc.replaceResults(buildResults(repetitions: 2));
    await pumpResults(tester);
    await scrollToMiddle(tester, 6, alignment: 0.7);
    await tester.tap(titleOf(6));
    await settle(tester);
    expect(tab.previewTarget.value?.segment, 106);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final offset = position.pixels;
    expect(tester.getRect(titleOf(5)).top, inInclusiveRange(0, viewportHeight));
    await tester.tap(titleOf(5));
    await settle(tester);
    expect(tab.previewTarget.value?.segment, 105);
    expect(position.pixels, offset);

    final oldTop = tester.getRect(titleOf(6)).top;
    tester.view.physicalSize = const Size(1050, viewportHeight);
    await tester.pumpAndSettle();
    expect(tester.getRect(titleOf(6)).top, isNot(closeTo(oldTop, 2)));

    final selectedTop = tester.getRect(titleOf(5)).top;
    await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
    await settle(tester);
    expect(tab.previewTarget.value, isNull);
    expectInPlace(tester, 5, selectedTop);
  });

  testWidgets('העיגון נשמר כשהאנימציות כבויות', (tester) async {
    await pumpResults(tester, disableAnimations: true);
    await checkOpenAndClose(tester);
  });

  testWidgets('תוצאה מאוחדת מעגנת את הכרטיס שלה', (tester) async {
    searchBloc.replaceResults(buildResults(repetitions: 2, withSibling: true));
    await pumpResults(tester);
    await scrollToMiddle(tester, 6);
    await tester.tap(find.text('נמצאו 2 תוצאות'));
    await settle(tester);
    final before = tester.getRect(titleOf(6)).top;

    await tester.tap(find.text('${sibling.title} — ${sibling.reference}'));
    await settle(tester);
    expect(tab.previewTarget.value?.segment, 999);
    expectInPlace(tester, 6, before);

    await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
    await settle(tester);
    expect(tab.previewTarget.value, isNull);
    expectInPlace(tester, 6, before);
  });

  testWidgets('גם משמאל לימין', (tester) async {
    await pumpResults(tester, direction: TextDirection.ltr);
    await checkOpenAndClose(tester);
  });

  testWidgets('גם בהגדלת טקסט 1.3', (tester) async {
    await pumpResults(tester, textScale: 1.3);
    await checkOpenAndClose(tester);
  });
}
