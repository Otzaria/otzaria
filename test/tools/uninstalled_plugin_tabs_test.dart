import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

InstalledPlugin _plugin(
  String id, {
  bool enabled = true,
  bool? savedEnabled,
  bool showInTools = true,
}) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: enabled,
  savedEnabled: savedEnabled,
  showInTools: showInTools,
  pinned: false,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': id,
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'contributes': {
      'toolTab': {'title': id},
    },
  }),
  installedAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

/// בדיקות רגרסיה: מחיקת תוסף חייבת לסגור את הכרטיסיה הפתוחה שלו, ולא להשאיר
/// כרטיסיה עם "הכלי אינו זמין" שהמשתמש צריך לסגור ידנית.
void main() {
  group('orphanedPluginToolTabs', () {
    test('תוסף שהוסר — הכרטיסיה שלו נסגרת', () {
      final removed = ToolTab(
        toolId: 'otzaria.plugins_directory',
        title: 'חנות',
      );
      final kept = ToolTab(toolId: 'other.plugin', title: 'אחר');

      final orphaned = orphanedPluginToolTabs(
        [removed, kept],
        [
          'other.plugin',
        ],
      );

      expect(orphaned, [removed]);
    });

    test('תוסף שברשימה — הכרטיסיה נשארת', () {
      final tab = ToolTab(toolId: 'some.plugin', title: 'תוסף');

      expect(orphanedPluginToolTabs([tab], ['some.plugin']), isEmpty);
    });

    test('כלי מובנה אינו נסגר גם כשאינו ברשימת התוספים', () {
      final builtIn = ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה');

      expect(orphanedPluginToolTabs([builtIn], const []), isEmpty);
    });

    test('אין תוספים מותקנים — כל כרטיסיות התוספים נסגרות', () {
      final first = ToolTab(toolId: 'a.plugin', title: 'א');
      final second = ToolTab(toolId: 'b.plugin', title: 'ב');
      final builtIn = ToolTab(toolId: 'builtin.gematria', title: 'גימטריה');

      expect(orphanedPluginToolTabs([first, builtIn, second], const []), [
        first,
        second,
      ]);
    });

    test('חלונית של תוסף שהוסר בתוך טאב מפוצל — נכללת', () {
      final removed = ToolTab(toolId: 'removed.plugin', title: 'שהוסר');
      final kept = ToolTab(toolId: 'kept.plugin', title: 'שנשאר');
      final combined = CombinedTab(rightTab: kept, leftTab: removed);

      expect(orphanedPluginToolTabs([combined], ['kept.plugin']), [removed]);
    });
  });

  group('orphanedPluginToolTabsForState', () {
    test('רשימת התוספים עדיין נטענת — לא סוגרים כלום', () {
      // תרחיש העלייה: הכרטיסיות משוחזרות לפני שרישום התוספים נקרא. סגירה
      // כאן הייתה מוחקת למשתמש כרטיסיות תקינות.
      final tab = ToolTab(toolId: 'some.plugin', title: 'תוסף');

      expect(
        orphanedPluginToolTabsForState([tab], PluginSystemInitial()),
        isEmpty,
      );
      expect(
        orphanedPluginToolTabsForState([tab], PluginSystemLoading()),
        isEmpty,
      );
    });

    test('סביבת עבודה אחרת נטענת אחרי המחיקה — הכרטיסיה נסגרת', () {
      final removed = ToolTab(toolId: 'removed.plugin', title: 'שהוסר');
      final kept = ToolTab(toolId: 'kept.plugin', title: 'שנשאר');

      final orphaned = orphanedPluginToolTabsForState(
        [removed, kept],
        PluginSystemLoaded([_plugin('kept.plugin')]),
      );

      expect(orphaned, [removed]);
    });

    test('תוסף שהמשתמש השבית — גם הכרטיסיה המוצמדת שלו נסגרת (#7883)', () {
      // "השבתתי את תוסף דף הבית ... כשהוא מוצמד הוא עדיין נראה בצד": הכרטיסיה
      // המוצמדת נשארה בפאנל הכרטיסיות גם אחרי הפעלה מחדש.
      final pinned = ToolTab(
        toolId: 'book-home',
        title: 'דף הבית',
        isPinned: true,
      );
      final regular = ToolTab(toolId: 'book-home', title: 'דף הבית');
      final kept = ToolTab(toolId: 'kept.plugin', title: 'שנשאר');

      final orphaned = orphanedPluginToolTabsForState(
        [pinned, kept, regular],
        PluginSystemLoaded([
          _plugin('book-home', enabled: false),
          _plugin('kept.plugin'),
        ]),
      );

      expect(orphaned, [pinned, regular]);
    });

    test('מושבת רק במצב בטוח, או מוסתר מהכלים — הכרטיסיה נשארת', () {
      // במצב בטוח שום תוסף אינו רץ, אבל בחירת המשתמש (savedEnabled) נשמרת;
      // סגירה הייתה מוחקת לו כרטיסיות שיחזרו לעבוד בהפעלה הרגילה הבאה.
      final safeMode = ToolTab(toolId: 'safe.plugin', title: 'בטוח');
      final hidden = ToolTab(toolId: 'hidden.plugin', title: 'מוסתר');

      final orphaned = orphanedPluginToolTabsForState(
        [safeMode, hidden],
        PluginSystemLoaded([
          _plugin('safe.plugin', enabled: false, savedEnabled: true),
          _plugin('hidden.plugin', showInTools: false),
        ]),
      );

      expect(orphaned, isEmpty);
    });
  });
  group('pluginTabsWithFallbackTitle', () {
    test('טאב שנפתח בזמן טעינת הרישום מקבל את שם התוסף', () {
      final tab = ToolTab(
        toolId: 'kidush.plugin',
        title: ToolTab.fallbackTitleFor('kidush.plugin'),
      );

      expect(
        pluginTabsWithFallbackTitle([
          tab,
        ], PluginSystemLoaded([_plugin('kidush.plugin')])),
        {tab: 'kidush.plugin'},
      );
    });

    test('גם חלונית בתוך טאב מפוצל', () {
      final pane = ToolTab(toolId: 'a.plugin', title: 'כלי');
      final combined = CombinedTab(
        rightTab: pane,
        leftTab: ToolTab(toolId: 'b.plugin', title: 'שם'),
      );

      expect(
        pluginTabsWithFallbackTitle(
          [combined],
          PluginSystemLoaded([_plugin('a.plugin'), _plugin('b.plugin')]),
        ),
        {pane: 'a.plugin'},
      );
    });

    test('כותרת אמיתית, רישום בטעינה או תוסף לא מותקן — ללא שינוי', () {
      final named = ToolTab(toolId: 'a.plugin', title: 'שם');
      final fallback = ToolTab(toolId: 'missing.plugin', title: 'כלי');
      final loaded = PluginSystemLoaded([_plugin('a.plugin')]);

      expect(pluginTabsWithFallbackTitle([named, fallback], loaded), isEmpty);
      expect(
        pluginTabsWithFallbackTitle(
          [ToolTab(toolId: 'a.plugin', title: 'כלי')],
          PluginSystemLoading(),
        ),
        isEmpty,
      );
    });
  });
}
