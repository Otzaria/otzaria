import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets('חץ בונה מחדש רק את השורה שסומנה ואת זו שסימונה ירד', (
    tester,
  ) async {
    final library = panelLibrary([]);
    library.books.addAll([
      for (var i = 0; i < 200; i++)
        TextBook(title: 'ספר $i', order: i, category: library),
    ]);
    final harness = await LibraryPanelHarness.live(tester, library: library);
    harness.memory.fullPaths.add(library.path);
    harness.panels.close();
    await tester.pumpAndSettle();
    harness.panels.open(SidePanel.library);
    await harness.settle(tester);
    await harness.press(tester, LogicalKeyboardKey.arrowDown);
    expect(
      find.byType(LibraryRow, skipOffstage: false).evaluate().length,
      greaterThan(20),
    );

    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is LibraryRow) rebuilt++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await harness.press(tester, LogicalKeyboardKey.arrowDown);
    debugOnRebuildDirtyWidget = null;

    expect(panelMarkedRow(tester), 'ספר 1');
    expect(rebuilt, 2);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
