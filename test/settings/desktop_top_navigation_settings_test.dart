import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/settings/tabs/design_settings_tab.dart';

import '../helpers/memory_settings_cache.dart';

void main() {
  late SettingsRepository repository;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    repository = SettingsRepository();
  });

  SettingsBloc createBloc({Stream<String>? changes}) {
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
      externalChanges: changes,
      ensureFontLoaded: (_) async {},
    );
    addTearDown(bloc.close);
    return bloc;
  }

  test('top navigation is opt-in, including initial state', () {
    expect(repository.readSettings()['desktopNavigationOnTop'], isFalse);
    expect(SettingsState.initial().desktopNavigationOnTop, isFalse);
    expect(createBloc().state.desktopNavigationOnTop, isFalse);
  });

  test(
    'a saved preference is restored without changing tab placement',
    () async {
      await repository.updateReadingTabsPlacement(
        SettingsRepository.readingTabsPlacementSide,
      );
      await repository.updateDesktopNavigationOnTop(true);
      final state = createBloc().state;
      expect(state.desktopNavigationOnTop, isTrue);
      expect(state.readingTabsOnSide, isTrue);
    },
  );

  test('the event persists both values and survives a new bloc', () async {
    final bloc = createBloc();
    for (final enabled in [true, false]) {
      final changed = bloc.stream.firstWhere(
        (state) => state.desktopNavigationOnTop == enabled,
      );
      bloc.add(UpdateDesktopNavigationOnTop(enabled));
      await changed;
      expect(
        Settings.getValue<bool>(SettingsRepository.keyDesktopNavigationOnTop),
        enabled,
      );
      expect(createBloc().state.desktopNavigationOnTop, enabled);
    }
  });

  test(
    'another window updates the live preference in both directions',
    () async {
      final changes = StreamController<String>.broadcast();
      addTearDown(changes.close);
      final bloc = createBloc(changes: changes.stream);
      for (final enabled in [true, false]) {
        final changed = bloc.stream.firstWhere(
          (state) => state.desktopNavigationOnTop == enabled,
        );
        await repository.updateDesktopNavigationOnTop(enabled);
        changes.add(SettingsRepository.keyDesktopNavigationOnTop);
        await changed;
      }
      expect(bloc.state.desktopNavigationOnTop, isFalse);
    },
  );

  test('copyWith preserves it and equality observes it', () {
    final initial = SettingsState.initial();
    final enabled = initial.copyWith(desktopNavigationOnTop: true);
    expect(enabled, isNot(initial));
    expect(enabled.copyWith(fontSize: 32).desktopNavigationOnTop, isTrue);
    expect(enabled.copyWith(desktopNavigationOnTop: false), initial);
  });

  test('fallback settings backup includes the preference', () async {
    await repository.updateDesktopNavigationOnTop(true);
    final backup = BackupService.backupSettingsFromKeys(
      BackupService.fallbackSettingsKeys,
    );
    expect(backup[SettingsRepository.keyDesktopNavigationOnTop], isTrue);
    await Settings.init(cacheProvider: MemorySettingsCache());
    expect(repository.readSettings()['desktopNavigationOnTop'], isFalse);
    for (final entry in backup.entries) {
      await Settings.setValue(entry.key, entry.value);
    }
    expect(createBloc().state.desktopNavigationOnTop, isTrue);
  });

  test('settings search points to the display card', () {
    final entry = DesignSettingsTab.searchEntries.singleWhere(
      (entry) => entry.id == 'design.display.desktop_navigation_on_top',
    );
    expect(entry.cardId, 'design.display');
    expect(entry.title, 'ניווט בשורת הכותרת');
    expect(entry.keywords, containsAll(['ניווט', 'כותרת', 'רוחב']));
  });

  Future<SettingsBloc> pumpSettings(
    WidgetTester tester, {
    required bool mobile,
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    final previousMobile = DeviceChrome.debugMobileOverride;
    DeviceChrome.debugMobileOverride = mobile;
    addTearDown(() => DeviceChrome.debugMobileOverride = previousMobile);
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bloc = createBloc();
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsTextScope(
          language: language,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: BlocProvider<SettingsBloc>.value(
              value: bloc,
              child: const Scaffold(body: DesignSettingsTab()),
            ),
          ),
        ),
      ),
    );
    return bloc;
  }

  for (final language in [
    SettingsLanguage.hebrew,
    SettingsLanguage.english,
  ]) {
    testWidgets('desktop switch persists in $language', (tester) async {
      final bloc = await pumpSettings(
        tester,
        mobile: false,
        language: language,
      );
      final title = find.text(
        language == SettingsLanguage.hebrew
            ? 'ניווט בשורת הכותרת'
            : 'Navigation in the title bar',
      );
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      expect(bloc.state.desktopNavigationOnTop, isFalse);
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(bloc.state.desktopNavigationOnTop, isTrue);
      expect(repository.readSettings()['desktopNavigationOnTop'], isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('mobile has no desktop navigation switch', (tester) async {
    await repository.updateDesktopNavigationOnTop(true);
    final bloc = await pumpSettings(tester, mobile: true);
    expect(bloc.state.desktopNavigationOnTop, isTrue);
    expect(find.text('ניווט בשורת הכותרת'), findsNothing);
    expect(find.text('צפיפות ממשק'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
