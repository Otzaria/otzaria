import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/bloc/find_ref_bloc.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/view/find_ref_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/side_panel_harness.dart';
import 'small_screens/small_screens_fixture.dart';

/// issue #7786: פתיחת האיתור (חלונית שמקבלת פוקוס לשדה החיפוש) ביטלה את
/// הטקסט שנבחר בספר, וגם אחרי סגירת האיתור הבחירה כבר לא הייתה.
void main() {
  testWidgets('פתיחת האיתור וסגירתו שומרות את הבחירה בספר (issue #7786)', (
    tester,
  ) async {
    final otherFocus = FocusNode();
    addTearDown(otherFocus.dispose);
    addTearDown(resetTestSidePanels);
    final copied = <({String plainText, String htmlText})>[];
    debugSelectedTextCopyHandler = copied.add;
    addTearDown(() => debugSelectedTextCopyHandler = null);
    final previousLifecycle = tester.binding.lifecycleState;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        previousLifecycle ?? AppLifecycleState.detached,
      ),
    );
    await Settings.init(cacheProvider: MemorySettingsCache());
    const size = Size(1280, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wrap = smallScreenProviders(
      tester,
      screen: SmallScreen.reader,
      size: size,
    );
    final findRef = FindRefBloc(findRefRepository: FindRefRepository());
    addTearDown(findRef.close);
    await tester.pumpWidget(
      wrap(
        BlocProvider<FindRefBloc>.value(
          value: findRef,
          child: MaterialApp(
            localizationsDelegates: const [
              GlobalCupertinoLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: const [Locale('he', 'IL')],
            locale: const Locale('he', 'IL'),
            theme: AppThemeData.light(
              AppThemeData.createColorScheme(
                AppSeedColors.defaultLight,
                Brightness.light,
              ),
              compactMenuMode: false,
            ).copyWith(platform: TargetPlatform.windows),
            home: Stack(
              children: [
                const MainWindowScreen(),
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: 100,
                  child: Material(child: TextField(focusNode: otherFocus)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shortcut(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    await settle();
    final line = find
        .descendant(
          of: find.byType(TextBookViewerBloc, skipOffstage: false),
          matching: find.textContaining(
            '(ב)',
            findRichText: true,
            skipOffstage: false,
          ),
          skipOffstage: false,
        )
        .first;
    final region = find
        .ancestor(
          of: line,
          matching: find.bySubtype<SelectableRegion>(skipOffstage: false),
        )
        .first;
    String selected() {
      final text = StringBuffer();
      void visit(RenderObject object) {
        if (object is RenderParagraph) {
          final plain = object.text.toPlainText(includeSemanticsLabels: false);
          for (final selection in object.selections) {
            text.write(selection.textInside(plain));
          }
        }
        object.visitChildren(visit);
      }

      visit(tester.renderObject(region));
      return text.toString();
    }

    final rect = tester.getRect(line);
    final gesture = await tester.startGesture(
      rect.center,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(-15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump(kDoubleTapTimeout);
    tester
        .state<SelectableRegionState>(region)
        .selectAll(SelectionChangedCause.keyboard);
    await tester.pump();
    final before = selected();
    expect(before, contains('(ב)'));
    final owner = tester.widget<SelectableRegion>(region).focusNode!;
    expect(owner.hasFocus, isTrue);
    await shortcut(LogicalKeyboardKey.keyC);
    expect(copied, hasLength(1));

    Finder navButton(String label) => find.descendant(
      of: find.byWidgetPredicate((w) => w is NavRailItem && w.label == label),
      matching: find.byType(IconButton),
    );

    await tester.tap(navButton('איתור'));
    await settle();
    expect(find.byType(FindRefPanel), findsOneWidget);
    expect(selected(), before, reason: 'כשהאיתור פתוח');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(find.byType(FindRefPanel), findsNothing);
    expect(selected(), before, reason: 'אחרי סגירת האיתור');
    expect(owner.hasFocus, isTrue);
    await shortcut(LogicalKeyboardKey.keyC);
    expect(copied, hasLength(2));
    expect(copied.last, copied.first);

    final window = find.byType(MainWindowScreen);
    final tabs = tester.element(window).read<TabsBloc>();
    final original = tabs.state.currentTab! as TextBookTab;
    final result = TextBookTab(
      book: TextBook(title: 'שמות'),
      index: 0,
      blocOverride: original.bloc,
    );
    final panel = find.byType(FindRefPanel);
    for (final switchWhileOpen in [false, true]) {
      await tester.tap(navButton('איתור'));
      await settle();
      expect(panel, findsOneWidget);
      expect(selected(), before, reason: 'באיתור שנפתח שוב');
      if (!switchWhileOpen) testSidePanels.close();
      // ה-fixture מקבל את מצב הטאבים ישירות במקום לטפל ב-AddTab.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      tabs.emit(
        tabs.state.copyWith(tabs: [original, result], currentTabIndex: 1),
      );
      await settle();
      if (switchWhileOpen) {
        expect(panel, findsOneWidget);
        expect(selected(), before, reason: 'הטאב השתנה כשהאיתור פתוח');
        testSidePanels.close();
        await settle();
      }
      expect(panel, findsNothing);
      expect(tabs.state.currentTabIndex, 1);
      expect(selected(), before, reason: 'אחרי סגירת האיתור בטאב אחר');
      expect(owner.hasFocus, isFalse);

      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      tabs.emit(tabs.state.copyWith(currentTabIndex: 0));
      await settle();
      expect(selected(), before, reason: 'בחזרה לטאב המקורי');
      expect(owner.hasFocus, isTrue);
    }

    await tester.tap(navButton('איתור'));
    await settle();
    testSidePanels.openSearch(
      SearchPanelRequest(
        existingTab: SearchingTab.newSearch('חיפוש', 'בראשית'),
      ),
    );
    await settle();
    final search = find.byType(SearchDialog);
    expect(search, findsOneWidget);
    expect(panel, findsNothing);
    expect(selected(), before, reason: 'כשהחיפוש החליף את האיתור');
    expect(owner.hasFocus, isFalse);
    testSidePanels.close();
    await settle();
    expect(selected(), before, reason: 'אחרי סגירת החיפוש');
    expect(owner.hasFocus, isTrue);

    await tester.tap(navButton('ספרייה'));
    await settle();
    expect(testSidePanels.panel, SidePanel.library);
    expect(selected(), before, reason: 'כשהספרייה פתוחה');
    await tester.tap(navButton('איתור'));
    await settle();
    expect(panel, findsOneWidget);
    expect(selected(), before, reason: 'במעבר מהספרייה לאיתור');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(selected(), before, reason: 'אחרי סגירת שתי החלוניות');
    expect(owner.hasFocus, isTrue);

    for (final navigateWhileOpen in [false, true]) {
      if (!navigateWhileOpen) {
        await tester.tap(navButton('הגדרות'));
        await settle();
      }
      await tester.tap(navButton('איתור'));
      await settle();
      expect(panel, findsOneWidget);
      if (navigateWhileOpen) {
        tester
            .element(window)
            .read<NavigationBloc>()
            .add(const NavigateToScreen(Screen.settings));
      } else {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await settle();
      expect(panel, findsNothing);
      expect(selected(), before, reason: 'בהגדרות אחרי סגירת האיתור');
      expect(owner.hasFocus, isFalse);
      await tester.tap(find.text('חזרה לקריאה'));
      await settle();
      expect(selected(), before, reason: 'בחזרה מההגדרות לעיון');
      expect(owner.hasFocus, isTrue);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
