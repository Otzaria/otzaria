import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_search_index.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/settings/tabs/design_settings_tab.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsRepository repository;
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    repository = SettingsRepository();
  });

  Future<void> oldPreference(bool value) async {
    await Settings.setValue('settings_initialized', true);
    await Settings.setValue(SettingsRepository.keyDefaultSidebarOpen, value);
  }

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

  test('בהתקנה חדשה שתי ברירות המחדל סגורות ונשמרות', () async {
    final values = await repository.loadSettings();
    expect(values['defaultSidebarOpen'], isFalse);
    expect(values['defaultPdfSidebarOpen'], isFalse);
    expect(SettingsState.initial().defaultPdfSidebarOpen, isFalse);
    expect(
      Settings.getValue<bool>(SettingsRepository.keyDefaultPdfSidebarOpen),
      isFalse,
    );
  });

  for (final old in [false, true]) {
    test('שדרוג יורש $old לפני הטעינה ושומר אותו פעם אחת', () async {
      await oldPreference(old);
      expect(repository.readSettings()['defaultPdfSidebarOpen'], old);
      final loaded = await repository.loadSettings();
      expect(loaded['defaultPdfSidebarOpen'], old);
      await repository.updateDefaultSidebarOpen(!old);
      await repository.loadSettings();
      expect(repository.readSettings()['defaultSidebarOpen'], !old);
      expect(repository.readSettings()['defaultPdfSidebarOpen'], old);
    });

    test(
      'שינוי טקסט ראשון לפני loadSettings משמר את ערך ה-PDF הישן $old',
      () async {
        await oldPreference(old);
        await repository.updateDefaultSidebarOpen(!old);
        expect(
          Settings.getValue<bool>(SettingsRepository.keyDefaultPdfSidebarOpen),
          old,
        );
        expect((await repository.loadSettings())['defaultPdfSidebarOpen'], old);
      },
    );
  }

  test('הגירת נעיצה קודמת לירושה של PDF גם לפני טעינת ההגדרות', () async {
    await oldPreference(false);
    await Settings.setValue('key-pin-sidebar', true);
    await repository.updateDefaultSidebarOpen(false);
    final values = await repository.loadSettings();
    expect(values['defaultSidebarOpen'], isFalse);
    expect(values['defaultPdfSidebarOpen'], isTrue);
    expect(Settings.containsKey('key-pin-sidebar'), isFalse);
  });

  test('כיבוי PDF מפורש אינו נדרס במיגרציה או בשינוי טקסט', () async {
    await oldPreference(true);
    await repository.updateDefaultPdfSidebarOpen(false);
    await repository.loadSettings();
    await repository.updateDefaultSidebarOpen(false);
    await repository.updateDefaultSidebarOpen(true);
    expect(repository.readSettings()['defaultPdfSidebarOpen'], isFalse);
  });

  test(
    'אירוע PDF מעדכן את הבלוק והאחסון בלי לשנות את ברירת מחדל הטקסט',
    () async {
      await oldPreference(true);
      final bloc = createBloc();
      final changed = bloc.stream.firstWhere((s) => !s.defaultPdfSidebarOpen);
      bloc.add(const UpdateDefaultPdfSidebarOpen(false));
      await changed;
      expect(bloc.state.defaultSidebarOpen, isTrue);
      expect(createBloc().state.defaultPdfSidebarOpen, isFalse);
    },
  );

  test('כתיבה מחלון אחר מעדכנת רק את העדפת PDF', () async {
    await oldPreference(true);
    final changes = StreamController<String>.broadcast();
    addTearDown(changes.close);
    final bloc = createBloc(changes: changes.stream);
    final changed = bloc.stream.firstWhere((s) => !s.defaultPdfSidebarOpen);
    await repository.updateDefaultPdfSidebarOpen(false);
    changes.add(SettingsRepository.keyDefaultPdfSidebarOpen);
    await changed;
    expect(bloc.state.defaultSidebarOpen, isTrue);
  });

  test('גיבוי חלופי משמר כיבוי PDF מפורש לצד טקסט פתוח', () async {
    await oldPreference(true);
    await repository.updateDefaultPdfSidebarOpen(false);
    final values = BackupService.backupSettingsFromKeys(
      BackupService.fallbackSettingsKeys,
    );
    expect(values[SettingsRepository.keyDefaultPdfSidebarOpen], isFalse);
    await Settings.clearCache();
    for (final entry in values.entries) {
      await Settings.setValue(entry.key, entry.value);
    }
    final state = createBloc().state;
    expect(state.defaultSidebarOpen, isTrue);
    expect(state.defaultPdfSidebarOpen, isFalse);
  });

  test('ההעדפה החדשה נמצאת בחיפוש ההגדרות בשתי שפות', () {
    for (final language in SettingsLanguage.values) {
      expect(
        SettingsSearchIndex.search('PDF', language: language).map((e) => e.id),
        contains('design.layout.pdf_sidebar_mode'),
      );
    }
  });

  final scenarios = [
    for (final theme in ['בהיר', 'כהה', 'לבן'])
      for (final width in [360.0, 900.0])
        (language: SettingsLanguage.hebrew, theme: theme, width: width),
    (language: SettingsLanguage.english, theme: 'בהיר', width: 900.0),
  ];
  for (final scenario in scenarios) {
    testWidgets(
      'המתגים בלתי תלויים — ${scenario.language.name}, ${scenario.theme}, ${scenario.width}',
      (tester) async {
        await oldPreference(true);
        final bloc = createBloc();
        await tester.binding.setSurfaceSize(Size(scenario.width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppThemeData.light(
              ColorScheme.fromSeed(
                seedColor: scenario.theme == 'לבן'
                    ? AppSeedColors.white
                    : AppSeedColors.defaultLight,
                brightness: scenario.theme == 'כהה'
                    ? Brightness.dark
                    : Brightness.light,
              ),
              compactMenuMode: false,
              variant: scenario.theme == 'לבן'
                  ? AppThemeVariant.white
                  : AppThemeVariant.standard,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Directionality(
              textDirection: scenario.language.textDirection,
              child: SettingsTextScope(
                language: scenario.language,
                child: BlocProvider<SettingsBloc>.value(
                  value: bloc,
                  child: const Scaffold(body: DesignSettingsTab()),
                ),
              ),
            ),
          ),
        );
        final pdf = find.byKey(const ValueKey('default-pdf-sidebar-open'));
        final text = find.byKey(const ValueKey('default-text-sidebar-open'));
        Future<void> toggle(Finder tile) async {
          await tester.ensureVisible(tile);
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(of: tile, matching: find.byType(Switch)),
          );
          await tester.pumpAndSettle();
        }

        expect(tester.widget<SettingsSwitchTile>(pdf).value, isTrue);
        await toggle(pdf);
        expect(tester.widget<SettingsSwitchTile>(pdf).value, isFalse);
        expect(tester.widget<SettingsSwitchTile>(text).value, isTrue);
        await toggle(text);
        await toggle(text);
        expect(bloc.state.defaultSidebarOpen, isTrue);
        expect(bloc.state.defaultPdfSidebarOpen, isFalse);
        expect(createBloc().state.defaultPdfSidebarOpen, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
