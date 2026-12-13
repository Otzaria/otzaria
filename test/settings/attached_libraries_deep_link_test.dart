import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/plugins/services/plugin_deep_link_policy.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/search/settings_anchor.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/tabs/design_settings_tab.dart';
import 'package:otzaria/settings/tabs/library_settings_tab.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../helpers/memory_settings_cache.dart';
import '../navigation/small_screens/small_screens_fixture.dart';
import '../support/golden_fonts.dart';
import '../test_helpers/second_test_view.dart';

class _AttachedLibrariesBloc extends Cubit<AttachedLibrariesState>
    implements AttachedLibrariesBloc {
  _AttachedLibrariesBloc() : super(const AttachedLibrariesState());

  @override
  void add(AttachedLibrariesEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _link = 'otzaria://open/settings/library/attached-databases';
const _cardId = 'library.attached_libraries';

Finder _within(AppWindowKeys keys, Finder matching) => find.descendant(
  of: find.byKey(keys.mainWindowScreen),
  matching: matching,
);

Finder _anchor(AppWindowKeys keys) => _within(
  keys,
  find.byWidgetPredicate((w) => w is SettingsAnchor && w.cardId == _cardId),
);

bool _hasFlash(WidgetTester tester, Finder anchor) => tester
    .widgetList<Container>(
      find.descendant(of: anchor, matching: find.byType(Container)),
    )
    .any(
      (w) =>
          w.decoration is BoxDecoration &&
          ((w.decoration as BoxDecoration).boxShadow?.isNotEmpty ?? false),
    );

Future<void> _pumpFrames(WidgetTester tester, [int count = 10]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<List<AppWindowKeys>> _mount(
  WidgetTester tester, {
  SmallScreen screen = SmallScreen.settings,
  Size size = const Size(1200, 700),
  Future<void> Function()? focusWindow,
}) async {
  await Settings.init(cacheProvider: MemorySettingsCache());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(AppWindowKeys.resetForTest);
  addTearDown(SettingsSearchRegistry.instance.consumePendingRequest);
  final keys = [
    AppWindowKeys(id: const AppWindowId('settings-link-first')),
    AppWindowKeys(id: const AppWindowId('settings-link-second')),
  ];
  final scheme = AppThemeData.createColorScheme(
    AppSeedColors.defaultLight,
    Brightness.light,
  );
  final views = [
    tester.view,
    SecondTestView(tester.view)
      ..physicalSize = size
      ..devicePixelRatio = 1,
  ];
  await tester.pumpWidget(
    ViewCollection(
      views: [
        for (var index = 0; index < keys.length; index++)
          View(
            view: views[index],
            child:
                smallScreenProviders(
                  tester,
                  screen: screen,
                  size: size,
                  compactMenuMode: false,
                  windowKeys: keys[index],
                  focusWindow: focusWindow,
                )(
                  MaterialApp(
                    navigatorKey: keys[index].navigator,
                    localizationsDelegates: const [
                      GlobalCupertinoLocalizations.delegate,
                      GlobalMaterialLocalizations.delegate,
                      GlobalWidgetsLocalizations.delegate,
                    ],
                    supportedLocales: const [Locale('he', 'IL')],
                    locale: const Locale('he', 'IL'),
                    theme: AppThemeData.light(scheme, compactMenuMode: false),
                    home: BlocProvider<AttachedLibrariesBloc>(
                      create: (_) => _AttachedLibrariesBloc(),
                      child: MainWindowScreen(
                        key: keys[index].mainWindowScreen,
                      ),
                    ),
                  ),
                ),
          ),
      ],
    ),
    wrapWithView: false,
  );
  await _pumpFrames(tester);
  expect(tester.takeException(), isNull);
  return keys;
}

SettingsScreenController _controller(WidgetTester tester, AppWindowKeys keys) =>
    tester
        .widget<MySettingsScreen>(_within(keys, find.byType(MySettingsScreen)))
        .controller!;

Future<bool> _dispatchPluginClick(AppWindowKeys keys) async {
  final uri = Uri.parse(_link);
  final target = PluginDeepLinkPolicy.dispatchUriForUserNavigation(
    uri,
    NavigationAction(
      request: URLRequest(url: WebUri(_link)),
      isForMainFrame: true,
      navigationType: NavigationType.LINK_ACTIVATED,
    ),
  );
  if (target == null) return false;
  // זו כניסת הקישור שבה משתמש PluginTabPage אחרי אישור המחווה ב-WebView.
  return keys.mainWindowScreen.currentState!.handleInternalDeepLink(
    target.toString(),
  );
}

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('לחיצה פנימית על הקישור אינה תלויה בהעלאת החלון', (
    tester,
  ) async {
    var focusRequests = 0;
    final keys = await _mount(
      tester,
      screen: SmallScreen.home,
      focusWindow: () async {
        focusRequests++;
        throw StateError('window focus failed');
      },
    );

    expect(await _dispatchPluginClick(keys[0]), isTrue);
    await _pumpFrames(tester, 20);

    expect(focusRequests, 0);
    expect(_anchor(keys[0]), findsOneWidget);
    expect(_anchor(keys[1]), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('קישור התוסף פותח את הספרייה רק בחלון המקור', (tester) async {
    final keys = await _mount(tester);
    final first = _controller(tester, keys[0]);
    final second = _controller(tester, keys[1]);
    expect(identical(first, second), isFalse);
    AppWindowKeys.activate(keys[1]);

    expect(await _dispatchPluginClick(keys[0]), isTrue);
    await _pumpFrames(tester);

    expect(_within(keys[0], find.byType(LibrarySettingsTab)), findsOneWidget);
    expect(_within(keys[1], find.byType(DesignSettingsTab)), findsOneWidget);
    expect(_within(keys[1], find.byType(LibrarySettingsTab)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('שני עוגנים זהים: גלילה והבזק נשארים בחלון המקור', (
    tester,
  ) async {
    final keys = await _mount(tester);
    for (final key in keys) {
      _controller(tester, key).openTab(SettingsTab.library);
    }
    await _pumpFrames(tester);
    final firstAnchor = _anchor(keys[0]);
    final secondAnchor = _anchor(keys[1]);
    expect(firstAnchor, findsOneWidget);
    expect(secondAnchor, findsOneWidget);
    final firstPosition = Scrollable.of(tester.element(firstAnchor)).position;
    final secondPosition = Scrollable.of(tester.element(secondAnchor)).position;
    expect(firstPosition.pixels, 0);
    expect(secondPosition.pixels, 0);
    AppWindowKeys.activate(keys[1]);

    expect(await _dispatchPluginClick(keys[0]), isTrue);
    await _pumpFrames(tester, 7);

    expect(firstPosition.pixels, greaterThan(0));
    expect(secondPosition.pixels, 0);
    final windowRect = tester.getRect(find.byKey(keys[0].mainWindowScreen));
    expect(windowRect.overlaps(tester.getRect(firstAnchor)), isTrue);
    expect(_hasFlash(tester, firstAnchor), isTrue);
    expect(_hasFlash(tester, secondAnchor), isFalse);
    expect(tester.takeException(), isNull);
    await _pumpFrames(tester, 15);
  });

  testWidgets('קישור לפני פתיחת ההגדרות בחלון צר מגיע לכרטיס', (tester) async {
    final keys = await _mount(
      tester,
      screen: SmallScreen.home,
      size: const Size(360, 800),
    );
    expect(_within(keys[0], find.byType(MySettingsScreen)), findsNothing);
    expect(await _dispatchPluginClick(keys[0]), isTrue);
    await _pumpFrames(tester);
    expect(_within(keys[0], find.byType(LibrarySettingsTab)), findsOneWidget);
    expect(_within(keys[1], find.byType(MySettingsScreen)), findsNothing);
    final anchor = _anchor(keys[0]);
    expect(anchor, findsOneWidget);
    final viewport = tester.getRect(find.byKey(keys[0].mainWindowScreen));
    expect(viewport.overlaps(tester.getRect(anchor)), isTrue);
    expect(tester.takeException(), isNull);
    await _pumpFrames(tester, 15);
  });

  testWidgets('פירוק החלונות לפני הגלילה אינו משאיר בקשה מאוחרת', (
    tester,
  ) async {
    final keys = await _mount(tester);
    expect(await _dispatchPluginClick(keys[0]), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFrames(tester, 20);
    expect(tester.takeException(), isNull);
  });

  testWidgets('בקשה חדשה מבטלת את הגלילה וההבזק של הקישור הקודם', (
    tester,
  ) async {
    final keys = await _mount(tester);
    expect(await _dispatchPluginClick(keys[0]), isTrue);
    _controller(tester, keys[0]).openTab(SettingsTab.design);
    await _pumpFrames(tester, 20);
    expect(_within(keys[0], find.byType(DesignSettingsTab)), findsOneWidget);
    expect(_anchor(keys[0]), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
