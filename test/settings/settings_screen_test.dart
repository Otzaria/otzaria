// Regression test for: לחיצה על קטגוריה ב-sidebar של ההגדרות חייבת לאפס את
// שדה החיפוש. לפני התיקון, התוצאות (overrideContent) המשיכו להופיע כי
// `_changeTab` שינה רק את `_selectedIndex` בלי לנקות את `_searchQuery`.

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/search/settings_search_field.dart';
import 'package:otzaria/settings/search/settings_search_results_view.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/settings/widgets/back_to_reading_item.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';

import '../test_helpers/memory_cache_provider.dart';

class MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  group('MySettingsScreen — איפוס חיפוש בעת מעבר טאב', () {
    late MockSettingsBloc settingsBloc;
    late MockNavigationBloc navigationBloc;
    late _FakeSettingsRepository settingsRepository;

    setUp(() {
      settingsBloc = MockSettingsBloc();
      navigationBloc = MockNavigationBloc();
      settingsRepository = _FakeSettingsRepository();
      whenListen(
        settingsBloc,
        const Stream<SettingsState>.empty(),
        // שפה מקובעת: ברירת המחדל נגזרת משפת המערכת, והבדיקות כאן בוחנות
        // התנהגות ולא תרגום.
        initialState: SettingsState.initial().copyWith(
          settingsLanguageCode: SettingsLanguage.hebrew.code,
        ),
      );
      whenListen(
        navigationBloc,
        const Stream<NavigationState>.empty(),
        initialState: const NavigationState(currentScreen: Screen.settings),
      );
    });

    Widget buildScreen({bool inMainPageView = false}) {
      const screen = MySettingsScreen();
      return MaterialApp(
        home: RepositoryProvider<SettingsRepository>.value(
          value: settingsRepository,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<NavigationBloc>.value(value: navigationBloc),
            ],
            child: inMainPageView
                ? PageView(
                    scrollDirection: Axis.vertical,
                    physics: const NeverScrollableScrollPhysics(),
                    children: const [screen],
                  )
                : screen,
          ),
        ),
      );
    }

    // חריג מתועד מהימין הקבוע (הערת בעל הפרויקט, 4.11): בהגדרות הפס בקצה
    // ה-end של שפת ההגדרות, כמו לפני הכלל.
    for (final language in SettingsLanguage.values) {
      testWidgets('פס הגלילה בהגדרות בקצה ה-end (${language.code})', (
        tester,
      ) async {
        whenListen(
          settingsBloc,
          const Stream<SettingsState>.empty(),
          initialState: SettingsState.initial().copyWith(
            settingsLanguageCode: language.code,
          ),
        );
        await tester.binding.setSurfaceSize(const Size(1400, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(buildScreen());
        await tester.pumpAndSettle();
        final expected = language.textDirection == TextDirection.rtl
            ? ScrollbarOrientation.left
            : ScrollbarOrientation.right;
        final bars = tester.widgetList<Scrollbar>(find.byType(Scrollbar));
        expect(bars, isNotEmpty);
        for (final bar in bars) {
          expect(bar.scrollbarOrientation, expected);
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }

    testWidgets('דסקטופ: ESC ללא חיפוש משאיר את מסך ההגדרות', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.tap(find.byType(SettingsSearchField));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);

      await tester.pump();
      expect(find.byType(MySettingsScreen), findsOneWidget);
      expect(navigationBloc.state.currentScreen, Screen.settings);
    });

    testWidgets('דסקטופ: ESC עם חיפוש פעיל מנקה אותו ונשאר', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.tap(find.byType(SettingsSearchField));
      await tester.enterText(find.byType(EditableText), 'גופן');
      await tester.pump();
      expect(find.text('תוצאות חיפוש'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(find.text('תוצאות חיפוש'), findsNothing);
      expect(navigationBloc.state.currentScreen, Screen.settings);
    });

    // רשימה בלי primary יורשת את בקר המסך רק בנייד: בדסקטופ הגלגלת מהסרגל
    // ופס הגלילה של המסך לא הגיעו לתוצאות.
    testWidgets(
      'תוצאות החיפוש נגללות בגלגלת מהסרגל ובפס הגלילה של המסך',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1400, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(buildScreen());
        await tester.pump();
        await tester.tap(find.byType(SettingsSearchField));
        await tester.enterText(find.byType(EditableText), 'ה');
        await tester.pumpAndSettle();
        final results = find.byType(SettingsSearchResultsView);
        final position = tester
            .state<ScrollableState>(
              find.descendant(of: results, matching: find.byType(Scrollable)),
            )
            .position;

        final mouse = TestPointer(1, PointerDeviceKind.mouse)
          ..hover(tester.getCenter(find.byType(SidebarNavItem).first));
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 300)));
        await tester.pump();
        expect(position.pixels, 300, reason: 'גלגלת מעל הסרגל');

        // פס הגלילה בצד שמאל (RTL, חריג ההגדרות); לחיצה על המסילה מתחת
        // לסמן מדפדפת.
        final bar = tester.getRect(
          find.ancestor(of: results, matching: find.byType(Scrollbar)),
        );
        await tester.tapAt(
          bar.bottomLeft + const Offset(8, -40),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(position.pixels, greaterThan(300), reason: 'לחיצה על המסילה');

        // הרחבת חלון צר בונה מחדש את אזור התוכן, גם כשאין תוצאות.
        await tester.enterText(find.byType(EditableText), 'קקקקזזזז');
        await tester.binding.setSurfaceSize(const Size(400, 800));
        await tester.pump();
        await tester.binding.setSurfaceSize(const Size(1400, 900));
        await tester.pump();
        await tester.pump();
        expect(find.text('לא נמצאו הגדרות תואמות'), findsOneWidget);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'לחיצה על קטגוריה ב-sidebar (desktop) מנקה את שדה החיפוש',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1400, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildScreen());
        await tester.pump(); // SaferModeGuard postFrame
        await tester.pump();

        // הקלדה לשדה החיפוש
        final searchFieldFinder = find.byType(SettingsSearchField);
        expect(searchFieldFinder, findsOneWidget);
        final initial = tester.widget<SettingsSearchField>(searchFieldFinder);
        initial.controller.text = 'בדיקה';
        initial.onChanged('בדיקה');
        await tester.pump();
        expect(initial.controller.text, 'בדיקה');

        // לחיצה על קטגוריה אחרת (כתב) ב-sidebar
        await tester.tap(find.widgetWithText(SidebarNavItem, 'כתב'));
        await tester.pump();
        await tester.pump();

        // אחרי לחיצה — שדה החיפוש חייב להיות ריק
        final after = tester.widget<SettingsSearchField>(searchFieldFinder);
        expect(
          after.controller.text,
          isEmpty,
          reason: 'מעבר טאב חייב לאפס את שדה החיפוש',
        );
      },
    );

    // Regression test ל-issue #390: במצב חיפוש הכותרת הראשית והדגשת הלשונית
    // בצד נתקעו על הלשונית האחרונה שנפתחה, אף שהתוצאות חוצות-קטגוריות.
    testWidgets(
      'במצב חיפוש הכותרת היא "תוצאות חיפוש" ואף לשונית בצד אינה מודגשת',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1400, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildScreen());
        await tester.pump();
        await tester.pump();

        // לפני חיפוש — הכותרת היא שם הלשונית הראשונה (מראה) ולשונית אחת מודגשת.
        expect(find.text('תוצאות חיפוש'), findsNothing);
        expect(
          tester
              .widgetList<SidebarNavItem>(find.byType(SidebarNavItem))
              .where((item) => item.isSelected),
          isNotEmpty,
        );

        // הקלדה לשדה החיפוש
        final searchField = tester.widget<SettingsSearchField>(
          find.byType(SettingsSearchField),
        );
        searchField.controller.text = 'בדיקה';
        searchField.onChanged('בדיקה');
        await tester.pump();

        // הכותרת התחלפה ל"תוצאות חיפוש"
        expect(
          find.text('תוצאות חיפוש'),
          findsOneWidget,
          reason: 'במצב חיפוש הכותרת אינה שם הלשונית האחרונה',
        );

        // אף פריט בסרגל הצד אינו מודגש
        expect(
          tester
              .widgetList<SidebarNavItem>(find.byType(SidebarNavItem))
              .where((item) => item.isSelected),
          isEmpty,
          reason: 'במצב חיפוש אף לשונית אינה "פעילה"',
        );
      },
    );

    // "הגדרות" כתוב כבר בשורת הכותרת של החלון, ולכן לא חוזר מעל הלשוניות.
    for (final size in const [Size(1024, 600), Size(844, 390)]) {
      testWidgets('מחשב: "חזרה לקריאה" בראש הלשוניות ($size)', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(buildScreen());
        await tester.pumpAndSettle();
        expect(find.text('הגדרות'), findsNothing);

        // על קו אחד עם כותרת העמוד, והחץ והמילים מעל הטורים של הלשוניות.
        final back = find.byType(BackToReadingItem);
        final tab = find.widgetWithText(SidebarNavItem, 'מראה');
        Rect part(Finder parent, Type type) => tester.getRect(
          find.descendant(of: parent, matching: find.byType(type)),
        );
        final title = find.byWidgetPredicate(
          (w) => w is Text && w.data == 'מראה' && (w.style?.fontSize ?? 0) > 20,
        );
        expect(
          tester.getCenter(back).dy,
          moreOrLessEquals(tester.getCenter(title).dy, epsilon: 1),
        );
        expect(part(back, Text).right, part(tab, Text).right);
        expect(part(back, Icon).center.dx, part(tab, Icon).center.dx);

        await tester.tap(find.text('חזרה לקריאה'));
        verify(
          () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
        ).called(1);
      });
    }

    testWidgets('מובייל: רק החץ יוצא מתפריט ההגדרות, ולא Esc או Backspace', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(buildScreen());
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      verifyNever(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      );

      await tester.tap(find.byTooltip('חזרה לקריאה'));
      verify(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      ).called(1);
    });

    // מסכים צרים: כפתור "חזור" צריך להופיע בתוצאות חיפוש גם בתפריט הראשי,
    // ולחיצה עליו צריכה לסגור את החיפוש.
    testWidgets(
      'מובייל: כפתור "חזור" מופיע בתוצאות חיפוש מהתפריט וסוגר את החיפוש',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildScreen());
        await tester.pump();
        await tester.pump();

        // בתפריט הראשי (ללא חיפוש) אין כפתור חזור
        expect(find.byTooltip('חזור (Esc)'), findsNothing);

        // הקלדה → מצב חיפוש
        final field = tester.widget<SettingsSearchField>(
          find.byType(SettingsSearchField),
        );
        field.controller.text = 'בדיקה';
        field.onChanged('בדיקה');
        await tester.pump();

        // כעת מוצג "חזור" וגם הכותרת "תוצאות חיפוש"
        expect(find.byTooltip('חזור (Esc)'), findsOneWidget);
        expect(find.text('תוצאות חיפוש'), findsOneWidget);

        // לחיצה על חזור — החיפוש נסגר וחוזרים לתפריט
        await tester.tap(find.byTooltip('חזור (Esc)'));
        await tester.pump();

        final after = tester.widget<SettingsSearchField>(
          find.byType(SettingsSearchField),
        );
        expect(after.controller.text, isEmpty);
        expect(find.text('תוצאות חיפוש'), findsNothing);
        expect(
          find.byTooltip('חזור (Esc)'),
          findsNothing,
          reason: 'חזרנו לתפריט הראשי ולכן אין כפתור חזור',
        );
      },
    );

    testWidgets(
      'מובייל: "חזור" בתוך טאב סוגר את החיפוש ונשאר בטאב',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildScreen());
        await tester.pump();
        await tester.pump();

        // פתיחת טאב "כתב" מהתפריט
        await tester.tap(find.widgetWithText(ListTile, 'כתב'));
        await tester.pump();
        await tester.pump();

        // חיפוש בתוך הטאב
        final field = tester.widget<SettingsSearchField>(
          find.byType(SettingsSearchField),
        );
        field.controller.text = 'בדיקה';
        field.onChanged('בדיקה');
        await tester.pump();
        expect(find.text('תוצאות חיפוש'), findsOneWidget);

        // חזור — סוגר את החיפוש ונשאר בטאב (לא חוזר לתפריט)
        await tester.tap(find.byTooltip('חזור (Esc)'));
        await tester.pump();
        await tester.pump();

        final after = tester.widget<SettingsSearchField>(
          find.byType(SettingsSearchField),
        );
        expect(after.controller.text, isEmpty);
        expect(find.text('תוצאות חיפוש'), findsNothing);
        expect(
          find.byTooltip('חזור (Esc)'),
          findsOneWidget,
          reason: 'נשארנו בתוך הטאב ולכן כפתור החזור עדיין מוצג',
        );
      },
    );
    testWidgets('מובייל: כותרת ההגדרות מודגשת בתפריט ובתוך טאב (issue #1503)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.pump();

      // סרגל הכותרת בטלפון הוא AppTopBar (q10 Q8b), והכותרת בסגנון הכותרת שלו
      // (titleLarge; בערכת הנושא של האפליקציה w600), כמו בשאר המסכים.
      int? expectedWeight() => AppTopBar.titleStyle(
        tester.element(find.byType(AppTopBar)),
      ).fontWeight?.value;
      int? appBarTitleWeight() => tester
          .widget<Text>(
            find.descendant(
              of: find.byType(AppTopBar),
              matching: find.byType(Text),
            ),
          )
          .style
          ?.fontWeight
          ?.value;

      await tester.tap(find.widgetWithText(ListTile, 'כתב'));
      await tester.pump();
      await tester.pump();

      expect(appBarTitleWeight(), expectedWeight());
    });

    testWidgets('מובייל: החץ חוזר מלשונית לתפריט, ובתפריט לקריאה', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.pump();

      Finder inBar(Finder matching) =>
          find.descendant(of: find.byType(AppTopBar), matching: matching);
      expect(inBar(find.byTooltip('חזרה לקריאה')), findsOneWidget);
      expect(inBar(find.text('הגדרות')), findsOneWidget);

      await tester.tap(find.widgetWithText(ListTile, 'כתב'));
      await tester.pump();
      await tester.pump();

      expect(inBar(find.text('כתב')), findsOneWidget);
      expect(inBar(find.byTooltip('חזרה לקריאה')), findsNothing);
      await tester.tap(inBar(find.byTooltip('חזור (Esc)')));
      await tester.pump();
      expect(inBar(find.byTooltip('חזרה לקריאה')), findsOneWidget);
      verifyNever(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      );
    });

    // "קיצורי מקשים" זמין רק בדסקטופ (ShortcutsSettingsTab מציג במובייל
    // "זמין רק בדסקטופ"), ולכן אסור שהשורה תופיע ברשימת המובייל.
    testWidgets('מובייל: "קיצורי מקשים" אינו ברשימת ההגדרות', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.binding.setSurfaceSize(const Size(411, 731));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.pump();

      expect(find.text('קיצורי מקשים'), findsNothing);
      expect(find.text('מערכת'), findsWidgets, reason: 'שאר הטאבים נשארו');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('דסקטופ: "קיצורי מקשים" מוצג בסרגל הצד', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.pump();

      expect(
        find.widgetWithText(SidebarNavItem, 'קיצורי מקשים'),
        findsOneWidget,
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('טאבלט Android: "קיצורי מקשים" אינו בסרגל הצד', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.binding.setSurfaceSize(const Size(900, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.pump();

      expect(find.text('קיצורי מקשים'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('חלון דסקטופ צר: "קיצורי מקשים" נשאר בתפריט', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tester.binding.setSurfaceSize(const Size(411, 731));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.pump();

      expect(find.text('קיצורי מקשים'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    // באפליקציה המסך יושב ב-PageView שאינו נגלל; הוא תופס את מקשי הגלילה של
    // Flutter לפני ה-PrimaryScrollController.
    testWidgets(
      'מקשי הדפדוף והחצים גוללים את התוכן בפתיחה ואחרי בחירת לשונית',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1400, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        double contentOffset() => tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(SettingsTabScrollView),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position
            .pixels;
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        Future<void> expectKeysScrollContent(String when) async {
          expect(contentOffset(), 0, reason: when);
          await press(LogicalKeyboardKey.pageDown);
          expect(contentOffset(), greaterThan(0), reason: '$when: PageDown');
          await press(LogicalKeyboardKey.pageUp);
          expect(contentOffset(), 0, reason: '$when: PageUp');
          await press(LogicalKeyboardKey.arrowDown);
          expect(contentOffset(), greaterThan(0), reason: '$when: ↓');
          await press(LogicalKeyboardKey.arrowUp);
          expect(contentOffset(), 0, reason: '$when: ↑');
          await press(LogicalKeyboardKey.end);
          expect(contentOffset(), greaterThan(0), reason: '$when: End');
          await press(LogicalKeyboardKey.home);
          expect(contentOffset(), 0, reason: '$when: Home');
        }

        await tester.pumpWidget(buildScreen(inMainPageView: true));
        await tester.pumpAndSettle();
        // כמו MainWindowScreen במעבר למסך ההגדרות.
        FocusRepository.of(
          tester.element(find.byType(MySettingsScreen)),
        ).requestSettingsFocus();
        await tester.pump();
        await expectKeysScrollContent('פתיחת ההגדרות');

        await tester.tap(find.widgetWithText(SidebarNavItem, 'כתב'));
        await tester.pumpAndSettle();
        await expectKeysScrollContent('לשונית מהסרגל');
      },
      variant: TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.android,
      }),
    );

    for (final size in const [Size(1400, 900), Size(420, 800)]) {
      testWidgets('משדה החיפוש: ↓ נכנס לתוצאה הראשונה, PageDown גולל ($size)', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(buildScreen(inMainPageView: true));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(SettingsSearchField));
        await tester.enterText(find.byType(EditableText), 'ספר');
        await tester.pumpAndSettle();
        final results = find.byType(SettingsSearchResultsView);
        final position = tester
            .stateList<ScrollableState>(
              find.ancestor(of: results, matching: find.byType(Scrollable)),
            )
            .followedBy(
              tester.stateList<ScrollableState>(
                find.descendant(of: results, matching: find.byType(Scrollable)),
              ),
            )
            .map((state) => state.position)
            .firstWhere((position) => position.maxScrollExtent > 0);

        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(position.pixels, greaterThan(0));
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pumpAndSettle();
        expect(position.pixels, 0);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final focused = FocusManager.instance.primaryFocus!;
        expect(
          find.ancestor(
            of: find.byElementPredicate((e) => e == focused.context),
            matching: results,
          ),
          findsOneWidget,
        );
        final firstTop = focused.rect.top;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus!.rect.top,
          greaterThan(firstTop),
        );
      });
    }
  });
}
