import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_invocation_source.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/view/tour_overlay_screen.dart';
import 'package:otzaria/tour/widgets/live_tip_card.dart';

import '../../design_system/contracts/contract_harness.dart';
import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';

void main() {
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Arial',
    )..addFont(rootBundle.load('fonts/Tinos-Regular.ttf'))).load();
  });
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    ShortcutHelper.isMacForTesting = false;
    ShortcutHelper.isWindowsForTesting = false;
  });
  tearDown(() {
    ShortcutHelper.isMacForTesting = null;
    ShortcutHelper.isWindowsForTesting = null;
  });

  for (final (name, language, size, brightness, white) in [
    (
      'he-light-narrow',
      SettingsLanguage.hebrew,
      const Size(360, 640),
      Brightness.light,
      false,
    ),
    (
      'he-dark-narrow',
      SettingsLanguage.hebrew,
      const Size(360, 640),
      Brightness.dark,
      false,
    ),
    (
      'en-light-narrow',
      SettingsLanguage.english,
      const Size(360, 640),
      Brightness.light,
      false,
    ),
    (
      'en-white-short',
      SettingsLanguage.english,
      const Size(420, 500),
      Brightness.light,
      true,
    ),
    (
      'he-white-wide',
      SettingsLanguage.hebrew,
      const Size(1100, 800),
      Brightness.light,
      true,
    ),
    (
      'en-dark-wide',
      SettingsLanguage.english,
      const Size(1100, 800),
      Brightness.dark,
      false,
    ),
  ]) {
    testWidgets('הטיפ מתורגם, גלוי וניתן להשתקה בטקסט ×1.3 — $name', (
      tester,
    ) async {
      const shortcutKey = 'key-shortcut-open-library-browser';
      const shortcut = 'ctrl+shift+alt+f12';
      await Settings.setValue(shortcutKey, shortcut);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final cubit = TourCubit(delayedTipSchedules: const []);
      addTearDown(cubit.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: white
              ? AppThemeData.light(
                  AppThemeData.createColorScheme(
                    AppSeedColors.white,
                    brightness,
                  ),
                  compactMenuMode: false,
                )
              : appTheme(brightness),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: SettingsTextScope(
              language: language,
              child: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(1.3),
                ),
                child: BlocProvider.value(
                  value: cubit,
                  child: Scaffold(
                    body: Stack(
                      fit: StackFit.expand,
                      children: [
                        TourOverlayScreen(
                          onStepChanged: (_) {},
                          targetRectResolver: (_) =>
                              Rect.fromLTWH(size.width - 64, 60, 48, 48),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 3; i++) {
        cubit.recordShortcutInvocation(
          settingKey: shortcutKey,
          source: ShortcutInvocationSource.mouse,
        );
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final card = find.byType(LiveTipCard);
      expect(card, findsOneWidget);
      final rect = tester.getRect(card);
      expect(rect.left, greaterThanOrEqualTo(16));
      expect(rect.top, greaterThanOrEqualTo(16));
      expect(rect.right, lessThanOrEqualTo(size.width - 16));
      expect(rect.bottom, lessThanOrEqualTo(size.height - 16));
      final context = tester.element(card);
      final spec = liveTipSpecById(LiveTipId.libraryShortcutHint);
      expect(
        find.text(
          context.settingsText(
            spec.description,
            args: {
              'action': context.settingsText('ספרייה'),
              'shortcut': ShortcutHelper.formatShortcutForDisplay(shortcut),
            },
          ),
        ),
        findsOneWidget,
      );
      final texts = find.descendant(of: card, matching: find.byType(RichText));
      for (final element in texts.evaluate()) {
        final paragraph = element.findRenderObject()! as RenderParagraph;
        expect(paragraph.didExceedMaxLines, isFalse);
      }
      expect(
        find.text(context.settingsText('הבנתי')).hitTestable(),
        findsOneWidget,
      );
      final mute = find
          .text(context.settingsText('אל תציג טיפים נוספים'))
          .hitTestable();
      expect(mute, findsOneWidget);
      await tester.tap(mute);
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(cubit.state.resolvedTips, LiveTipId.values.toSet());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
}
