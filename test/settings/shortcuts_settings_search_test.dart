import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_search_index.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_entries.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import '../helpers/legacy_shortcut_search_entries.dart';
import '../helpers/memory_settings_cache.dart';

SettingsSearchEntry _entryFor(String key) => ShortcutSearchEntries.all
    .singleWhere((entry) => entry.expandSection == key);

void main() {
  test('כל רשומת קיצור מפנה לכרטיס שפותח את הנושא וגולל אל השורה', () {
    for (final entry in ShortcutSearchEntries.all) {
      expect(entry.tab, SettingsTab.shortcuts, reason: entry.id);
      expect(entry.cardId, ShortcutSearchEntries.cardId, reason: entry.id);
      expect(entry.expandSection, isNotNull, reason: entry.id);
    }
  });

  test('לכל פעולה יש תוצאת חיפוש עם השם שלה, והאינדקס מכיל אותה', () {
    for (final key in ShortcutValidator.shortcutKeys) {
      final name = ShortcutValidator.shortcutNames[key]!;
      final entry = _entryFor(key);
      expect(entry.titleIn(SettingsLanguage.hebrew), 'קיצור: $name');
      expect(ShortcutCatalog.topicOf(entry.expandSection!), isNotNull);
      expect(SettingsSearchIndex.search(name), contains(entry), reason: key);
    }
  });

  test('כל תוצאת קיצור מתורגמת לאנגלית', () {
    for (final entry in ShortcutSearchEntries.all) {
      for (final text in [
        entry.titleIn(SettingsLanguage.english),
        entry.subtitleIn(SettingsLanguage.english),
      ]) {
        expect(text, isNot(matches(RegExp('[א-ת]'))), reason: entry.id);
      }
    }
  });

  group('חיפוש מלשונית אחרת', () {
    setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

    List<String> found(String query) => [
      for (final entry in SettingsSearchIndex.search(query))
        entry.expandSection ?? entry.id,
    ];

    test('שם הנושא מוצג אבל אינו תואם חיפוש', () {
      expect(
        found('הדפסה').where(ShortcutValidator.shortcutKeys.contains),
        [ShortcutValidator.printKey],
      );
    });

    test('הגדרה שמתאימה בכותרת קודמת לקיצורים', () {
      for (final query in ['הדפסה', 'מסך מלא', 'ספרייה', 'גופן', 'חיפוש']) {
        final entries = SettingsSearchIndex.search(query);
        final firstShortcut = entries.indexWhere(ShortcutSearchEntries.isRow);
        if (firstShortcut < 0) continue;
        final lateTitles = entries
            .skip(firstShortcut)
            .where((entry) => !ShortcutSearchEntries.isRow(entry))
            .where((entry) => entry.title.contains(query));
        expect(lateTitles, isEmpty, reason: query);
      }
    });

    test('כל כותרת ומילת מפתח של המסך הקודם עדיין מוצאות', () {
      final missing = [
        for (final entry in legacyShortcutSearchEntries)
          for (final query in [
            if (!entry.target.startsWith('fixed:')) entry.title,
            ...entry.keywords,
          ])
            if (!found(query).contains(entry.target))
              '$query -> ${entry.target}',
      ];
      expect(missing, isEmpty);
    });

    test('צירוף מוקלד מוצא לפי הערך הנוכחי ולא לפי ברירת המחדל', () async {
      await Settings.setValue<String>('key-shortcut-open-history', 'ctrl+j');
      expect(found('ctrl+j'), contains('key-shortcut-open-history'));
      expect(
        found('ctrl+h'),
        isNot(contains('key-shortcut-open-history')),
      );
    });
  });

  test('הקשת צירוף ברירת המחדל מוצאת את הפעולה גם מלשונית אחרת', () {
    expect(
      SettingsSearchIndex.search('ctrl+shift+w'),
      contains(_entryFor('key-shortcut-close-all-tabs')),
    );
  });

  test('חיפוש הדיווח באנגלית מפנה לקיצור האופציונלי', () {
    final entry = _entryFor(ShortcutValidator.openAppReportKey);
    const language = SettingsLanguage.english;
    const shortcutKey = ShortcutValidator.openAppReportKey;
    expect(entry.expandSection, shortcutKey);
    expect(ShortcutValidator.defaultShortcuts[shortcutKey], isEmpty);
    expect(entry.titleIn(language), 'Shortcut: Report a software problem');
    expect(
      SettingsSearchIndex.search('problem report form', language: language),
      contains(entry),
    );
    expect(
      SettingsSearchIndex.search(
        'report a software problem',
        language: language,
      ),
      contains(entry),
    );
  });

  test('חיפוש הכרטיסייה האחרונה מפנה לקיצור האופציונלי', () {
    final entry = _entryFor(ShortcutValidator.lastViewedTabKey);
    const key = ShortcutValidator.lastViewedTabKey;
    expect(entry.expandSection, key);
    expect(ShortcutValidator.defaultShortcuts[key], isEmpty);
    for (final (query, language) in [
      ('טאב אחרון', SettingsLanguage.hebrew),
      ('last viewed tab', SettingsLanguage.english),
    ]) {
      expect(
        SettingsSearchIndex.search(query, language: language),
        contains(entry),
      );
    }
  });

  test('חיפוש גלילה אוטומטית באנגלית מפנה לקיצור', () {
    final entry = _entryFor(ShortcutValidator.toggleAutoScrollKey);
    const language = SettingsLanguage.english;
    expect(entry.expandSection, ShortcutValidator.toggleAutoScrollKey);
    expect(entry.titleIn(language), 'Shortcut: Auto-scroll (start/stop)');
    expect(
      SettingsSearchIndex.search('trackpad', language: language),
      contains(entry),
    );
    expect(
      SettingsSearchIndex.search('auto-scroll', language: language),
      contains(entry),
    );
  });
}
