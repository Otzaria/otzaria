// בדיקת QA ל-SettingsState.changedBesidesPaneLayout: רק חמשת שדות הפריסה
// (רוחבי חלוניות וקיפול עמודת הכרטיסיות) מדולגים; כל שינוי אחר, גם יחד
// עם שינוי רוחב, וגם מעבר מ-null לערך ובחזרה, עדיין בונה מחדש.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

void main() {
  final base = SettingsState.initial();

  final paneLayoutOnly = <String, SettingsState Function(SettingsState)>{
    'sidebarWidth': (s) => s.copyWith(sidebarWidth: 444),
    'facetFilteringWidth': (s) => s.copyWith(facetFilteringWidth: 333),
    'commentaryPaneWidth': (s) => s.copyWith(commentaryPaneWidth: 555),
    'readingTabsColumnWidth': (s) => s.copyWith(readingTabsColumnWidth: 222),
    'readingTabsColumnCollapsed': (s) =>
        s.copyWith(readingTabsColumnCollapsed: true),
    'כל החמישה יחד': (s) => s.copyWith(
      sidebarWidth: 401,
      facetFilteringWidth: 301,
      commentaryPaneWidth: 501,
      readingTabsColumnWidth: 201,
      readingTabsColumnCollapsed: true,
    ),
  };

  final visibleChanges = <String, SettingsState Function(SettingsState)>{
    'isDarkMode': (s) => s.copyWith(isDarkMode: true),
    'seedColor': (s) => s.copyWith(seedColor: const Color(0xFF123456)),
    'textMaxWidth': (s) => s.copyWith(textMaxWidth: 700),
    'fontSize': (s) => s.copyWith(fontSize: 31),
    'showTeamim (דרך textDisplayPolicy)': (s) =>
        s.copyWith(showTeamim: !s.showTeamim),
    'defaultSidebarOpen': (s) => s.copyWith(defaultSidebarOpen: true),
    'readingTabsPlacement': (s) => s.copyWith(readingTabsPlacement: 'side'),
    'backupPath (null → ערך)': (s) => s.copyWith(backupPath: '/tmp/b'),
    'hebrewBooksPath (null → ערך)': (s) => s.copyWith(hebrewBooksPath: '/h'),
    'hiddenBuiltInToolIds': (s) => s.copyWith(hiddenBuiltInToolIds: {'x'}),
    'shortcuts': (s) => s.copyWith(shortcuts: {'a': 'ctrl+a'}),
    'softwareAndBookUpdatesEnabled': (s) =>
        s.copyWith(softwareAndBookUpdatesEnabled: false),
    'settingsLanguageCode': (s) => s.copyWith(settingsLanguageCode: 'en'),
  };

  group('SettingsState.changedBesidesPaneLayout', () {
    paneLayoutOnly.forEach((name, change) {
      test('רק $name: לא נבנה מחדש', () {
        expect(
          SettingsState.changedBesidesPaneLayout(base, change(base)),
          isFalse,
        );
      });
    });

    visibleChanges.forEach((name, change) {
      test('$name: נבנה מחדש, גם יחד עם שינוי רוחב', () {
        final next = change(base);
        expect(SettingsState.changedBesidesPaneLayout(base, next), isTrue);
        expect(
          SettingsState.changedBesidesPaneLayout(
            base,
            next.copyWith(sidebarWidth: 480, readingTabsColumnCollapsed: true),
          ),
          isTrue,
        );
        // ובכיוון ההפוך (ביטול השינוי) אחרי שינוי רוחב שדולג.
        final widened = next.copyWith(commentaryPaneWidth: 612);
        expect(
          SettingsState.changedBesidesPaneLayout(
            widened,
            base.copyWith(commentaryPaneWidth: 612),
          ),
          isTrue,
        );
      });
    });

    test('ערך מוחזר זהה למצב בלי שינוי בכלל', () {
      expect(SettingsState.changedBesidesPaneLayout(base, base), isFalse);
    });
  });
}
