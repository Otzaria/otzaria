import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tour/models/tour_steps.dart';
import 'package:otzaria/tour/widgets/live_tip_card.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../navigation/small_screens/small_screens_fixture.dart';
import '../../support/golden_fonts.dart';
import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Arial',
    )..addFont(rootBundle.load('fonts/Tinos-Regular.ttf'))).load();
  });
  setUp(() {
    ShortcutHelper.isMacForTesting = false;
    ShortcutHelper.isWindowsForTesting = false;
  });
  tearDown(() {
    ShortcutHelper.isMacForTesting = null;
    ShortcutHelper.isWindowsForTesting = null;
  });

  testWidgets(
    'שלוש לחיצות עכבר בספרייה מציעות את קיצור הניווט המוגדר',
    (tester) async {
      final captureKey = GlobalKey();
      final library = await _pumpWindow(
        tester,
        size: const Size(1100, 800),
        captureKey: captureKey,
      );
      for (var click = 0; click < 2; click++) {
        await tester.tap(library, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(LiveTipCard), findsNothing);
      }
      await tester.tap(library, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 300));
      if (Platform.environment['OTZARIA_CAPTURE_UI'] == '1') {
        await _capture(tester, captureKey);
      }
      expect(find.byType(LiveTipCard), findsOneWidget);
      expect(find.textContaining('CTRL + ALT + L'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('סרגל תחתון בחלון צר סופר עכבר על התווית עצמה', (tester) async {
    final library = await _pumpWindow(tester, size: const Size(360, 640));
    expect(find.byType(NavigationBar), findsOneWidget);
    for (var click = 0; click < 2; click++) {
      await tester.tap(library, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(LiveTipCard), findsNothing);
    }
    await tester.tap(library, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LiveTipCard), findsOneWidget);
    final card = tester.getRect(find.byType(LiveTipCard));
    expect(card.left, greaterThanOrEqualTo(16));
    expect(card.right, lessThanOrEqualTo(344));
    expect(card.bottom, lessThanOrEqualTo(624));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('בחלון אמיתי קיצור מאפס, והפעלות מתוך הקוד אינן נספרות', (
    tester,
  ) async {
    final library = await _pumpWindow(tester, size: const Size(1100, 800));
    final item = tester.widget<NavRailItem>(
      find.byWidgetPredicate(
        (widget) => widget is NavRailItem && widget.label == 'ספרייה',
      ),
    );
    for (var i = 0; i < 3; i++) {
      item.onTap();
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LiveTipCard), findsNothing);
    for (var i = 0; i < 2; i++) {
      await tester.tap(library, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < 2; i++) {
      await tester.tap(library, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(LiveTipCard), findsNothing);
    }
    await tester.tap(library, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LiveTipCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

Future<Finder> _pumpWindow(
  WidgetTester tester, {
  required Size size,
  GlobalKey? captureKey,
}) async {
  await Settings.init(cacheProvider: MemorySettingsCache());
  await Settings.setValue<String>(TourSteps.statusKey, TourSteps.completed);
  const shortcut = {'key-shortcut-open-library-browser': 'ctrl+alt+l'};
  await Settings.setValue<String>(shortcut.keys.single, shortcut.values.single);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final wrap = smallScreenProviders(
    tester,
    screen: SmallScreen.home,
    size: size,
    compactMenuMode: false,
  );
  final settings = StubSettingsBloc(
    SettingsState.initial().copyWith(
      shortcuts: shortcut,
      isOfflineMode: true,
      compactMenuMode: false,
      compactMenuModeIsSet: true,
    ),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settings.close();
  });
  await tester.pumpWidget(
    wrap(
      BlocProvider<SettingsBloc>.value(
        value: settings,
        child: MaterialApp(
          theme: AppThemeData.light(
            AppThemeData.createColorScheme(
              AppSeedColors.defaultLight,
              Brightness.light,
            ),
            compactMenuMode: false,
          ),
          builder: (context, child) => SettingsTextScope(
            language: SettingsLanguage.hebrew,
            child: RepaintBoundary(key: captureKey, child: child!),
          ),
          home: const MainWindowScreen(),
        ),
      ),
    ),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(tester.takeException(), isNull);
  final railItem = find.byWidgetPredicate(
    (widget) => widget is NavRailItem && widget.label == 'ספרייה',
  );
  final library = railItem.evaluate().isNotEmpty
      ? find.descendant(of: railItem, matching: find.byType(IconButton))
      : find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('ספרייה'),
        );
  expect(library, findsOneWidget);
  return library;
}

Future<void> _capture(WidgetTester tester, GlobalKey key) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final name = Platform.environment['OTZARIA_CAPTURE_NAME'] ?? 'after';
      final file = File('docs/screenshots/issue-3433/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
