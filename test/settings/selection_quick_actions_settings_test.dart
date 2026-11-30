import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/tabs/text_settings_tab.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../support/golden_fonts.dart';
import '../test_helpers/memory_cache_provider.dart';

const _label = 'פעולות מהירות';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  Future<SettingsBloc> load({Stream<String>? changes}) async {
    final repository = SettingsRepository();
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: await repository.loadSettings(),
      externalChanges: changes,
      ensureFontLoaded: (_) async {},
    );
    addTearDown(bloc.close);
    return bloc;
  }

  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  test('4451 defaults off and persists only an explicit opt-in', () async {
    final bloc = await load();
    expect(SettingsState.initial().selectionQuickActions, isFalse);
    expect(bloc.state.selectionQuickActions, isFalse);
    expect(
      Settings.getValue<bool>(SettingsRepository.keySelectionQuickActions),
      isFalse,
    );
    final previous = bloc.state;
    final updated = bloc.stream.firstWhere(
      (state) => state.selectionQuickActions,
    );
    bloc.add(const UpdateSelectionQuickActions(true));
    await updated;
    expect(
      Settings.getValue<bool>(SettingsRepository.keySelectionQuickActions),
      isTrue,
    );
    expect((await load()).state.selectionQuickActions, isTrue);
    expect(bloc.state.copyWith(selectionQuickActions: false), previous);
    expect(bloc.state.copyWith().selectionQuickActions, isTrue);
    expect(
      SettingsRepository.allKeys,
      contains(SettingsRepository.keySelectionQuickActions),
    );
  });

  test(
    '4451 existing settings without the key stay off; external changes reload',
    () async {
      await Settings.setValue('settings_initialized', true);
      final changes = StreamController<String>();
      addTearDown(changes.close);
      final bloc = await load(changes: changes.stream);
      expect(bloc.state.selectionQuickActions, isFalse);
      final enabled = bloc.stream.firstWhere(
        (state) => state.selectionQuickActions,
      );
      await Settings.setValue(
        SettingsRepository.keySelectionQuickActions,
        true,
      );
      changes.add(SettingsRepository.keySelectionQuickActions);
      await enabled;
      final disabled = bloc.stream.firstWhere(
        (state) => !state.selectionQuickActions,
      );
      await Settings.setValue<bool?>(
        SettingsRepository.keySelectionQuickActions,
        null,
      );
      changes.add(SettingsRepository.keySelectionQuickActions);
      await disabled;
      expect(bloc.state.selectionQuickActions, isFalse);
    },
  );

  for (final width in [360.0, 1000.0]) {
    for (final themeName in ['light', 'dark', 'white']) {
      testWidgets('4451 preference remains usable at $width in $themeName', (
        tester,
      ) async {
        final bloc = await load();
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          tester.view.reset();
        });
        final dark = themeName == 'dark';
        final colors = AppThemeData.createColorScheme(
          themeName == 'white'
              ? AppSeedColors.white
              : dark
              ? AppSeedColors.defaultDark
              : AppSeedColors.defaultLight,
          dark ? Brightness.dark : Brightness.light,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: dark
                ? AppThemeData.dark(colors, compactMenuMode: false)
                : AppThemeData.light(colors, compactMenuMode: false),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
            ),
            home: BlocProvider<SettingsBloc>.value(
              value: bloc,
              child: const Scaffold(body: TextSettingsTab()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tile = find.ancestor(
          of: find.text(_label),
          matching: find.byType(SettingsSwitchTile),
        );
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        expect(
          tester
              .renderObject<RenderParagraph>(find.text(_label))
              .didExceedMaxLines,
          isFalse,
          reason: 'The preference label must remain fully visible.',
        );
        final toggle = find.descendant(of: tile, matching: find.byType(Switch));
        expect(tester.widget<Switch>(toggle).value, isFalse);
        expect(tester.getRect(toggle).right, lessThanOrEqualTo(width));
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle).value, isTrue);
        expect(
          Settings.getValue<bool>(SettingsRepository.keySelectionQuickActions),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  test('4451 search entry points to the text selection card', () {
    final entry = TextSettingsTab.searchEntries.singleWhere(
      (entry) => entry.id == 'text.selection.quick_actions',
    );
    expect(entry.title, _label);
    expect(entry.cardId, 'text.selection');
    expect(entry.keywords, contains('עכבר'));
  });
}
