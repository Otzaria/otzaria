import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/plugin_messages.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/view/plugin_group_dialog.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';

InstalledPlugin _plugin(
  String id,
  String name, {
  bool enabled = true,
  bool showInTools = true,
}) => InstalledPlugin(
  pluginId: id,
  name: name,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: enabled,
  pinned: false,
  showInTools: showInTools,
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  manifest: PluginManifest(
    schemaVersion: 1,
    id: id,
    name: name,
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.0.0',
    permissions: const [],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: name,
    toolTabOrder: 900,
    defaultPinned: false,
    publishedDataTypes: const [],
  ),
);

Future<void> _openEditor(
  WidgetTester tester, {
  PluginGroup? group,
  List<PluginGroup> groups = const [],
  List<InstalledPlugin>? plugins,
  List<String> initialIds = const [],
  Future<void> Function(String, List<String>)? onSave,
  ThemeData? theme,
  double textScale = 1,
  SettingsLanguage language = SettingsLanguage.source,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: Directionality(
          textDirection: language.textDirection,
          child: SettingsTextScope(language: language, child: child!),
        ),
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => ActionButton.neutral(
            text: 'open',
            onPressed: () => showDialogUntilTornDown<void>(
              context: context,
              builder: (_) => PluginGroupEditor(
                group: group,
                plugins:
                    plugins ?? [_plugin('a', 'חזרות'), _plugin('b', 'כתיבה')],
                groups: groups,
                initialPluginIds: initialIds,
                onSave: onSave ?? (_, _) async {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Finder get _name => find.byKey(const ValueKey('plugin-group-name'));
Finder get _search => find.byKey(const ValueKey('plugin-group-search'));

void main() {
  Finder tile(String id) => find.byKey(ValueKey('group-member-$id'));
  Finder badge(String id, IconData icon) =>
      find.descendant(of: tile(id), matching: find.byIcon(icon));

  testWidgets('canceling an untouched editor does not save', (tester) async {
    var saves = 0;
    await _openEditor(tester, onSave: (_, _) async => saves++);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PluginGroupEditor), findsNothing);
    expect(saves, 0);
  });

  for (final action in ['cancel', 'escape', 'close', 'barrier']) {
    testWidgets('dirty editor guards $action and keeps selections', (
      tester,
    ) async {
      await _openEditor(tester);
      await tester.enterText(_name, 'לימוד');
      await tester.tap(find.text('חזרות'));
      await tester.pump();
      switch (action) {
        case 'cancel':
          await tester.tap(find.text('ביטול'));
        case 'escape':
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        case 'close':
          await tester.tap(find.byIcon(FluentIcons.dismiss_24_regular).first);
        case 'barrier':
          await tester.tapAt(const Offset(5, 5));
      }
      await tester.pumpAndSettle();
      expect(find.text('לסגור בלי לשמור?'), findsOneWidget);
      await tester.tap(find.text('המשך לערוך'));
      await tester.pumpAndSettle();
      expect(find.text('לימוד'), findsOneWidget);
      expect(find.text('נבחרו 1 תוספים'), findsOneWidget);
    });
  }

  testWidgets('Enter on cancel follows the cancel action', (tester) async {
    await _openEditor(tester);
    final cancelFocus = Focus.of(tester.element(find.text('ביטול')));
    cancelFocus.requestFocus();
    await tester.pump();
    expect(cancelFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(PluginGroupEditor), findsNothing);
  });

  testWidgets('search preserves selection and save waits for persistence', (
    tester,
  ) async {
    final completion = Completer<void>();
    String? savedName;
    List<String>? savedIds;
    await _openEditor(
      tester,
      initialIds: ['a'],
      onSave: (name, ids) {
        savedName = name;
        savedIds = ids;
        return completion.future;
      },
    );
    await tester.enterText(_name, '  לימוד  ');
    await tester.enterText(_search, 'כתיבה');
    await tester.pump();
    expect(find.text('חזרות'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('group-member-b')));
    await tester.tap(find.text('שמור'));
    await tester.pump();
    expect(savedName, 'לימוד');
    expect(savedIds, ['a', 'b']);
    expect(find.byType(PluginGroupEditor), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(PluginGroupEditor), findsOneWidget);
    completion.complete();
    await tester.pumpAndSettle();
    expect(find.byType(PluginGroupEditor), findsNothing);
  });

  testWidgets('failure retains the draft and allows retry', (tester) async {
    var attempts = 0;
    await _openEditor(
      tester,
      onSave: (_, _) async {
        if (++attempts == 1) throw StateError('disk unavailable');
      },
    );
    await tester.enterText(_name, 'קבוצה אישית');
    await tester.tap(find.text('חזרות'));
    await tester.tap(find.text('שמור'));
    await tester.pumpAndSettle();
    expect(find.text(PluginMessages.pluginGroupSaveFailed), findsOneWidget);
    expect(find.text('קבוצה אישית'), findsOneWidget);
    expect(find.text('נבחרו 1 תוספים'), findsOneWidget);
    expect(find.textContaining('disk unavailable'), findsNothing);
    await tester.tap(find.text('שמור'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.byType(PluginGroupEditor), findsNothing);
  });

  testWidgets('empty and duplicate names are rejected without writes', (
    tester,
  ) async {
    var saves = 0;
    await _openEditor(
      tester,
      groups: [PluginGroup(id: 'one', name: 'לימוד', pluginIds: [])],
      onSave: (_, _) async => saves++,
    );
    await tester.enterText(_name, '  ');
    await tester.tap(find.text('שמור'));
    await tester.pump();
    expect(find.text('הזן שם לקבוצה'), findsOneWidget);
    await tester.enterText(_name, ' לימוד ');
    await tester.tap(find.text('שמור'));
    await tester.pump();
    expect(find.text('כבר קיימת קבוצה בשם זה'), findsOneWidget);
    expect(saves, 0);
  });

  testWidgets('saving without a name brings the validation error into view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _openEditor(
      tester,
      textScale: 1.3,
      plugins: [for (var i = 0; i < 100; i++) _plugin('$i', 'תוסף $i')],
    );

    final scrollable = find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(tile('99'), 240, scrollable: scrollable);
    await tester.ensureVisible(tile('99'));
    await tester.pumpAndSettle();
    expect(_name.hitTestable(), findsNothing);

    await tester.tap(tile('99'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('שמור'));
    await tester.pumpAndSettle();

    final error = find.text('הזן שם לקבוצה');
    final errorBounds = tester.getRect(error);
    expect(_name.hitTestable(), findsOneWidget);
    expect(error.hitTestable(), findsOneWidget);
    expect(tester.getRect(scrollable).intersect(errorBounds), errorBounds);
    expect(find.text('נבחרו 1 תוספים'), findsOneWidget);
  });

  testWidgets('editing preserves hidden and disabled members', (tester) async {
    List<String>? savedIds;
    final group = PluginGroup(id: 'one', name: 'לימוד', pluginIds: ['b', 'a']);
    await _openEditor(
      tester,
      group: group,
      groups: [group],
      plugins: [
        _plugin('a', 'חזרות', enabled: false),
        _plugin('b', 'כתיבה', showInTools: false),
      ],
      onSave: (_, ids) async => savedIds = ids,
    );
    expect(find.byTooltip(RegExp('מושבת')), findsOneWidget);
    expect(find.byTooltip(RegExp('מוסתר מלוח הכלים')), findsOneWidget);
    expect(badge('a', FluentIcons.prohibited_24_regular), findsOneWidget);
    expect(badge('b', FluentIcons.eye_off_24_regular), findsOneWidget);
    expect(badge('a', FluentIcons.folder_24_regular), findsNothing);
    expect(badge('b', FluentIcons.folder_24_regular), findsNothing);
    await tester.enterText(_name, 'לימוד יומי');
    await tester.tap(find.text('שמור'));
    await tester.pumpAndSettle();
    expect(savedIds, ['b', 'a']);
  });

  for (final width in [360.0, 1000.0]) {
    for (final style in ['light', 'dark', 'white']) {
      testWidgets('editor fits $style at $width and 1.3 text', (tester) async {
        tester.view.physicalSize = Size(width, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dark = style == 'dark';
        final white = style == 'white';
        final scheme = AppThemeData.createColorScheme(
          white ? AppSeedColors.white : AppSeedColors.defaultLight,
          dark ? Brightness.dark : Brightness.light,
        );
        await _openEditor(
          tester,
          theme: dark
              ? AppThemeData.dark(scheme, compactMenuMode: false)
              : AppThemeData.light(
                  scheme,
                  compactMenuMode: false,
                  variant: white
                      ? AppThemeVariant.white
                      : AppThemeVariant.standard,
                ),
          textScale: 1.3,
          plugins: List.generate(
            30,
            (i) =>
                _plugin('$i', 'תוסף ללימוד חזרה וכתיבה עם שם ארוך במיוחד $i'),
          ),
        );
        await tester.enterText(_name, 'לימוד');
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -1200),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('שמור'), findsOneWidget);
      });
    }
  }

  testWidgets('selected tiles show a checked box, others an empty box', (
    tester,
  ) async {
    await _openEditor(tester, initialIds: ['a']);
    expect(badge('a', FluentIcons.checkbox_checked_24_filled), findsOneWidget);
    expect(badge('a', FluentIcons.checkbox_unchecked_24_regular), findsNothing);
    expect(
      badge('b', FluentIcons.checkbox_unchecked_24_regular),
      findsOneWidget,
    );
    expect(badge('b', FluentIcons.checkbox_checked_24_filled), findsNothing);
    await tester.tap(tile('b'));
    await tester.pump();
    expect(badge('b', FluentIcons.checkbox_checked_24_filled), findsOneWidget);
  });

  // בלי isButton: המנוע של Windows מקריא צומת עם isButton כ"לחצן" בלי המצב.
  testWidgets('tiles expose checkbox semantics', (tester) async {
    final handle = tester.ensureSemantics();
    await _openEditor(tester, initialIds: ['a']);
    expect(
      tester.getSemantics(tile('a')),
      matchesSemantics(
        label: 'חזרות',
        hasCheckedState: true,
        isChecked: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    expect(
      tester.getSemantics(tile('b')),
      matchesSemantics(
        label: 'כתיבה',
        hasCheckedState: true,
        isChecked: false,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  for (final key in [LogicalKeyboardKey.space, LogicalKeyboardKey.enter]) {
    testWidgets('${key.keyLabel} toggles the focused tile', (tester) async {
      await _openEditor(tester);
      final inkWell = find.descendant(
        of: tile('b'),
        matching: find.byType(InkWell),
      );
      Focus.of(tester.element(find.text('כתיבה'))).requestFocus();
      await tester.pump();
      expect(
        Focus.of(tester.element(find.text('כתיבה'))).hasPrimaryFocus,
        isTrue,
      );
      expect(inkWell, findsOneWidget);
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(find.text('נבחרו 1 תוספים'), findsOneWidget);
      expect(
        badge('b', FluentIcons.checkbox_checked_24_filled),
        findsOneWidget,
      );
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(find.text('נבחרו 0 תוספים'), findsOneWidget);
    });
  }

  testWidgets('Tab shows the full name and status of each focused tile', (
    tester,
  ) async {
    const prefix = 'תוסף ללימוד משותף עם כותרת ארוכה במיוחד';
    const firstTitle = '$prefix א';
    const secondTitle = '$prefix ב';
    final firstTip = find.text('$firstTitle\nבקבוצה: עיון');
    final secondTip = find.text('$secondTitle\nמושבת');
    await _openEditor(
      tester,
      plugins: [
        _plugin('a', firstTitle),
        _plugin('b', secondTitle, enabled: false),
      ],
      groups: [
        PluginGroup(id: 'other', name: 'עיון', pluginIds: ['a']),
      ],
    );
    await tester.tap(_search);
    await tester.pumpAndSettle();
    expect(firstTip, findsNothing);
    expect(secondTip, findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(firstTip, findsOneWidget);
    expect(secondTip, findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(badge('a', FluentIcons.checkbox_checked_24_filled), findsOneWidget);
    expect(firstTip, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      badge('a', FluentIcons.checkbox_unchecked_24_regular),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(firstTip, findsNothing);
    expect(secondTip, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(secondTip, findsNothing);
  });

  testWidgets('tapping a tile while saving does nothing', (tester) async {
    final completion = Completer<void>();
    await _openEditor(tester, onSave: (_, _) => completion.future);
    await tester.enterText(_name, 'לימוד');
    await tester.tap(tile('a'));
    await tester.tap(find.text('שמור'));
    await tester.pump();
    await tester.tap(tile('b'), warnIfMissed: false);
    await tester.pump();
    expect(find.text('נבחרו 1 תוספים'), findsOneWidget);
    expect(
      badge('b', FluentIcons.checkbox_unchecked_24_regular),
      findsOneWidget,
    );
    completion.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('saving blocks a tile tap before the disabled frame', (
    tester,
  ) async {
    final completion = Completer<void>();
    List<String>? savedIds;
    await _openEditor(
      tester,
      initialIds: ['a'],
      onSave: (_, ids) {
        savedIds = ids;
        return completion.future;
      },
    );
    await tester.enterText(_name, 'לימוד');
    await tester.tap(find.text('שמור'));
    await tester.tap(tile('b'));
    await tester.pump();
    expect(savedIds, ['a']);
    expect(find.text('נבחרו 1 תוספים'), findsOneWidget);
    completion.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a member of another group says so in its tooltip', (
    tester,
  ) async {
    await _openEditor(
      tester,
      groups: [
        PluginGroup(id: 'other', name: 'עיון', pluginIds: ['b']),
      ],
    );
    final tooltip = tester.widget<Tooltip>(
      find.descendant(of: tile('b'), matching: find.byType(Tooltip)),
    );
    expect(tooltip.message, contains('בקבוצה: עיון'));
    expect(tooltip.message, startsWith('כתיבה'));
    expect(badge('b', FluentIcons.folder_24_regular), findsOneWidget);
  });
}
