import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_search_index.dart';
import 'package:otzaria/settings/tabs/design_settings_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/golden_fonts.dart';

class _SettingsBloc extends Cubit<SettingsState> implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial());
  final events = <SettingsEvent>[];
  @override
  void add(SettingsEvent event) {
    events.add(event);
    if (event is UpdateReadingTabsPlacement) {
      emit(state.copyWith(readingTabsPlacement: event.placement));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });

  for (final mobile in [false, true]) {
    for (final language in [
      SettingsLanguage.hebrew,
      SettingsLanguage.english,
    ]) {
      testWidgets(
        'settings bottom ${mobile ? 'mobile' : 'desktop'} ${language == SettingsLanguage.hebrew ? 'he' : 'en'} (#2858)',
        (
          tester,
        ) async {
          DeviceChrome.debugMobileOverride = mobile;
          addTearDown(() => DeviceChrome.debugMobileOverride = null);
          tester.view.physicalSize = Size(mobile ? 360 : 1200, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final bloc = _SettingsBloc();
          addTearDown(() => tester.runAsync(bloc.close));
          await tester.pumpWidget(
            RepaintBoundary(
              key: const ValueKey('settings-2858-capture'),
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: AppThemeData.light(
                  AppThemeData.createColorScheme(
                    AppSeedColors.defaultLight,
                    Brightness.light,
                  ),
                  compactMenuMode: mobile,
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(1.3)),
                  child: child!,
                ),
                home: Directionality(
                  textDirection: language == SettingsLanguage.hebrew
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  child: SettingsTextScope(
                    language: language,
                    child: Scaffold(
                      body: BlocProvider<SettingsBloc>.value(
                        value: bloc,
                        child: const DesignSettingsTab(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          final controlFinder = find.byWidgetPredicate(
            (widget) =>
                widget is AppSegmentedControl<String> &&
                widget.options.any((option) => option.value == 'top'),
          );
          final before = Platform.environment['OTZARIA_2858_PHASE'] == 'before';
          if (before && mobile) {
            expect(controlFinder, findsNothing);
            if (language == SettingsLanguage.hebrew) {
              await tester.ensureVisible(find.text('צפיפות ממשק'));
              await tester.pump(const Duration(milliseconds: 250));
              await _captureSettings(tester);
            }
            await tester.pumpWidget(const SizedBox.shrink());
            return;
          }
          expect(controlFinder, findsOneWidget);
          final control = tester.widget<AppSegmentedControl<String>>(
            controlFinder,
          );
          if (before) {
            expect(control.options.map((option) => option.value), [
              'top',
              'side',
            ]);
            await tester.pumpWidget(const SizedBox.shrink());
            return;
          }
          expect(control.options.map((option) => option.value), [
            'top',
            'side',
            'bottom',
          ]);
          expect(control.currentValue, 'top');
          final bottom = find.descendant(
            of: controlFinder,
            matching: find.text(
              language == SettingsLanguage.hebrew ? 'למטה' : 'Bottom',
            ),
          );
          await tester.ensureVisible(bottom);
          await tester.pump();
          expect(bottom.hitTestable(), findsOneWidget);
          await tester.tap(bottom);
          await tester.pump();
          expect(bloc.events, [const UpdateReadingTabsPlacement('bottom')]);
          expect(
            tester
                .widget<AppSegmentedControl<String>>(controlFinder)
                .currentValue,
            'bottom',
          );
          expect(tester.takeException(), isNull);
          if (mobile && language == SettingsLanguage.hebrew) {
            await tester.ensureVisible(find.text('צפיפות ממשק'));
            await tester.pump(const Duration(milliseconds: 250));
            await _captureSettings(tester);
          }
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.only(
          mobile ? TargetPlatform.android : TargetPlatform.windows,
        ),
      );
    }
  }

  test(
    'the settings index finds bottom placement in Hebrew and English (#2858)',
    () {
      for (final (query, language) in [
        ('למטה', SettingsLanguage.hebrew),
        ('bottom', SettingsLanguage.english),
      ]) {
        final match = SettingsSearchIndex.search(query, language: language)
            .singleWhere(
              (entry) => entry.id == 'design.display.reading_tabs_placement',
            );
        expect(match.subtitleIn(language), contains(query));
      }
    },
  );
}

Future<void> _captureSettings(WidgetTester tester) async {
  final output = Platform.environment['OTZARIA_2858_CAPTURE_DIR'];
  if (output == null || output.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('settings-2858-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$output/settings-mobile-he.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
