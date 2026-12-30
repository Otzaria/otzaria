import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/context_menu_description.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/plugin_menu_click_recorder.dart';
import 'library_panel_harness.dart';

/// פריטי תוספים בתפריט ההקשר של ספר בעץ הספרייה — ההקשר `library-book`.
Future<void> _pump(
  WidgetTester tester,
  PluginMenuClickRecorder recorder,
) async {
  final halacha = panelCategory(
    'הלכה',
    books: (self) => [
      TextBook(title: 'שולחן ערוך', id: 11, category: self),
      PdfBook(
        title: 'משנה ברורה',
        id: 12,
        path: 'משנה ברורה.pdf',
        category: self,
      ),
    ],
  );
  final library = panelLibrary([halacha]);
  final harness = await LibraryPanelHarness.pump(
    tester,
    state: LibraryState(library: library),
    options: PanelOptions(wrap: recorder.wrap),
  );
  await harness.tapRow(tester, 'הלכה');
}

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  group('plugin items in the library book menu (issue #4466)', () {
    late PluginMenuClickRecorder recorder;

    setUp(() {
      recorder = PluginMenuClickRecorder('test.plan')
        ..register('add-to-plan', 'הוסף לתוכנית', ['library-book']);
      ContextMenuRegistry.instance.registerPayload('test.reader', {
        'id': 'reader-only',
        'title': 'פעולה על סימון',
      });
    });

    tearDown(() => ContextMenuRegistry.instance.removeAll('test.reader'));

    testWidgets('פריט library-book מופיע בסוף התפריט, ופריט של הקורא לא', (
      tester,
    ) async {
      await _pump(tester, recorder);
      final labels = describeContextMenu(panelRowMenu(tester, 'שולחן ערוך'));
      expect(labels.first, 'פתיחה ברקע');
      expect(labels.sublist(labels.length - 2), ['---', 'הוסף לתוכנית']);
      expect(labels, isNot(contains('פעולה על סימון')));
    });

    testWidgets('לחיצה מוסרת את זהות הספר ואת נתיב הקטגוריות', (tester) async {
      await _pump(tester, recorder);
      final payload = await recorder.click(
        tester,
        panelRowMenu(tester, 'משנה ברורה').last,
      );
      final selection = payload['selection'] as Map;
      expect(payload['currentBook'], 'משנה ברורה');
      expect(payload['id'], 12);
      expect(payload['type'], 'pdf');
      expect(payload['source'], 'library');
      expect(selection['bookId'], 'משנה ברורה');
      expect(selection['bookUid'], isNotEmpty);
      expect(selection['categoryPath'], '/הלכה');
      expect(payload['selectedText'], isEmpty);
    });

    testWidgets('bookTypes מגביל את הפריט לספרים מהסוג המבוקש', (tester) async {
      ContextMenuRegistry.instance.registerPayload('test.pdf', {
        'id': 'pdf-only',
        'title': 'פעולה ל-PDF',
        'contexts': ['library-book'],
        'bookTypes': ['pdf'],
        'action': kRecordedAction,
      });
      addTearDown(() => ContextMenuRegistry.instance.removeAll('test.pdf'));
      await _pump(tester, recorder);
      // בספר ה-PDF יש פריטים משני תוספים, ולכן הם מקובצים תחת "תוספים"
      // (issue #3160).
      final pdfMenu = describeContextMenu(panelRowMenu(tester, 'משנה ברורה'));
      expect(pdfMenu.sublist(pdfMenu.indexOf('תוספים') + 1), [
        '  הוסף לתוכנית',
        '  ---',
        '  פעולה ל-PDF',
      ]);
      expect(
        describeContextMenu(panelRowMenu(tester, 'שולחן ערוך')),
        isNot(contains('פעולה ל-PDF')),
      );
    });

    testWidgets('bookUids ו-bookCategories נבדקים מול הספר שנלחץ', (
      tester,
    ) async {
      for (final (pluginId, title, filter) in [
        (
          'test.uid',
          'לספר אחד',
          {
            'bookUids': ['id:11'],
          },
        ),
        (
          'test.category',
          'לקטגוריה',
          {
            'bookCategories': ['/הלכה'],
          },
        ),
        (
          'test.other',
          'לקטגוריה אחרת',
          {
            'bookCategories': ['/תנ"ך'],
          },
        ),
      ]) {
        ContextMenuRegistry.instance.registerPayload(pluginId, {
          'id': 'item',
          'title': title,
          'contexts': ['library-book'],
          'action': kRecordedAction,
          ...filter,
        });
        addTearDown(() => ContextMenuRegistry.instance.removeAll(pluginId));
      }
      await _pump(tester, recorder);
      List<String> pluginItems(String book) => [
        for (final label in describeContextMenu(panelRowMenu(tester, book)))
          if (label.trim().startsWith('ל')) label.trim(),
      ];
      expect(pluginItems('שולחן ערוך'), ['לספר אחד', 'לקטגוריה']);
      expect(pluginItems('משנה ברורה'), ['לקטגוריה']);
    });

    testWidgets('בלי פריטי library-book התפריט לא משתנה', (tester) async {
      ContextMenuRegistry.instance.removeAll('test.plan');
      await _pump(tester, recorder);
      final labels = describeContextMenu(panelRowMenu(tester, 'שולחן ערוך'));
      expect(labels.last, 'אודות הספר');
      expect(labels, isNot(contains('---')));
    });
  });
}
