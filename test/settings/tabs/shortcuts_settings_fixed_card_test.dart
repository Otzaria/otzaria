import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/search/settings_search_index.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../helpers/shortcuts_tab_harness.dart';

void main() {
  late SettingsBloc settings;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    settings = SettingsBloc(repository: SettingsRepository());
  });
  tearDown(() => settings.close());

  testWidgets('קיצורים קבועים (issue #5819): שורות לקריאה בלבד, בנושא של '
      'כל קיצור ותחת הכותרת שלהם', (tester) async {
    await tester.pumpWidget(buildShortcutsTab(settings));

    const rows = {
      'fixed:next-tab': ('הכרטיסייה הבאה', 'CTRL + TAB'),
      'fixed:prev-tab': ('הכרטיסייה הקודמת', 'CTRL + SHIFT + TAB'),
      'fixed:tab-by-position': ('מעבר לכרטיסייה לפי מיקומה', 'CTRL + 1–8'),
      'fixed:last-tab': ('הכרטיסייה האחרונה', 'CTRL + 9'),
      'fixed:next-heading': ('הכותרת העליונה הבאה', 'ALT + 1'),
      'fixed:prev-heading': ('הכותרת העליונה הקודמת', 'ALT + SHIFT + 1'),
      'fixed:fullscreen': ('מסך מלא', 'F11'),
      'fixed:exit-fullscreen': ('יציאה ממסך מלא', 'ESC'),
      'fixed:fullscreen-toolbar': ('הסתרת סרגל הכלים במסך מלא', 'F9'),
      'fixed:developer-tools': ('כלי בדיקה למפתחים', 'CTRL + SHIFT + I'),
      'fixed:calendar-settings': ('הגדרות לוח השנה', 'CTRL + SHIFT + ,'),
    };
    expect(
      ShortcutCatalog.fixed.map((shortcut) => shortcut.id).toSet(),
      rows.keys.toSet(),
    );
    for (final MapEntry(key: id, value: (title, keys)) in rows.entries) {
      await showShortcutRow(tester, id);
      final row = shortcutRow(id);
      expect(find.text('קיצורים קבועים, אי אפשר לשנות'), findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text(title)),
        findsOneWidget,
        reason: id,
      );
      expect(
        find.descendant(of: row, matching: find.widgetWithText(MetaChip, keys)),
        findsOneWidget,
        reason: id,
      );

      // לקריאה בלבד: אין כפתור או פעולת הקשה בשורה.
      expect(
        find.descendant(of: row, matching: find.byType(ActionButton)),
        findsNothing,
      );
      expect(
        tester
            .widget<SettingsActionTile>(
              find.descendant(
                of: row,
                matching: find.byType(SettingsActionTile),
              ),
            )
            .onTap,
        isNull,
      );
      if (ShortcutCatalog.fixedFor(
            ShortcutCatalog.fixed
                .firstWhere((shortcut) => shortcut.id == id)
                .combos
                .first,
          )!.note
          case final note?) {
        expect(
          find.descendant(of: row, matching: find.byTooltip(note)),
          findsOneWidget,
        );
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('קיצורים קבועים (issue #5819): חיפוש בהגדרות מוצא את השורה', () {
    for (final (query, id) in [
      ('ctrl+tab', 'fixed:next-tab'),
      ('מעבר בין כרטיסיות', 'fixed:tab-by-position'),
      ('alt+1', 'fixed:next-heading'),
    ]) {
      expect(
        SettingsSearchIndex.search(query).map((entry) => entry.expandSection),
        contains(id),
        reason: query,
      );
    }
  });
}
