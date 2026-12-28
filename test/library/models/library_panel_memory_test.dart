import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_panel_memory.dart';

import '../view/library_panel_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppWindowKeys keys;
  late LibraryPanelMemory memory;
  late Category top;
  late Category middle;
  late Category leaf;

  setUp(() {
    keys = AppWindowKeys(id: const AppWindowId('library-memory'));
    memory = LibraryPanelMemory.forWindow(keys);
    top = panelCategory('הלכה');
    middle = panelCategory('אחרונים', parent: top);
    leaf = panelCategory('משנה ברורה', parent: middle);
    panelLibrary([top]);
  });

  test('אותו מופע לאותו חלון, ומצב נפרד לכל חלון', () {
    final other = LibraryPanelMemory.forWindow(
      AppWindowKeys(id: const AppWindowId('library-memory-2')),
    );
    memory.toggle(top);
    expect(LibraryPanelMemory.forWindow(keys), same(memory));
    expect(other.expandedPaths, isEmpty);
  });

  test('toggle פותח וסוגר רק את התיקייה עצמה', () {
    memory
      ..toggle(top)
      ..toggle(middle);
    expect(memory.expandedPaths, {top.path, middle.path});
    memory.toggle(top);
    expect(memory.expandedPaths, {middle.path});
  });

  test('reveal פותח את התיקייה ואת כל מה שמעליה, ואינו סוגר דבר', () {
    memory
      ..toggle(leaf)
      ..reveal(leaf);
    expect(memory.expandedPaths, {top.path, middle.path, leaf.path});
  });

  test('reset מחזיר את העץ לראשו, סגור', () {
    memory
      ..reveal(leaf)
      ..fullPaths.add(top.path)
      ..topRow = 7
      ..topRowAlignment = -0.2
      ..reset();
    expect(memory.expandedPaths, isEmpty);
    expect(memory.fullPaths, isEmpty);
    expect(memory.topRow, 0);
    expect(memory.topRowAlignment, 0);
  });
}
