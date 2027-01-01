import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/services/unused_plugins_notifier.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

import '../../test_helpers/plugin_usage_harness.dart';

class _PluginBloc extends Cubit<PluginSystemState> implements PluginSystemBloc {
  _PluginBloc(super.state);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsBloc extends Cubit<SettingsState> implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopDatabase implements PluginSystemDatabase {
  @override
  Future<void> insertOrUpdatePlugin(InstalledPlugin plugin) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _delay = UnusedPluginsNotifier.showDelay;

void main() {
  late PluginUsageHarness h;
  late _PluginBloc plugins;
  late _SettingsBloc settings;
  late List<List<String>> shown;
  late int managed;
  late bool canShow;
  UnusedPluginsChoice? choice;
  UnusedPluginsNotifier? notifier;

  setUp(() {
    h = PluginUsageHarness();
    settings = _SettingsBloc();
    shown = [];
    managed = 0;
    canShow = true;
    choice = UnusedPluginsChoice.later;
  });

  tearDown(() => notifier?.dispose());

  Future<void> start(
    WidgetTester tester, {
    Future<UnusedPluginsChoice?> Function(List<InstalledPlugin>)? show,
    bool pastStartDelay = true,
  }) async {
    plugins = _PluginBloc(PluginSystemLoaded(h.plugins));
    notifier = UnusedPluginsNotifier(
      plugins: plugins,
      settings: settings,
      readPlugins: () async => h.plugins,
      tracker: h.tracker,
      canShow: () => canShow,
      show:
          show ??
          (due) async {
            shown.add([for (final plugin in due) plugin.pluginId]);
            return choice;
          },
      onManage: () => managed++,
    );
    notifier!.start();
    await tester.pump();
    if (pastStartDelay) await tester.pump(UnusedPluginsNotifier.startDelay);
  }

  testWidgets('בלי תוסף מועמד אין הודעה', (tester) async {
    h.useAppFor(5);
    await start(tester);
    await tester.pump(const Duration(hours: 1));
    expect(shown, isEmpty);
  });

  testWidgets('הודעה מרוכזת אחת לכל ההרחבות, לא מיד בעלייה', (tester) async {
    h.plugins = [usagePlugin('a'), usagePlugin('b')];
    h.useAppFor(31);
    await start(tester);
    await tester.pump(_delay - const Duration(seconds: 1));
    expect(shown, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(shown, [
      ['a', 'b'],
    ]);
  });

  testWidgets('"הזכר לי מאוחר יותר": לא בהפעלה הבאה, רק אחרי 30 ימי שימוש', (
    tester,
  ) async {
    h.useAppFor(31);
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(1));

    notifier!.dispose();
    h.restartApp();
    h.sync();
    await start(tester);
    await tester.pump(const Duration(hours: 1));
    expect(shown, hasLength(1));

    h.useAppFor(30);
    plugins.emit(PluginSystemLoaded(List.of(h.plugins)));
    await tester.pump();
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(2));
  });

  testWidgets('סגירת אוצריא כשההודעה פתוחה אינה מחזירה אותה', (tester) async {
    h.useAppFor(31);
    await start(
      tester,
      show: (due) => Completer<UnusedPluginsChoice?>().future,
    );
    await tester.pump(_delay);
    await tester.pump();
    h.restartApp();
    h.sync();
    expect(h.due, isEmpty);
  });

  testWidgets('"אל תציג שוב" משתיק רק את ההרחבות שהוצגו', (tester) async {
    h.useAppFor(31);
    choice = UnusedPluginsChoice.never;
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    h.plugins = [...h.plugins, usagePlugin('other')];
    h.useAppFor(40);
    expect(h.due, ['other']);
    expect(managed, 0);
  });

  testWidgets('"פתח בניהול התוספים" פותח את הניהול ואינו משתיק', (
    tester,
  ) async {
    h.useAppFor(31);
    choice = UnusedPluginsChoice.manage;
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(managed, 1);
    h.useAppFor(30);
    expect(h.due, ['ext']);
  });

  testWidgets('הסרה מההודעה אינה משתיקה את מי שנשאר', (tester) async {
    h.plugins = [usagePlugin('removed'), usagePlugin('kept')];
    h.useAppFor(31);
    choice = UnusedPluginsChoice.removed;
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    h.plugins = [usagePlugin('kept')];
    h.useAppFor(30);
    expect(h.due, ['kept']);
    expect(managed, 0);
  });

  testWidgets('הכיבוי בהגדרות עוצר את ההודעה, והפעלה מחזירה אותה', (
    tester,
  ) async {
    h.useAppFor(31);
    settings.emit(settings.state.copyWith(unusedPluginsNotice: false));
    await start(tester);
    await tester.pump(const Duration(hours: 1));
    expect(shown, isEmpty);
    settings.emit(settings.state.copyWith(unusedPluginsNotice: true));
    await tester.pump();
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(1));
  });

  testWidgets('כיבוי בזמן ההמתנה מבטל את ההודעה', (tester) async {
    h.useAppFor(31);
    await start(tester);
    settings.emit(settings.state.copyWith(unusedPluginsNotice: false));
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, isEmpty);
  });

  testWidgets('דיאלוג אחר על המסך דוחה את ההודעה בלי לבזבז אותה', (
    tester,
  ) async {
    h.useAppFor(31);
    canShow = false;
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, isEmpty);
    expect(h.due, ['ext']);
    canShow = true;
    await tester.pump(UnusedPluginsNotifier.busyRetryDelay);
    await tester.pump();
    expect(shown, hasLength(1));
  });

  testWidgets('הרחבה שהושבתה או שנעשה בה שימוש לפני ההצגה אינה מוצגת', (
    tester,
  ) async {
    h.useAppFor(31);
    await start(tester);
    h.tracker.recordUse('ext');
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, isEmpty);
  });

  testWidgets('חזרה לאוצריא ביום חדש סופרת אותו ומעירה את ההודעה', (
    tester,
  ) async {
    h.useAppFor(30);
    await start(tester);
    await tester.pump(_delay);
    expect(shown, isEmpty);
    h.nextDay();
    notifier!.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(1));
  });

  for (final (name, act) in <(String, Future<void> Function(WidgetTester))>[
    ('לחיצה', (tester) => tester.tapAt(const Offset(10, 10))),
    ('הקשה', (tester) => tester.sendKeyEvent(LogicalKeyboardKey.arrowDown)),
  ]) {
    testWidgets('$name באוצריא שנשארה פתוחה סופרת כל יום ומעירה את ההודעה', (
      tester,
    ) async {
      h.useAppFor(28);
      await start(tester);
      for (var day = 0; day < 3; day++) {
        h.nextDay();
        await act(tester);
        await act(tester);
      }
      expect(h.stored['days'], 31);
      expect(h.idleDaysOf('ext'), 30);
      await tester.pump(_delay);
      await tester.pump();
      expect(shown, hasLength(1));
    });
  }

  testWidgets('במחשב קבלת מיקוד לבדה אינה יום שימוש', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    h.useAppFor(28);
    await start(tester);
    h.nextDay();
    notifier!.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(h.stored['days'], 28);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('אוצריא פתוחה שלא נגעו בה אינה צוברת ימי שימוש', (tester) async {
    h.useAppFor(28);
    await start(tester);
    for (var day = 0; day < 3; day++) {
      h.nextDay();
      await tester.pump(const Duration(hours: 1));
    }
    expect(h.stored['days'], 28);
  });

  testWidgets('המעקב מתחיל מיד, וההודעה רק אחרי ההמתנה מהעלייה', (
    tester,
  ) async {
    h.useAppFor(30);
    h.nextDay();
    await start(tester, pastStartDelay: false);
    expect(h.stored['days'], 31, reason: 'גם הפעלה קצרה היא יום שימוש');
    await tester.pump(UnusedPluginsNotifier.startDelay ~/ 2);
    await tester.pump();
    expect(shown, isEmpty);
    await tester.pump(UnusedPluginsNotifier.startDelay ~/ 2);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(1));
  });

  testWidgets('השבתה בחלון אחר נקלטת אף שה-bloc של חלון זה לא התעדכן', (
    tester,
  ) async {
    h.useAppFor(30);
    await start(tester);
    // הכתיבה של החלון האחר, בלי LoadPlugins בחלון הזה.
    h.plugins = [usagePlugin('ext', enabled: false)];
    await PluginRegistryRepository(
      database: _NoopDatabase(),
    ).savePlugin(h.plugins.single);
    await tester.pump();
    h.plugins = [usagePlugin('ext')];
    h.sync();
    h.nextDay();
    h.sync();
    expect(h.idleDaysOf('ext'), 29, reason: 'היום שבו הושבת אינו נספר');
    await tester.pump(const Duration(hours: 1));
    expect(shown, isEmpty);
  });

  testWidgets('אחרי סגירת החלון אין הודעה', (tester) async {
    h.useAppFor(31);
    await start(tester);
    notifier!.dispose();
    await tester.pump(_delay);
    expect(shown, isEmpty);
  });
}
