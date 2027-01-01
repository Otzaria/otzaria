import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/shortcuts/shortcut_row_tile.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../helpers/shortcuts_tab_harness.dart';

Future<void> _changeShortcut(
  WidgetTester tester,
  SettingsBloc settings,
  void Function() action,
) async {
  await tester.runAsync(() async {
    final changed = settings.stream.first;
    action();
    await changed;
  });
  await tester.pumpAndSettle();
}

/// מי שמוצג כמשתמש ב-[combo] כשמנסים לתת אותו ל-[id]; ריק = פנוי.
Future<List<String>> _holders(
  WidgetTester tester,
  String id,
  String combo,
) async {
  await showShortcutRow(tester, id);
  return tester
      .widget<ShortcutRowTile>(shortcutRow(id))
      .model
      .table
      .holdersOf(combo, forKey: id);
}

void main() {
  late SettingsBloc settings;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    settings = SettingsBloc(repository: SettingsRepository());
  });

  tearDown(() async {
    DynamicShortcutRegistry.instance.clear();
    await settings.close();
  });

  const libraryKey = 'key-shortcut-open-library-browser';
  const findRefKey = 'key-shortcut-open-find-ref';

  // הקובץ נפרד כדי שה-singleton יתחיל ללא טעינה בבדיקה הראשונה.
  testWidgets('פתיחה ראשונה מכירה קיצור דינמי שמור כתפוס', (tester) async {
    const shortcut = DynamicShortcut(
      id: 'saved',
      key: 'ctrl+q',
      kind: DynamicShortcutKind.setTextDisplay,
      change: DynamicDisplayChange(nikud: DynamicMarkChange.hide),
    );
    await Settings.setValue(
      DynamicShortcutRegistry.settingsKey,
      jsonEncode([shortcut.toJson()]),
    );
    expect(
      ShortcutValidator.shortcutKeys.where(
        (key) => key.startsWith('key-shortcut-dynamic-'),
      ),
      isEmpty,
    );

    await tester.pumpWidget(buildShortcutsTab(settings));
    expect(ShortcutValidator.shortcutKeys, contains(shortcut.settingKey));
    expect(await _holders(tester, libraryKey, 'ctrl+q'), [shortcut.settingKey]);

    await openShortcutRecorder(tester, libraryKey);
    await pressShortcut(
      tester,
      LogicalKeyboardKey.keyQ,
      modifiers: [LogicalKeyboardKey.controlLeft],
    );
    expect(
      tester.widget<AppInfoBanner>(find.byType(AppInfoBanner)).message,
      contains('הסתר ניקוד'),
    );
    expect(settings.state.shortcuts, isEmpty);
    await pressShortcut(tester, LogicalKeyboardKey.escape);

    expect(await _holders(tester, libraryKey, 'ctrl+u'), isEmpty);
    DynamicShortcutRegistry.instance.replaceAll([
      shortcut.copyWith(key: 'ctrl+u'),
    ]);
    await tester.pumpAndSettle();
    expect(await _holders(tester, libraryKey, 'ctrl+q'), isEmpty);
    expect(await _holders(tester, libraryKey, 'ctrl+u'), isNotEmpty);

    DynamicShortcutRegistry.instance.replaceAll(const []);
    await tester.pumpAndSettle();
    expect(await _holders(tester, libraryKey, 'ctrl+u'), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('שינוי, ביטול ואיפוס מרעננים את השורות ואת מה שתפוס', (
    tester,
  ) async {
    await tester.pumpWidget(buildShortcutsTab(settings));
    expect(await _holders(tester, findRefKey, 'ctrl+l'), isNotEmpty);

    await _changeShortcut(
      tester,
      settings,
      () => settings.add(
        ChangeShortcuts(() => ShortcutChange.assign(libraryKey, 'ctrl+q')),
      ),
    );
    expect(settings.state.shortcuts[libraryKey], 'ctrl+q');
    expect(await _holders(tester, findRefKey, 'ctrl+l'), isEmpty);
    expect(await _holders(tester, findRefKey, 'ctrl+q'), isNotEmpty);
    await showShortcutRow(tester, libraryKey);
    expect(shownKeys(libraryKey, 'ctrl+q'), findsOneWidget);

    await _changeShortcut(
      tester,
      settings,
      () => settings.add(
        ChangeShortcuts(() => ShortcutChange.clear(libraryKey)),
      ),
    );
    expect(settings.state.shortcuts[libraryKey], '');
    expect(
      find.descendant(
        of: shortcutRow(libraryKey),
        matching: find.text('הוסף קיצור'),
      ),
      findsOneWidget,
      reason: 'פעולה בלי קיצור נשארת במקומה ברשימה',
    );

    await _changeShortcut(
      tester,
      settings,
      () => settings.add(ChangeShortcuts(ShortcutChange.resetAll)),
    );
    expect(shownKeys(libraryKey, 'ctrl+l'), findsOneWidget);
    expect(await _holders(tester, findRefKey, 'ctrl+l'), isNotEmpty);
    expect(await _holders(tester, findRefKey, 'ctrl+q'), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
