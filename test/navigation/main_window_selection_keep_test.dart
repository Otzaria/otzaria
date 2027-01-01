import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

import '../helpers/memory_settings_cache.dart';
import 'small_screens/small_screens_fixture.dart';

/// issue #6946: מעבר להגדרות שחרר את הטקסט שנבחר בספר, ובחזרה לעיון הבחירה
/// כבר לא הייתה.
void main() {
  testWidgets('מעבר להגדרות וחזרה לעיון שומר את הבחירה בספר', (tester) async {
    final otherFocus = FocusNode();
    addTearDown(otherFocus.dispose);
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
    await tester.pumpWidget(
      wrap(
        MaterialApp(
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

    final navigation = tester
        .element(find.byType(MainWindowScreen))
        .read<NavigationBloc>();
    Finder navButton(String label) => find.descendant(
      of: find.byWidgetPredicate((w) => w is NavRailItem && w.label == label),
      matching: find.byType(IconButton),
    );

    await tester.tap(navButton('הגדרות'));
    await settle();
    expect(navigation.state.currentScreen, Screen.settings);
    expect(selected(), before, reason: 'במסך ההגדרות');
    expect(owner.hasFocus, isFalse);
    expect(owner.canRequestFocus, isFalse);
    owner.requestFocus();
    await shortcut(LogicalKeyboardKey.keyC);
    expect(owner.hasFocus, isFalse);
    expect(copied, hasLength(1));

    await tester.tap(find.text('חזרה לקריאה'));
    await settle();
    expect(navigation.state.currentScreen, Screen.reading);
    expect(selected(), before, reason: 'בחזרה לעיון');
    expect(owner.hasFocus, isTrue);
    await shortcut(LogicalKeyboardKey.keyC);
    expect(copied, hasLength(2));
    expect(copied.last, copied.first);

    final focus = FocusRepository.of(
      tester.element(find.byType(MainWindowScreen)),
    );
    expect(focus.screenCanRestoreForTesting(), isTrue);
    tester.view.physicalSize = const Size(1200, 780);
    focus.scheduleRestoreDebounced();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(selected(), before);
    expect(owner.hasFocus, isTrue);

    otherFocus.requestFocus();
    await tester.pump();
    expect(otherFocus.hasPrimaryFocus, isTrue);
    expect(selected(), isEmpty);
    await shortcut(LogicalKeyboardKey.keyC);
    expect(copied, hasLength(2));

    owner.requestFocus();
    await tester.pump();
    tester
        .state<SelectableRegionState>(region)
        .selectAll(SelectionChangedCause.keyboard);
    await tester.pump();
    expect(selected(), isNotEmpty);
    navigation.add(const NavigateToScreen(Screen.settings));
    await settle();
    otherFocus.requestFocus();
    await tester.pump();
    navigation.add(const NavigateToScreen(Screen.reading));
    await settle();
    expect(otherFocus.hasPrimaryFocus, isTrue);
    expect(selected(), isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
