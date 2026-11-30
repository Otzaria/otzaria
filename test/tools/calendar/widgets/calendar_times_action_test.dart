import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/dialogs/zmanim_settings_dialog.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_times_panel.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import '../../../support/golden_fonts.dart';
import '../../../test_helpers/memory_cache_provider.dart';

class _CalendarCubit extends MockCubit<CalendarState>
    implements CalendarCubit {}

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await loadGoldenFonts();
  });

  for (final (width, touch) in [
    (260.0, false),
    (340.0, false),
    (260.0, true),
    (340.0, true),
  ]) {
    testWidgets('זמנים נוספים והעיר נגישים בחלונית ברוחב $width, מגע: $touch', (
      tester,
    ) async {
      final cubit = _CalendarCubit();
      final state = CalendarState.initial().copyWith(
        selectedCity: 'ירושלים',
        selectedGregorianDate: DateTime(2026, 11, 30),
        enabledZmanim: const {'sunset'},
        dailyTimes: const {'sunset': '16:35'},
      );
      whenListen(
        cubit,
        const Stream<CalendarState>.empty(),
        initialState: state,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await cubit.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme:
              AppThemeData.light(
                AppThemeData.createColorScheme(
                  AppSeedColors.defaultLight,
                  Brightness.light,
                ),
                compactMenuMode: false,
              ).copyWith(
                materialTapTargetSize: touch
                    ? MaterialTapTargetSize.padded
                    : MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.standard,
              ),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: SizedBox(
                  width: width,
                  child: BlocProvider<CalendarCubit>.value(
                    value: cubit,
                    child: CalendarTimesPanel(
                      state: state,
                      onOpenCalendarCalculationPage: (_) async {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final action = find.widgetWithText(BarButton, 'זמנים נוספים');
      expect(action, findsOneWidget);
      final city = find.byType(AppDropdownField<String>);
      expect(city, findsOneWidget);
      final panelRect = tester.getRect(find.byType(CalendarTimesPanel));
      for (final control in [action, city]) {
        final rect = tester.getRect(control);
        expect(rect.left, greaterThanOrEqualTo(panelRect.left));
        expect(rect.right, lessThanOrEqualTo(panelRect.right));
      }
      expect(tester.getRect(action).overlaps(tester.getRect(city)), isFalse);
      for (final text in ['זמנים נוספים', 'ירושלים']) {
        final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
        expect(paragraph.didExceedMaxLines, isFalse, reason: text);
      }
      expect(tester.takeException(), isNull);

      if (touch) {
        final target = tester.getRect(action);
        expect(target.height, greaterThanOrEqualTo(kMinInteractiveDimension));
        expect(target.width, greaterThanOrEqualTo(kMinInteractiveDimension));
        await tester.tapAt(Offset(target.center.dx, target.top + 1));
      } else {
        await tester.tap(action);
      }
      await tester.pumpAndSettle();
      expect(find.byType(ZmanimSettingsContent), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
}
