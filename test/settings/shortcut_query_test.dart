import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/shortcuts/shortcut_list_model.dart';
import 'package:otzaria/settings/shortcuts/shortcut_query.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import '../helpers/legacy_shortcut_search_entries.dart';
import '../helpers/memory_settings_cache.dart';
import '../helpers/shortcuts_tab_harness.dart';

void main() {
  setUp(() async {
    ShortcutHelper.isMacForTesting = false;
    await Settings.init(cacheProvider: MemorySettingsCache());
    DynamicShortcutRegistry.instance.loadFromJson('[]');
  });
  tearDown(() => ShortcutHelper.isMacForTesting = null);

  List<String> search(
    String query, {
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) => [
    for (final group in ShortcutListModel.read(
      language: language,
      plugins: const [],
    ).search(ShortcutQuery(query)))
      for (final row in group.rows) row.id,
  ];

  test('צירוף שנכתב בכל צורה מוצא את הפעולה שלו', () {
    for (final query in [
      'ctrl b',
      'Ctrl+B',
      'CTRL + B',
      'ctrl+b',
      'קונטרול b',
      '⌘ b',
    ]) {
      expect(search(query), [
        ShortcutValidator.addBookmarkKey,
      ], reason: query);
    }
    expect(search('ctrl ,'), ['key-shortcut-open-settings']);
    expect(search('alt page down'), ['key-shortcut-next-toc']);
    expect(search('ctrl+tab'), ['fixed:next-tab']);
    expect(search('ctrl 3'), ['fixed:tab-by-position']);
    expect(search('f11'), ['fixed:fullscreen']);
  });

  test('מקש צירוף לבד מוצא את כל מי שמשתמש בו', () {
    final results = search('קונטרול');
    expect(results, contains(ShortcutValidator.addBookmarkKey));
    expect(results, contains('fixed:next-tab'));
    expect(results, isNot(contains('key-shortcut-prev-toc')));
  });

  test('שם, הסבר, כינוי, שם באנגלית ותחילית', () {
    expect(search('היסטוריה').first, 'key-shortcut-open-history');
    expect(search('הזזת הסמן'), [ShortcutValidator.toggleAutoScrollKey]);
    expect(search('סימנייה'), contains(ShortcutValidator.addBookmarkKey));
    expect(search('history').first, 'key-shortcut-open-history');
    expect(
      search('קיצור לספרייה'),
      contains('key-shortcut-open-library-browser'),
    );
    expect(search('סגור ספר'), contains('key-shortcut-close-tab'));
    expect(
      search('היסטוריה', language: SettingsLanguage.english).first,
      'key-shortcut-open-history',
    );
  });

  test('שם נושא מביא את כל הפעולות שלו, אחרי מי שמתאים בעצמו', () {
    for (final topic in ShortcutCatalog.topics) {
      expect(
        search(topic.title),
        containsAll([
          for (final action in topic.actions)
            if (ShortcutCatalog.isAvailable(action.key)) action.key,
        ]),
        reason: topic.title,
      );
    }
  });

  test('כל מילת מפתח של המסך הקודם עדיין מוצאת את הפעולה שלה', () {
    final missing = <String>[];
    for (final entry in legacyShortcutSearchEntries) {
      for (final keyword in entry.keywords) {
        if (!search(keyword).contains(entry.target)) {
          missing.add('$keyword -> ${entry.target}');
        }
      }
    }
    expect(missing, isEmpty);
  });

  test('מוצאים גם בצורות שאנשים כותבים', () {
    for (final (query, key) in [
      ('הגדלה', ShortcutValidator.zoomInKey),
      ('הקטנה', ShortcutValidator.zoomOutKey),
      ('zoom', ShortcutValidator.zoomInKey),
      ('pdf', ShortcutValidator.togglePdfViewKey),
      ('שחזור', 'key-shortcut-restore-closed-tab'),
      ('סינון', 'key-shortcut-shamor-zachor-cycle-filter'),
      ('הדגשה', ShortcutValidator.copyTextMarkLinkKey),
      ('סגירה', 'key-shortcut-close-tab'),
      ('פתיחה', 'key-shortcut-open-tool-calendar'),
      ('העתקה', ShortcutValidator.copyBookLinkKey),
      ('להעתיק', ShortcutValidator.copyBookLinkKey),
      ('מעבר בין ספרים', 'fixed:next-tab'),
      ('מעבר בין ספרים', ShortcutValidator.lastViewedTabKey),
      ('כרטיסייה', 'key-shortcut-close-tab'),
      ('טאב', 'key-shortcut-search-tabs'),
    ]) {
      expect(search(query), contains(key), reason: query);
    }
  });

  test('גם הסבר הנושא מחופש', () {
    for (final topic in ShortcutCatalog.topics) {
      expect(search(topic.hint), isNotEmpty, reason: topic.hint);
    }
  });

  test('אות לבד: מי שהמקש שלו קודם', () {
    expect(search('k').first, 'key-shortcut-switch-workspace');
  });

  test('אות עברית אחרי מקש צירוף היא המקש שבמקומה', () {
    expect(search('קונטרול ל'), ['key-shortcut-switch-workspace']);
    expect(search('ctrl נ'), [ShortcutValidator.addBookmarkKey]);
    expect(ShortcutQuery('ctrl /').combo, 'ctrl+slash');
  });

  test('קיצור של תוסף נמצא לפי שם התוסף ומציג אותו', () {
    ShortcutValidator.registerPluginShortcuts({
      ShortcutValidator.pluginShortcutKey('p', 's'): (
        pluginId: 'p',
        shortcutId: 's',
        label: 'פקודה כלשהי',
        defaultKey: '',
        command: 'run',
        contextMenuItemId: null,
      ),
    });
    addTearDown(() => ShortcutValidator.registerPluginShortcuts(const {}));
    final row =
        ShortcutListModel.read(
              language: SettingsLanguage.hebrew,
              plugins: [testPlugin('p', name: 'תוסף הבדיקה')],
            )
            .search(ShortcutQuery('הבדיקה'))
            .expand((group) => group.rows)
            .firstWhere(
              (row) => row.id == ShortcutValidator.pluginShortcutKey('p', 's'),
            );
    expect(row.subtitle, contains('תוסף הבדיקה'));
  });

  test('"קיצורים" לבד מביא הכול, ושאילתה שאינה קיימת כלום', () {
    expect(search('קיצורי מקשים').length, greaterThan(60));
    expect(search('שלוםעולם'), isEmpty);
    expect(search('+'), isEmpty);
  });

  test('אף שורה אינה מופיעה פעמיים', () {
    for (final query in ['כלים', 'ctrl', 'חיפוש', 'קיצורים']) {
      final results = search(query);
      expect(results.toSet(), hasLength(results.length), reason: query);
    }
  });

  test('צירוף שלם ופנוי מזוהה; מקשי צירוף לבד או מילה לא', () {
    expect(ShortcutQuery('ctrl q').combo, 'ctrl+q');
    expect(ShortcutQuery('shift alt k').combo, 'shift+alt+k');
    expect(ShortcutQuery('f8').combo, 'f8');
    expect(ShortcutQuery('ctrl').combo, isNull);
    expect(ShortcutQuery('q').combo, isNull);
    expect(ShortcutQuery('ספרייה').combo, isNull);
    expect(search('ctrl q'), isEmpty);
  });
}
