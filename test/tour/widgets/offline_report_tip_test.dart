import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/models/tour_steps.dart';
import 'package:otzaria/tour/view/tour_overlay_screen.dart';
import 'package:otzaria/tour/widgets/live_tip_card.dart';

import '../../design_system/contracts/contract_harness.dart';
import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';

void main() {
  setUpAll(() async {
    await loadGoldenFonts();
    // חיצי מסלול ההגדרות חסרים ב־Rubik; משתמשים במשפחת fallback של הממשק.
    await (FontLoader(
      'Arial',
    )..addFont(rootBundle.load('fonts/Tinos-Regular.ttf'))).load();
  });
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await Settings.setValue<String>(TourSteps.statusKey, TourSteps.completed);
  });

  // לכל טיפ: מספר ההפעלות שקדמו להפעלה הנוכחית והטיפים שכבר נסגרו לפניו.
  final tipCases = [
    (LiveTipId.offlineReportsHint, 3, [LiveTipId.customFoldersHint]),
    (
      LiveTipId.reportProblemsHint,
      5,
      [
        LiveTipId.customFoldersHint,
        LiveTipId.offlineReportsHint,
        LiveTipId.shortcutsHint,
      ],
    ),
  ];

  for (final (tipId, launches, resolved) in tipCases) {
    for (final (name, language, size, scale, brightness, white) in [
      (
        'he-light-narrow',
        SettingsLanguage.hebrew,
        const Size(360, 640),
        1.0,
        Brightness.light,
        false,
      ),
      (
        'he-dark-narrow',
        SettingsLanguage.hebrew,
        const Size(360, 640),
        1.3,
        Brightness.dark,
        false,
      ),
      (
        'en-light-narrow',
        SettingsLanguage.english,
        const Size(360, 640),
        1.3,
        Brightness.light,
        false,
      ),
      (
        'en-white-short',
        SettingsLanguage.english,
        const Size(420, 500),
        1.3,
        Brightness.light,
        true,
      ),
      (
        'he-white-wide',
        SettingsLanguage.hebrew,
        const Size(1100, 800),
        1.3,
        Brightness.light,
        true,
      ),
      (
        'en-dark-wide',
        SettingsLanguage.english,
        const Size(1100, 800),
        1.0,
        Brightness.dark,
        false,
      ),
    ]) {
      testWidgets('טיפ ${tipId.name} נשאר קריא וניתן לסגירה — $name', (
        tester,
      ) async {
        await Settings.setValue<int>(LiveTipStorage.launchCountKey, launches);
        await Settings.setValue<String>(
          LiveTipStorage.resolvedTipsKey,
          resolved.map((tip) => tip.name).join(','),
        );
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final cubit = TourCubit()..registerSession();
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
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: BlocProvider.value(
                    value: cubit,
                    child: Scaffold(
                      body: Stack(
                        fit: StackFit.expand,
                        children: [
                          TourOverlayScreen(onStepChanged: (_) {}),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(minutes: 2));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(LiveTipCard), findsOneWidget);
        final cardRect = tester.getRect(find.byType(LiveTipCard));
        expect(cardRect.left, greaterThanOrEqualTo(16));
        expect(cardRect.top, greaterThanOrEqualTo(16));
        expect(cardRect.right, lessThanOrEqualTo(size.width - 16));
        expect(cardRect.bottom, lessThanOrEqualTo(size.height - 16));
        final context = tester.element(find.byType(LiveTipCard));
        final description = liveTipSpecs
            .singleWhere((tip) => tip.id == tipId)
            .description;
        expect(find.text(context.settingsText(description)), findsOneWidget);
        final dismiss = find.text(context.settingsText('הבנתי')).hitTestable();
        final dismissAll = find
            .text(context.settingsText('אל תציג טיפים נוספים'))
            .hitTestable();
        expect(dismiss, findsOneWidget);
        expect(dismissAll, findsOneWidget);
        await tester.tap(dismiss);
        await tester.pumpAndSettle();
        expect(find.byType(LiveTipCard), findsNothing);
        expect(cubit.state.resolvedTips, contains(tipId));
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }
  }
}
