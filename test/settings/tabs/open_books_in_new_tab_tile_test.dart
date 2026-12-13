import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/tabs/design_settings_tab.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

const _title = 'פתיחת ספרים בכרטיסייה חדשה';

void main() {
  setUpAll(() {
    registerFallbackValue(const UpdateOpenBooksInNewTab(true));
  });
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<_SettingsBloc> pump(
    WidgetTester tester, {
    required String mode,
    required double width,
    required double scale,
    bool enabled = false,
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    DeviceChrome.debugMobileOverride = width == 360;
    addTearDown(() {
      tester.view.reset();
      DeviceChrome.debugMobileOverride = null;
    });
    final colors = ColorScheme.fromSeed(
      seedColor: mode == 'white' ? Colors.white : Colors.blue,
      brightness: mode == 'dark' ? Brightness.dark : Brightness.light,
    );
    final theme = mode == 'dark'
        ? AppThemeData.dark(colors, compactMenuMode: false)
        : AppThemeData.light(
            colors,
            compactMenuMode: false,
            variant: mode == 'white'
                ? AppThemeVariant.white
                : AppThemeVariant.standard,
          );
    final bloc = _SettingsBloc();
    whenListen(
      bloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        openBooksInNewTab: enabled,
      ),
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 800),
              textScaler: TextScaler.linear(scale),
            ),
            child: SettingsTextScope(
              language: language,
              child: BlocProvider<SettingsBloc>.value(
                value: bloc,
                child: const Scaffold(body: DesignSettingsTab()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final title = language == SettingsLanguage.english
        ? 'Open books in a new tab'
        : _title;
    await tester.ensureVisible(find.text(title));
    await tester.pumpAndSettle();
    return bloc;
  }

  for (final mode in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1000.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('מתג עותק חדש $mode width=$width scale=$scale (#6182)', (
          tester,
        ) async {
          final bloc = await pump(
            tester,
            mode: mode,
            width: width,
            scale: scale,
          );
          final tile = find.ancestor(
            of: find.text(_title),
            matching: find.byType(SettingsSwitchTile),
          );
          expect(tester.widget<SettingsSwitchTile>(tile).value, isFalse);
          await tester.tap(find.text(_title));
          await tester.pump();
          expect(verify(() => bloc.add(captureAny())).captured, [
            const UpdateOpenBooksInNewTab(true),
          ]);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  }

  testWidgets('העדפה פעילה מתורגמת וניתנת לכיבוי במקלדת (#6182)', (
    tester,
  ) async {
    final bloc = await pump(
      tester,
      mode: 'light',
      width: 1000,
      scale: 1.3,
      enabled: true,
      language: SettingsLanguage.english,
    );
    final title = find.text('Open books in a new tab');
    final tile = find.ancestor(
      of: title,
      matching: find.byType(SettingsSwitchTile),
    );
    expect(tester.widget<SettingsSwitchTile>(tile).value, isTrue);
    await tester.tap(title);
    await tester.pump();
    expect(verify(() => bloc.add(captureAny())).captured, [
      const UpdateOpenBooksInNewTab(false),
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(verify(() => bloc.add(captureAny())).captured, [
      const UpdateOpenBooksInNewTab(false),
    ]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final language in SettingsLanguage.values) {
    testWidgets(
      'התיאור במצב כבוי אומר מתי חוזרים לכרטיסייה קיימת ${language.code} (#6945)',
      (tester) async {
        await pump(
          tester,
          mode: 'light',
          width: 1000,
          scale: 1,
          language: language,
        );
        expect(
          find.text(
            language == SettingsLanguage.english
                ? 'For a normal open, a book that is already open opens in '
                      'its existing tab. '
                      'From the library, reference lookup or search, only '
                      'when that tab is at the same place'
                : 'בפתיחה רגילה, ספר שכבר פתוח ייפתח בכרטיסייה הקיימת שלו. '
                      'מהספרייה, '
                      'מאיתור או מחיפוש, רק כשהיא באותו מקום',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('עשויה'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
