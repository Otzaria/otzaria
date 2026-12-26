// חלונית הניווט נפתחת מעצמה רק כשיש לה מקום ליד הספר (DESIGN_SYSTEM §5.3.1).
// ההשוואה הייתה לרוחב החלון ולא לרוחב הקורא, ולכן בחלון של 820 עד 895 (ועם
// עמודת כרטיסיות עד 1115) היא נפתחה כשכבה עם הצללה על הספר.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/search/utils/search_result_opener.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {}

/// פותח תוצאת חיפוש בחלון בגודל [window]; האם הקורא נפתח עם החלונית.
Future<bool> _opensPane(
  WidgetTester tester,
  Size window, {
  bool pdf = false,
  bool fullscreen = false,
  double sideInsets = 0,
  String searchText = 'ויצא',
}) async {
  tester.view
    ..physicalSize = window
    ..devicePixelRatio = 1
    ..padding = FakeViewPadding(left: sideInsets, right: sideInsets);
  addTearDown(tester.view.reset);
  final bloc = _TabsBloc();
  whenListen(
    bloc,
    const Stream<TabsState>.empty(),
    initialState: TabsState.initial(),
  );
  addTearDown(bloc.close);
  late BuildContext context;
  await tester.pumpWidget(
    MultiBlocProvider(
      key: UniqueKey(),
      providers: [
        BlocProvider<TabsBloc>.value(value: bloc),
        BlocProvider<WindowFullscreenCubit>(
          create: (_) => WindowFullscreenCubit(
            initial: fullscreen,
            persist: (_) async {},
          ),
        ),
      ],
      child: Builder(
        builder: (value) {
          context = value;
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  final tab = await openSearchResultInReader(
    context,
    resolvedBook: pdf
        ? PdfBook(title: 'בראשית', path: '/books/genesis.pdf')
        : TextBook(title: 'בראשית', categoryId: 1),
    title: 'בראשית',
    reference: 'ויצא',
    segment: 29,
    isPdf: pdf,
    filePath: '/books/genesis',
    searchText: searchText,
    searchOptions: const {},
    alternativeWords: const {},
    spacingValues: const {},
    inBook: const InBookSearchParameters(
      searchMode: SearchMode.exact,
      distance: 0,
    ),
  );
  addTearDown(tab!.dispose);
  return switch (tab) {
    TextBookTab() => tab.blocState.showLeftPane,
    PdfBookTab() => tab.showLeftPane.value,
    _ => throw StateError('$tab'),
  };
}

void main() {
  setUpAll(() => registerFallbackValue(CloseAllTabs()));
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  // 300 לחלונית ו-520 לטקסט, ועוד עמודת הניווט (74) והקו שלה (1).
  testWidgets('כרטיסיות למעלה: הסף הוא 895 ולא 820', (tester) async {
    expect(await _opensPane(tester, const Size(820, 800)), isFalse);
    expect(await _opensPane(tester, const Size(894, 800)), isFalse);
    expect(await _opensPane(tester, const Size(895, 800)), isTrue);
    expect(await _opensPane(tester, const Size(1400, 900)), isTrue);
  });

  // מצומצם בחלון צר מ-840: 225 לחלונית ולא 300 ([AppDensity.widthScaleOf]).
  testWidgets('מצומצם: החלונית צרה יותר ונכנסת כבר מתחת ל-800', (tester) async {
    // אוטומטי בחלון נמוך: עמודת ניווט של 52.
    expect(await _opensPane(tester, const Size(797, 412)), isFalse);
    expect(await _opensPane(tester, const Size(798, 412)), isTrue);
    await Settings.setValue(SettingsRepository.keyCompactMenuMode, true);
    // נבחר: עמודת אייקונים, 40 במחשב ו-48 במגע.
    expect(await _opensPane(tester, const Size(793, 800)), isFalse);
    expect(await _opensPane(tester, const Size(794, 800)), isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(await _opensPane(tester, const Size(785, 800)), isFalse);
    expect(await _opensPane(tester, const Size(786, 800)), isTrue);
    // מעבר הסף של 840 לא סוגר אותה: 270 וטקסט של 520 עדיין נכנסים.
    expect(await _opensPane(tester, const Size(840, 800)), isTrue);
    debugDefaultTargetPlatformOverride = null;
    await Settings.setValue(SettingsRepository.keyCompactMenuMode, false);
    expect(await _opensPane(tester, const Size(873, 412)), isFalse);
  });

  testWidgets('עמודת כרטיסיות בצד נחסרת, ברוחב השמור או מכווצת', (
    tester,
  ) async {
    await Settings.setValue(
      SettingsRepository.keyReadingTabsPlacement,
      SettingsRepository.readingTabsPlacementSide,
    );
    expect(await _opensPane(tester, const Size(1114, 800)), isFalse);
    expect(await _opensPane(tester, const Size(1115, 800)), isTrue);
    await Settings.setValue(
      SettingsRepository.keyReadingTabsColumnWidth,
      300.0,
    );
    expect(await _opensPane(tester, const Size(1194, 800)), isFalse);
    expect(await _opensPane(tester, const Size(1195, 800)), isTrue);
    await Settings.setValue(
      SettingsRepository.keyReadingTabsColumnCollapsed,
      true,
    );
    expect(await _opensPane(tester, const Size(942, 800)), isFalse);
    expect(await _opensPane(tester, const Size(943, 800)), isTrue);
  });

  testWidgets('מסך מלא: בלי העמודות, הקורא ברוחב החלון', (tester) async {
    await Settings.setValue(
      SettingsRepository.keyReadingTabsPlacement,
      SettingsRepository.readingTabsPlacementSide,
    );
    expect(
      await _opensPane(tester, const Size(819, 800), fullscreen: true),
      isFalse,
    );
    expect(
      await _opensPane(tester, const Size(820, 800), fullscreen: true),
      isTrue,
    );
  });

  testWidgets('שולי מסך (מגרעת בטלפון לרוחב) אינם מקום לקורא', (tester) async {
    expect(
      await _opensPane(tester, const Size(932, 430), sideInsets: 59),
      isFalse,
    );
    expect(await _opensPane(tester, const Size(932, 430)), isTrue);
  });

  testWidgets('PDF: 200 לתוכן, ולא מתחת לחלון של 600', (tester) async {
    expect(await _opensPane(tester, const Size(599, 800), pdf: true), isFalse);
    expect(await _opensPane(tester, const Size(600, 800), pdf: true), isTrue);
    expect(await _opensPane(tester, const Size(860, 800), pdf: true), isTrue);
  });

  testWidgets('"פתוחה כברירת מחדל": אותו תנאי, גם בתוצאת חיפוש', (
    tester,
  ) async {
    await Settings.setValue('key-default-sidebar-open', true);
    expect(
      await _opensPane(tester, const Size(411, 800), searchText: ''),
      isFalse,
    );
    expect(await _opensPane(tester, const Size(411, 800)), isFalse);
    expect(await _opensPane(tester, const Size(860, 800)), isFalse);
    expect(
      await _opensPane(tester, const Size(1400, 800), searchText: ''),
      isTrue,
    );
  });
}
