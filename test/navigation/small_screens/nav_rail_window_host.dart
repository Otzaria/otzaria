// עמודת הניווט בחלון הראשי האמיתי, עם שלושה פריטים מוצמדים (שני כלים מובנים
// ותוסף בלי אייקון משלו) וערכת נושא שנגזרת מההגדרה כמו ב-App.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import 'small_screens_fixture.dart';

const navRailPluginTitle = 'חידון יומי';

Future<void> loadNavRailFonts() async {
  await loadGoldenFonts();
  await (FontLoader(
    'Roboto',
  )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  await (FontLoader(
    AppFonts.defaultFont,
  )..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'))).load();
}

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: 'com.example.quiz',
  name: navRailPluginTitle,
  version: '1.0.0',
  installPath: '/plugins/quiz',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  pinnedToNavRail: true,
  showInTools: true,
  networkAccessGranted: false,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'com.example.quiz',
    name: navRailPluginTitle,
    version: '1.0.0',
    description: 'test',
    author: 'tester',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.x',
    permissions: [],
    networkEnabled: false,
    networkAllowlist: [],
    toolTabTitle: navRailPluginTitle,
    toolTabOrder: 900,
    defaultPinned: false,
    publishedDataTypes: [],
  ),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

/// [compact]: הבחירה ב"צפיפות ממשק"; null הוא "אוטומטי".
Future<void> pumpNavRailWindow(
  WidgetTester tester, {
  required Size size,
  required bool? compact,
  bool touch = false,
  bool pinned = true,
  double textScale = 1,
  String language = 'he',
  Brightness brightness = Brightness.light,
  SmallScreen screen = SmallScreen.home,
}) async {
  await Settings.init(cacheProvider: MemorySettingsCache());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final wrap = smallScreenProviders(
    tester,
    screen: screen,
    size: size,
    compactMenuMode: compact,
  );
  DeviceChrome.debugMobileOverride = touch;
  final scheme = AppThemeData.createColorScheme(
    brightness == Brightness.light
        ? AppSeedColors.defaultLight
        : AppSeedColors.defaultDark,
    brightness,
  );
  await tester.pumpWidget(
    wrap(
      BlocBuilder<SettingsBloc, SettingsState>(
        builder: (context, state) => SmallWindowBuilder(
          builder: (isSmallWindow) => MaterialApp(
            debugShowCheckedModeBanner: false,
            scrollBehavior: const EdgeScrollbarBehavior.right(),
            localizationsDelegates: const [
              GlobalCupertinoLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: const [Locale('he', 'IL')],
            locale: const Locale('he', 'IL'),
            theme:
                AppThemeData.light(
                  scheme,
                  compactMenuMode: state.compactMenuModeFor(
                    isSmallWindow: isSmallWindow,
                  ),
                ).copyWith(
                  platform: touch
                      ? TargetPlatform.android
                      : TargetPlatform.windows,
                ),
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: textScale,
              maxScaleFactor: textScale,
              child: SettingsTextScope(
                language: resolveSettingsLanguage(state.settingsLanguageCode),
                child: child!,
              ),
            ),
            home: const MainWindowScreen(),
          ),
        ),
      ),
    ),
  );
  if (pinned || language != 'he') {
    updateNavRailSettings(
      tester,
      (state) => state.copyWith(
        settingsLanguageCode: language,
        builtInToolsPinnedToNavRail: pinned
            ? {'builtin.calendar', 'builtin.shamor_zachor'}
            : null,
      ),
    );
  }
  if (pinned) {
    final plugins = tester
        .element(find.byType(MainWindowScreen))
        .read<PluginSystemBloc>();
    (plugins as dynamic).emit(PluginSystemLoaded([_plugin()]));
  }
  await settleNavRailWindow(tester);
}

void updateNavRailSettings(
  WidgetTester tester,
  SettingsState Function(SettingsState state) change,
) {
  final bloc = tester
      .element(find.byType(MainWindowScreen))
      .read<SettingsBloc>();
  (bloc as dynamic).emit(change(bloc.state));
}

/// פריימים קצובים ולא pumpAndSettle: יש במסכים אנימציות שלא נגמרות.
Future<void> settleNavRailWindow(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder navRailItem(String label) =>
    find.byWidgetPredicate((w) => w is NavRailItem && w.label == label);

Finder navRailButton(String label) => find.descendant(
  of: navRailItem(label),
  matching: find.byType(IconButton),
);

/// הסרגל כולו: אזור הגלילה שעוטף את הפריטים.
Finder navRailViewport() => find.ancestor(
  of: find.byType(NavRailItem).first,
  matching: find.byType(SingleChildScrollView),
);

/// כמה מהפריטים נראים בשלמותם בלי גלילה.
int fullyVisibleNavRailItems(WidgetTester tester) {
  final rail = tester.getRect(navRailViewport());
  return find
      .byType(NavRailItem)
      .evaluate()
      .map((e) => tester.getRect(find.byWidget(e.widget)))
      .where((r) => r.top >= rail.top - .01 && r.bottom <= rail.bottom + .01)
      .length;
}
