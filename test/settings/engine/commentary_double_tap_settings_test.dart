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
    await repository.loadSettings();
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

  Future<void> update(SettingsBloc bloc, bool value) async {
    final changed = bloc.stream.firstWhere(
      (s) => s.openCommentaryOnDoubleTap == value,
    );
    bloc.add(UpdateOpenCommentaryOnDoubleTap(value));
    await changed;
  }

  test('ברירת המחדל שומרת את הפתיחה בלחיצה כפולה', () {
    expect(SettingsState.initial().openCommentaryOnDoubleTap, isTrue);
    expect(createBloc().state.openCommentaryOnDoubleTap, isTrue);
  });

  test('כיבוי והפעלה נשמרים גם ביצירת בלוק חדש', () async {
    final bloc = createBloc();
    await update(bloc, false);
    expect(
      Settings.getValue<bool>(SettingsRepository.keyOpenCommentaryOnDoubleTap),
      isFalse,
    );
    expect(createBloc().state.openCommentaryOnDoubleTap, isFalse);
    await update(bloc, true);
    expect(createBloc().state.openCommentaryOnDoubleTap, isTrue);
  });

  test('כתיבה מחלון אחר משנה את ההעדפה הפעילה', () async {
    final changes = StreamController<String>.broadcast();
    addTearDown(changes.close);
    final bloc = createBloc(changes: changes.stream);
    final changed = bloc.stream.firstWhere((s) => !s.openCommentaryOnDoubleTap);
    await Settings.setValue(
      SettingsRepository.keyOpenCommentaryOnDoubleTap,
      false,
    );
    changes.add(SettingsRepository.keyOpenCommentaryOnDoubleTap);
    await changed;
    expect(bloc.state, isNot(SettingsState.initial()));
  });

  test('גם גיבוי ההגדרות החלופי שומר כיבוי מפורש', () async {
    await repository.updateOpenCommentaryOnDoubleTap(false);
    final backup = BackupService.backupSettingsFromKeys(
      BackupService.fallbackSettingsKeys,
    );
    expect(backup[SettingsRepository.keyOpenCommentaryOnDoubleTap], isFalse);
    await Settings.clearCache();
    for (final entry in backup.entries) {
      await Settings.setValue(entry.key, entry.value);
    }
    expect(createBloc().state.openCommentaryOnDoubleTap, isFalse);
  });

  test('המתג ניתן לאיתור בחיפוש ההגדרות', () {
    for (final language in [
      SettingsLanguage.hebrew,
      SettingsLanguage.english,
    ]) {
      expect(
        SettingsSearchIndex.search(
          'לחיצה כפולה',
          language: language,
        ).map((entry) => entry.id),
        contains('design.layout.commentary_double_tap'),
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
    final language = scenario.language;
    testWidgets(
      'המתג שומר שינוי — ${language.name}, ${scenario.theme}, ${scenario.width}',
      (
        tester,
      ) async {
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
              textDirection: language.textDirection,
              child: SettingsTextScope(
                language: language,
                child: BlocProvider<SettingsBloc>.value(
                  value: bloc,
                  child: const Scaffold(body: DesignSettingsTab()),
                ),
              ),
            ),
          ),
        );
        final tile = find.byKey(
          const ValueKey('open-commentary-on-double-tap'),
        );
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        expect(tester.widget<SettingsSwitchTile>(tile).value, isTrue);
        final toggle = find.descendant(of: tile, matching: find.byType(Switch));
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<SettingsSwitchTile>(tile).value, isFalse);
        expect(createBloc().state.openCommentaryOnDoubleTap, isFalse);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(bloc.state.openCommentaryOnDoubleTap, isTrue);
      },
    );
  }
}
