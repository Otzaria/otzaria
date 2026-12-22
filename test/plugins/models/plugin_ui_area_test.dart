import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_ui_area.dart';

import '../ui_area_test_support.dart';

Set<PluginUiArea> _areas(
  List<String> permissions, [
  Map<String, dynamic>? startup,
]) => pluginUiAreasOf(
  uiAreaPlugin(permissions: permissions, startup: startup).manifest,
);

void main() {
  test('השמות שנשמרים ב-DB קבועים', () {
    expect(PluginUiArea.values.map((area) => area.name), [
      'contextMenus',
      'readerToolbars',
      'overflowMenus',
      'searchFields',
      'searchDialog',
      'externalSearch',
      'libraryLookup',
    ]);
    expect(PluginUiArea.fromName('unknown'), isNull);
  });

  test('תוסף שתורם לכול מקבל את שבעת האזורים, ותוסף בלי רכיבים אף אחד', () {
    expect(
      _areas(allAreasPermissions, allAreasStartup),
      PluginUiArea.values.toSet(),
    );
    expect(_areas(['app.open_url', 'reader.open']), isEmpty);
  });

  test('הצהרה בלי ההרשאה של האזור אינה תורמת אזור', () {
    expect(_areas(['app.startup_contributions'], allAreasStartup), isEmpty);
  });

  test('סרגל ותפריט "עוד": לפי ההצהרה, ושניהם כשהרישום רק בזמן ריצה', () {
    expect(_areas(['reader.toolbar']), {
      PluginUiArea.readerToolbars,
      PluginUiArea.overflowMenus,
    });
    // פקד סרגל עובר לתפריט ברוחב צר, ולכן גם התפריט רלוונטי לו.
    expect(
      _areas(
        ['reader.toolbar'],
        {
          'toolbarItems': [
            {'id': 'a', 'title': 'א', 'icon': 'i'},
          ],
        },
      ),
      {PluginUiArea.readerToolbars, PluginUiArea.overflowMenus},
    );
    expect(
      _areas(
        ['reader.toolbar'],
        {
          'toolbarItems': [
            {'id': 'a', 'title': 'א', 'icon': 'i', 'placement': 'overflow'},
          ],
        },
      ),
      {PluginUiArea.overflowMenus},
    );
  });

  test('ספק בתוך ספר מזוהה לפי האירוע שמעיר את התוסף', () {
    expect(
      _areas(
        ['reader.open'],
        {
          'activationEvents': ['reader.inBookSearch.requested'],
        },
      ),
      {PluginUiArea.externalSearch},
    );
  });

  group('הרשאה חסרה', () {
    final manifest = uiAreaPlugin(
      permissions: allAreasPermissions,
      startup: allAreasStartup,
    ).manifest;

    String? missing(PluginUiArea area, Set<String> granted) =>
        missingPermissionForUiArea(area, manifest, granted.contains);

    test('בלי ההגדרה הראשית נשארים רק אזורים שנרשמים גם בזמן ריצה', () {
      final granted = {...allAreasPermissions}
        ..remove('app.startup_contributions');
      expect(
        {for (final area in PluginUiArea.values) area: missing(area, granted)},
        {
          PluginUiArea.contextMenus: null,
          PluginUiArea.readerToolbars: null,
          PluginUiArea.overflowMenus: null,
          PluginUiArea.searchFields: 'app.startup_contributions',
          PluginUiArea.searchDialog: 'app.startup_contributions',
          PluginUiArea.externalSearch: 'app.startup_contributions',
          PluginUiArea.libraryLookup: 'app.startup_contributions',
        },
      );
    });

    test('ההרשאה של האזור עצמו', () {
      const master = {'app.startup_contributions'};
      expect(missing(PluginUiArea.contextMenus, master), 'reader.context_menu');
      expect(missing(PluginUiArea.overflowMenus, master), 'reader.toolbar');
      expect(missing(PluginUiArea.externalSearch, master), 'search.dialog');
      expect(missing(PluginUiArea.externalSearch, {'reader.open'}), isNull);
      expect(
        missing(PluginUiArea.libraryLookup, master),
        'library.books.provide',
      );
    });
  });
}
