// חלונית הניווט נפתחת מעצמה רק כשיש לה מקום ליד הספר (DESIGN_SYSTEM §5.3.1).
// ההשוואה הייתה לרוחב החלון ולא לרוחב הקורא, ולכן בחלון של 820 עד 895 (ועם
// עמודת כרטיסיות עד 1115) היא נפתחה כשכבה עם הצללה על הספר.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/core/input/input_modality.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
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
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';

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
  PointerDeviceKind? pointer,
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
      child: InputModalityScope(
        adaptTheme: true,
        child: Builder(
          builder: (value) {
            context = value;
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  if (pointer != null) {
    final gesture = await tester.createGesture(kind: pointer);
    await gesture.down(const Offset(20, 20));
    await gesture.up();
  }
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
    debugDefaultTargetPlatformOverride = null;
    await Settings.setValue(SettingsRepository.keyCompactMenuMode, false);
    expect(await _opensPane(tester, const Size(873, 412)), isFalse);
  });

  // חלונית שהייתה לצד הטקסט עברה אל מעליו כשהחלון גדל מ-839 ל-840.
  testWidgets('מצומצם: משנכנסה, היא נכנסת בכל חלון רחב יותר', (tester) async {
    await Settings.setValue(SettingsRepository.keyCompactMenuMode, true);
    await Settings.setValue(
      SettingsRepository.keyReadingTabsPlacement,
      SettingsRepository.readingTabsPlacementSide,
    );
    for (final (collapsed, paneWidth) in [
      (true, 300.0),
      (false, 300.0),
      (true, 500.0),
      (false, 500.0),
    ]) {
      await Settings.setValue(
        SettingsRepository.keyReadingTabsColumnCollapsed,
        collapsed,
      );
      await Settings.setValue('key-sidebar-width', paneWidth);
      late BuildContext context;
      await tester.pumpWidget(
        Builder(
          builder: (value) {
            context = value;
            return const SizedBox.shrink();
          },
        ),
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var fitted = false;
      for (var width = 700.0; width <= 1400; width++) {
        tester.view.physicalSize = Size(width, 800);
        final fits = readingLeftPaneFitsSideBySide(
          screenWidth: readingLayoutWidthOf(context),
        );
        expect(fits || !fitted, isTrue, reason: '$collapsed $paneWidth $width');
        fitted = fits;
      }
      expect(fitted, isTrue);
    }
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('נייד עם עכבר: עמודת האייקונים 40, והחלונית נפתחת בהתאם', (
    tester,
  ) async {
    await Settings.setValue(SettingsRepository.keyCompactMenuMode, true);
    const size = Size(786, 800);
    expect(await _opensPane(tester, size), isFalse);
    for (final (pointer, opens) in [
      (PointerDeviceKind.mouse, true),
      (PointerDeviceKind.touch, false),
    ]) {
      expect(
        await _opensPane(tester, size, pointer: pointer),
        opens,
        reason: '$pointer',
      );
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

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

  // היסטוריה, סימניות ושולחנות עבודה נעוצות תופסות 290 (ומעל 1200 — 340)
  // ליד הקורא. בלעדיהן בחישוב, חלונית הניווט נפתחה כשכבה מעל ה-PDF.
  testWidgets('חלונית פס הכותרת הנעוצה נחסרת מרוחב הקורא', (tester) async {
    final flyouts = TitleBarFlyoutController.current;
    addTearDown(() {
      if (flyouts.isPinned) flyouts.togglePin();
      flyouts.close();
    });
    const narrow = Size(780, 800);
    expect(await _opensPane(tester, narrow, pdf: true), isTrue);
    for (final flyout in TitleBarFlyout.values) {
      flyouts.open(flyout);
      // צפה: מעל הקורא, ואינה מצרה אותו.
      expect(await _opensPane(tester, narrow, pdf: true), isTrue);
      flyouts.togglePin();
      expect(
        await _opensPane(tester, narrow, pdf: true),
        isFalse,
        reason: '$flyout',
      );
      expect(
        await _opensPane(tester, const Size(864, 800), pdf: true),
        isFalse,
      );
      expect(await _opensPane(tester, const Size(865, 800), pdf: true), isTrue);
      expect(await _opensPane(tester, const Size(1184, 800)), isFalse);
      expect(await _opensPane(tester, const Size(1185, 800)), isTrue);
      // החלון צר מכדי לנעוץ: היא צפה, וכל הרוחב לקורא.
      expect(await _opensPane(tester, const Size(760, 800), pdf: true), isTrue);
      flyouts.togglePin();
    }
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
