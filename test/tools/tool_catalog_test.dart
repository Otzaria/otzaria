import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/tools/built_in_tools_catalog.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';

InstalledPlugin _plugin(
  String id, {
  String? title,
  int order = 900,
  int? userOrder,
  bool enabled = true,
  bool showInTools = true,
  bool pinnedToNavRail = false,
  bool networkEnabled = false,
  bool networkAccessGranted = false,
  bool headless = false,
}) {
  return InstalledPlugin(
    pluginId: id,
    name: title ?? id,
    version: '1.0.0',
    installPath: '/plugins/$id',
    entrypointPath: 'index.html',
    enabled: enabled,
    pinned: false,
    pinnedToNavRail: pinnedToNavRail,
    showInTools: showInTools,
    networkAccessGranted: networkAccessGranted,
    manifest: PluginManifest(
      schemaVersion: 1,
      id: id,
      name: title ?? id,
      version: '1.0.0',
      description: 'test',
      author: 'tester',
      homepage: '',
      entrypoint: 'index.html',
      headless: headless,
      minAppVersion: '1.0.0',
      sdkVersion: '1.x',
      permissions: const [],
      networkEnabled: networkEnabled,
      networkAllowlist: const [],
      toolTabTitle: title ?? id,
      toolTabOrder: order,
      defaultPinned: false,
      publishedDataTypes: const [],
    ),
    installedAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
    userOrder: userOrder,
  );
}

void main() {
  group('buildToolCatalog', () {
    test('תוסף מאומת נמיין אחרי הכלים ולפני שאר התוספים, עם הסימון', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemLoaded([
          _plugin('p.plain', order: 1),
          _plugin('p.ai', order: 2),
          _plugin('p.verified', order: 3),
        ]),
        trustMarkOf: (plugin) => switch (plugin.pluginId) {
          'p.verified' => PluginTrustMark.verified,
          'p.ai' => PluginTrustMark.aiUnverified,
          _ => PluginTrustMark.none,
        },
      );
      final lastBuiltIn = entries.lastIndexWhere((e) => !e.isPlugin);
      expect(entries[lastBuiltIn + 1].toolId, 'p.verified');
      expect(entries[lastBuiltIn + 1].isInPluginsSection, isFalse);
      expect(entries.skip(lastBuiltIn + 2).map((e) => e.toolId), [
        'p.plain',
        'p.ai',
      ]);
      expect(entries.last.trustMark, PluginTrustMark.aiUnverified);
    });

    test('כולל את כל הכלים המובנים כשאין הסתרות', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemInitial(),
      );
      expect(entries.map((e) => e.toolId), contains('builtin.calendar'));
      expect(entries.map((e) => e.toolId), contains('builtin.gematria'));
      expect(entries.every((e) => !e.isPlugin), isTrue);
    });

    test('מסנן כלי מובנה מוסתר', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {'builtin.calendar'},
        isOfflineMode: false,
        pluginState: PluginSystemInitial(),
      );
      expect(
        entries.map((e) => e.toolId),
        isNot(contains('builtin.calendar')),
      );
    });

    test('מסנן תוסף מושבת ותוסף מוסתר מהממשק', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemLoaded([
          _plugin('p.on'),
          _plugin('p.disabled', enabled: false),
          _plugin('p.hidden', showInTools: false),
        ]),
      );
      final ids = entries.map((e) => e.toolId);
      expect(ids, contains('p.on'));
      expect(ids, isNot(contains('p.disabled')));
      expect(ids, isNot(contains('p.hidden')));
    });

    test('תוסף ללא ממשק אינו מופיע בכלים ואינו מוצמד לסרגל', () {
      final state = PluginSystemLoaded([
        _plugin('p.headless', headless: true, pinnedToNavRail: true),
      ]);
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: state,
      );
      expect(entries.map((e) => e.toolId), isNot(contains('p.headless')));
      expect(state.pluginsPinnedToNavRail, isEmpty);
    });

    test('תוסף מוסתר לא מופיע בכלים גם כשהוא מוצמד לסרגל (issue #966)', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemLoaded([
          _plugin('p.pinned', showInTools: false, pinnedToNavRail: true),
        ]),
      );
      expect(entries.map((e) => e.toolId), isNot(contains('p.pinned')));
    });

    test('מצב מנותק מסנן תוסף שדורש רשת והרשאתו הוענקה', () {
      final plugins = [
        _plugin('p.net', networkEnabled: true, networkAccessGranted: true),
        // הרשאת רשת כבויה — התוסף אינו ניגש לרשת ולכן נשאר זמין
        _plugin('p.net.off', networkEnabled: true, networkAccessGranted: false),
      ];
      final online = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemLoaded(plugins),
      ).map((e) => e.toolId);
      final offline = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: true,
        pluginState: PluginSystemLoaded(plugins),
      ).map((e) => e.toolId);

      expect(online, contains('p.net'));
      expect(offline, isNot(contains('p.net')));
      expect(offline, contains('p.net.off'));
    });

    test('כלים מובנים מופיעים לפני תוספים גם כשה-order של התוסף נמוך', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemLoaded([_plugin('p.early', order: 1)]),
      );
      final pluginIndex = entries.indexWhere((e) => e.toolId == 'p.early');
      final lastBuiltIn = entries.lastIndexWhere((e) => !e.isPlugin);
      expect(pluginIndex, greaterThan(lastBuiltIn));
    });

    test(
      'תוסף שמבקש במניפסט להקדים את הכלים המובנים מופיע אחריהם (issue #2460)',
      () {
        // שורה ממסד קיים: המניפסט ביקש להקדים והמשתמש אישר בהתקנה.
        final plugin = InstalledPlugin.fromDbMap({
          ..._plugin('p.first').toDbMap(),
          'manifest_json': jsonEncode({
            'id': 'p.first',
            'name': 'p.first',
            'version': '1.0.0',
            'entrypoint': 'index.html',
            'contributes': {
              'toolTab': {'order': 1, 'allowOrderBeforeBuiltIns': true},
            },
          }),
          'allow_order_before_built_ins_granted': 1,
        });
        final entries = buildToolCatalog(
          hiddenBuiltInToolIds: const {},
          isOfflineMode: false,
          pluginState: PluginSystemLoaded([plugin]),
        );
        expect(entries.last.toolId, 'p.first');
      },
    );

    // המיון חייב להיות יציב: תוספים רבים חולקים את order 900 מברירת המחדל
    // של המניפסט, והסדר ביניהם נקבע כבר ב-repository.
    test('המיון יציב עבור רשומות עם אותו order', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemLoaded([
          _plugin('p.a'),
          _plugin('p.b'),
          _plugin('p.c'),
        ]),
      );
      final pluginIds = entries
          .where((e) => e.isPlugin)
          .map((e) => e.toolId)
          .toList();
      expect(pluginIds, ['p.a', 'p.b', 'p.c']);
    });

    test('סדר ידני של המשתמש גובר על ה-order מהמניפסט', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemLoaded([
          _plugin('p.second', userOrder: 1),
          _plugin('p.first', userOrder: 0),
        ]),
      );
      final pluginIds = entries
          .where((e) => e.isPlugin)
          .map((e) => e.toolId)
          .toList();
      expect(pluginIds, ['p.first', 'p.second']);
    });

    test('סדר הכלים המובנים שהמשתמש קבע גובר על סדר הקטלוג', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemInitial(),
        builtInToolsOrder: const ['builtin.gematria', 'builtin.calendar'],
      );
      final ids = entries.map((e) => e.toolId).toList();
      expect(ids.take(2), ['builtin.gematria', 'builtin.calendar']);
      expect(ids.length, kBuiltInToolsCatalog.length);
    });

    test('סדר מותאם אינו מבטל את הסתרת כלי', () {
      final entries = buildToolCatalog(
        hiddenBuiltInToolIds: const {'builtin.gematria'},
        isOfflineMode: false,
        pluginState: PluginSystemInitial(),
        builtInToolsOrder: const ['builtin.gematria', 'builtin.calendar'],
      );
      final ids = entries.map((e) => e.toolId);
      expect(ids, isNot(contains('builtin.gematria')));
      expect(ids.first, 'builtin.calendar');
    });

    test('סדר מותאם ריק משמר את סדר התצוגה המקורי', () {
      List<String> ids(List<String> order) => buildToolCatalog(
        hiddenBuiltInToolIds: const {},
        isOfflineMode: false,
        pluginState: PluginSystemInitial(),
        builtInToolsOrder: order,
      ).map((e) => e.toolId).toList();

      // עוגן מפורש: זה הסדר שהמשתמש רואה כשלא סידר בעצמו כלום.
      expect(ids(const []), [
        'builtin.calendar',
        'builtin.shamor_zachor',
        'builtin.notes',
        'builtin.measurements',
        'builtin.tikkun_korim',
        'builtin.gematria',
        'builtin.aramaic_dictionary',
        'builtin.acronyms_dictionary',
        'builtin.biographies',
      ]);
    });
  });

  group('lookupTool', () {
    ToolLookupResult lookup(
      String toolId, {
      Set<String> hidden = const {},
      bool offline = false,
      PluginSystemState? state,
    }) => lookupTool(
      toolId,
      hiddenBuiltInToolIds: hidden,
      isOfflineMode: offline,
      pluginState: state ?? PluginSystemLoaded(const []),
    );

    test('כלי מובנה זמין', () {
      final result = lookup('builtin.calendar');
      expect(result, isA<ToolAvailable>());
      expect((result as ToolAvailable).entry.label, 'לוח שנה');
    });

    test('כלי מובנה מוסתר מדווח סיבה ושם', () {
      final result = lookup(
        'builtin.calendar',
        hidden: const {'builtin.calendar'},
      );
      expect(result, isA<ToolUnavailable>());
      expect(
        (result as ToolUnavailable).reason,
        ToolUnavailableReason.builtInHidden,
      );
      expect(result.name, 'לוח שנה');
    });

    // תוספים נטענים אסינכרונית: לפני PluginSystemLoaded אסור להכריז
    // "לא נמצא" — הטאב צריך להציג טעינה.
    test('לפני טעינת התוספים מדווח loading ולא notFound', () {
      final result = lookup('p.x', state: PluginSystemInitial());
      expect(
        (result as ToolUnavailable).reason,
        ToolUnavailableReason.loading,
      );
    });

    test('תוסף לא קיים', () {
      final result = lookup('p.missing');
      expect(
        (result as ToolUnavailable).reason,
        ToolUnavailableReason.notFound,
      );
    });

    test('תוסף מושבת / דורש אינטרנט', () {
      final state = PluginSystemLoaded([
        _plugin('p.off', title: 'כבוי', enabled: false),
        _plugin('p.hidden', title: 'מוסתר', showInTools: false),
        _plugin(
          'p.net',
          title: 'רשת',
          networkEnabled: true,
          networkAccessGranted: true,
        ),
      ]);
      expect(
        (lookup('p.off', state: state) as ToolUnavailable).reason,
        ToolUnavailableReason.pluginDisabled,
      );
      expect(
        (lookup(
          'p.net',
          state: state,
          offline: true,
        ) as ToolUnavailable).reason,
        ToolUnavailableReason.pluginRequiresInternet,
      );
      expect(lookup('p.net', state: state), isA<ToolAvailable>());
    });

    // הסתרה משפיעה רק על משגר הכלים: פקדי הסרגל, קיצורים וקישורים פותחים דרך כאן
    test('תוסף מוסתר מהממשק עדיין נפתח דרך lookupTool', () {
      final state = PluginSystemLoaded([
        _plugin('p.hidden', showInTools: false),
        _plugin('p.pinned', showInTools: false, pinnedToNavRail: true),
      ]);
      expect(lookup('p.hidden', state: state), isA<ToolAvailable>());
      expect(lookup('p.pinned', state: state), isA<ToolAvailable>());
    });

    test('תוסף ללא ממשק אינו נפתח ככרטיסייה ומדווח סיבה ושם', () {
      final state = PluginSystemLoaded([
        _plugin('p.headless', title: 'רקע', headless: true),
      ]);
      final result = lookup('p.headless', state: state);
      expect(
        result,
        isA<ToolUnavailable>()
            .having(
              (r) => r.reason,
              'reason',
              ToolUnavailableReason.pluginHeadless,
            )
            .having((r) => r.name, 'name', 'רקע'),
      );
    });
  });
}
