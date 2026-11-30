import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/tabs/text_settings_tab.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_display/view/text_display_bar_button.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

import '../helpers/memory_settings_cache.dart';
import '../navigation/small_screens/small_screens_fixture.dart';
import '../support/golden_fonts.dart';

const _globalAction = ValueKey('text-display-global-settings');
const _runnerChannel = MethodChannel('otzaria/multiwindow');

class _RaiseWindowGate {
  _RaiseWindowGate(this.keys);

  final AppWindowKeys keys;
  final _release = Completer<void>();
  int requests = 0;
  bool popupWasClosed = false;

  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'raiseSelf') {
      requests++;
      popupWasClosed = !(keys.navigator.currentState?.canPop() ?? true);
      await _release.future;
    }
    return null;
  }

  void release() {
    if (!_release.isCompleted) _release.complete();
  }
}

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) => events.add(event));
  }

  final events = <SettingsEvent>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _fonts() async {
  await loadGoldenFonts();
  final loader = FontLoader('Roboto')
    ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
  await loader.load();
}

class _ReaderFixture {
  const _ReaderFixture({
    required this.keys,
    required this.settings,
    required this.navigation,
    required this.reader,
    required this.snapshot,
    required this.raiseWindow,
  });

  final AppWindowKeys keys;
  final _SettingsBloc settings;
  final NavigationBloc navigation;
  final TextBookBloc reader;
  final TextBookLoaded snapshot;
  final _RaiseWindowGate raiseWindow;
}

Future<_ReaderFixture> _mountReader(
  WidgetTester tester, {
  bool perBook = false,
  bool saferMode = false,
}) async {
  const size = Size(1100, 850);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final previousKeys = AppWindowKeys.current;
  final keys = AppWindowKeys(id: const AppWindowId('display-settings-owner'));
  AppWindowKeys.activate(keys);
  addTearDown(() => AppWindowKeys.activate(previousKeys));
  if (saferMode) {
    await SettingsRepository().updateProtectedModePassword(
      'controlled password',
    );
  }
  final settings = _SettingsBloc(
    SettingsState.initial().copyWith(
      isOfflineMode: true,
      settingsLanguageCode: 'he',
      enablePerBookSettings: perBook,
      protectedModeEnabled: saferMode,
    ),
  );
  addTearDown(settings.close);
  final wrap = smallScreenProviders(
    tester,
    screen: SmallScreen.reader,
    size: size,
  );
  final wrapped = wrap(
    BlocProvider<SettingsBloc>.value(
      value: settings,
      child: SettingsTextScope(
        language: SettingsLanguage.hebrew,
        child: MaterialApp(
          navigatorKey: keys.navigator,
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
          ),
          home: MainWindowScreen(key: keys.mainWindowScreen),
        ),
      ),
    ),
  ) as AppWindowScope;
  // The internal deep link first raises its owner through the runner. Keep
  // this native boundary under the widget clock and observe its ordering.
  final raiseWindow = _RaiseWindowGate(keys);
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_runnerChannel, raiseWindow.handle);
  addTearDown(() {
    raiseWindow.release();
    messenger.setMockMethodCallHandler(_runnerChannel, null);
  });
  await tester.pumpWidget(
    AppWindowScope(
      controller: wrapped.controller,
      geometry: wrapped.geometry,
      keys: keys,
      role: wrapped.role,
      child: wrapped.child,
    ),
  );
  await _frames(tester);
  // PageView may initialize the adjacent protected settings page. Dismissing
  // its startup prompt must not authorize the later explicit navigation.
  if (saferMode && find.byType(SaferModePasswordDialog).evaluate().isNotEmpty) {
    Navigator.of(
      tester.element(find.byType(SaferModePasswordDialog)),
    ).pop(false);
    await _frames(tester);
  }
  final context = tester.element(find.byType(TextBookDisplayBarButton).first);
  final reader = context.read<TextBookBloc>();
  final loaded = reader.state as TextBookLoaded;
  final snapshot = loaded.copyWith(
    displayOverrides: TextDisplayLayer({
      TextDisplaySlot.root: const TextDisplayPatch(
        anchorMarkers: MarkVisibility.hide,
      ),
      TextDisplaySlot.commentaryDisplay: const TextDisplayPatch(
        punctuation: MarkVisibility.hide,
      ),
    }),
  );
  // Keep a real local profile while the shared stub hosts the actual route.
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  reader.emit(snapshot);
  await tester.pump();
  return _ReaderFixture(
    keys: keys,
    settings: settings,
    navigation: context.read<NavigationBloc>(),
    reader: reader,
    snapshot: snapshot,
    raiseWindow: raiseWindow,
  );
}

Future<void> _openPopup(WidgetTester tester) async {
  await tester.tap(find.byTooltip(textDisplayMenuTooltip).first);
  await _frames(tester);
  expect(find.byType(TextDisplayPopupPanel), findsOneWidget);
  await tester.ensureVisible(find.byKey(_globalAction));
  await tester.pumpAndSettle();
}

Future<void> _openGlobalSettings(
  WidgetTester tester,
  _ReaderFixture fixture,
) async {
  expect(fixture.raiseWindow.requests, 0);
  await tester.tap(find.byKey(_globalAction));
  await _frames(tester);
  expect(fixture.raiseWindow.requests, 1);
  expect(fixture.raiseWindow.popupWasClosed, isTrue);
  expect(find.byType(TextDisplayPopupPanel), findsNothing);
  expect(fixture.navigation.state.currentScreen, Screen.reading);
  fixture.raiseWindow.release();
  await _frames(tester);
}

void main() {
  setUpAll(_fonts);
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  for (final perBook in [false, true]) {
    testWidgets(
      'global settings opens in the owning window without applying the local profile: perBook=$perBook',
      (tester) async {
        final fixture = await _mountReader(tester, perBook: perBook);
        final policy = fixture.settings.state.textDisplayPolicy;
        await _openPopup(tester);
        expect(
          find.text(
            perBook
                ? 'השינויים נשמרים לספר זה'
                : 'השינויים חלים על כרטיסייה זו בלבד',
          ),
          findsOneWidget,
        );
        expect(find.text('איפוס'), findsOneWidget);
        final otherWindow = AppWindowKeys(
          id: const AppWindowId('other-display-settings-window'),
        );
        AppWindowKeys.activate(otherWindow);
        await _openGlobalSettings(tester, fixture);

        expect(find.byType(TextDisplayPopupPanel), findsNothing);
        expect(fixture.keys.navigator.currentState!.canPop(), isFalse);
        expect(fixture.keys.mainWindowScreen.currentState, isNotNull);
        expect(fixture.navigation.state.currentScreen, Screen.settings);
        expect(find.byType(MySettingsScreen), findsOneWidget);
        expect(find.byType(TextSettingsTab), findsOneWidget);
        expect(fixture.settings.state.textDisplayPolicy, policy);
        expect(
          fixture.settings.events.whereType<UpdateTextDisplayPolicy>(),
          isEmpty,
        );
        final after = fixture.reader.state as TextBookLoaded;
        expect(after.displayOverrides, fixture.snapshot.displayOverrides);
        expect(after.bodyDisplayProfile.showAnchorMarkers, isFalse);
        expect(after.commentaryDisplayProfile.removePunctuation, isTrue);
        expect(
          smallScreenBook(
            TextBook(title: 'שמות'),
          ).bodyDisplayProfile.showAnchorMarkers,
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'the explicit global route retains the Safer Mode password gate',
    (
      tester,
    ) async {
      final fixture = await _mountReader(tester, saferMode: true);
      final policy = fixture.settings.state.textDisplayPolicy;
      await _openPopup(tester);
      await _openGlobalSettings(tester, fixture);

      expect(find.byType(TextDisplayPopupPanel), findsNothing);
      expect(fixture.navigation.state.currentScreen, Screen.settings);
      expect(find.byType(SaferModePasswordDialog), findsOneWidget);
      expect(find.byType(TextSettingsTab), findsNothing);
      expect(fixture.settings.state.textDisplayPolicy, policy);
      expect(
        fixture.settings.events.whereType<UpdateTextDisplayPolicy>(),
        isEmpty,
      );
      expect(
        (fixture.reader.state as TextBookLoaded).displayOverrides,
        fixture.snapshot.displayOverrides,
      );
      final context = tester.element(find.byType(SaferModePasswordDialog));
      Navigator.of(context).pop(false);
      await _frames(tester);
      expect(find.byType(TextSettingsTab), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in SettingsLanguage.values) {
    for (final theme in [
      (
        name: 'light',
        seed: AppSeedColors.defaultLight,
        brightness: Brightness.light,
      ),
      (
        name: 'dark',
        seed: AppSeedColors.defaultDark,
        brightness: Brightness.dark,
      ),
      (name: 'white', seed: AppSeedColors.white, brightness: Brightness.light),
    ]) {
      testWidgets(
        'the global action stays visible at 360px and 1.3 text scale: ${language.code}/${theme.name}',
        (tester) async {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          var opened = 0;
          var reset = 0;
          var edits = 0;
          await tester.pumpWidget(
            SettingsTextScope(
              language: language,
              child: MaterialApp(
                theme: AppThemeData.light(
                  AppThemeData.createColorScheme(theme.seed, theme.brightness),
                  variant: AppThemeVariant.ofSeed(theme.seed),
                  compactMenuMode: false,
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(1.3),
                  ),
                  child: Directionality(
                    textDirection: language.textDirection,
                    child: child!,
                  ),
                ),
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: TextDisplayPopupPanel.width,
                      child: SingleChildScrollView(
                        child: TextDisplayPopupPanel(
                          viewLabel: 'תצוגה רגילה',
                          sections: [
                            TextDisplaySection(
                              title: 'גוף הספר',
                              profile: TextDisplayProfile.defaults,
                              onChanged: (_) => edits++,
                            ),
                          ],
                          footer: 'השינויים חלים על כרטיסייה זו בלבד',
                          onReset: () => reset++,
                          onOpenGlobalSettings: () => opened++,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.byKey(_globalAction));
          await tester.pumpAndSettle();
          final action = tester.widget<ActionButton>(find.byKey(_globalAction));
          expect(
            action.text,
            language == SettingsLanguage.hebrew
                ? 'הגדרות לכל הספרים'
                : 'Settings for all sefarim',
          );
          final bounds = tester.getRect(find.byKey(_globalAction));
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(360));
          expect(bounds.top, greaterThanOrEqualTo(0));
          expect(bounds.bottom, lessThanOrEqualTo(800));
          expect(find.byKey(_globalAction).hitTestable(), findsOneWidget);
          await tester.tap(find.byKey(_globalAction));
          await tester.pump();
          expect(opened, 1);
          expect(reset, 0);
          expect(edits, 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        },
      );
    }
  }

  testWidgets('a generic display popup does not invent global navigation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextDisplayPopupPanel(
            viewLabel: 'תצוגה רגילה',
            sections: [
              TextDisplaySection(
                title: 'גוף הספר',
                profile: TextDisplayProfile.defaults,
                onChanged: (_) {},
              ),
            ],
            footer: 'השינויים חלים על כרטיסייה זו בלבד',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_globalAction), findsNothing);
    expect(find.text('השינויים חלים על כרטיסייה זו בלבד'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
