import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/library/view/library_sticky_headers.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';

import 'library_panel_harness.dart';

/// עץ עמוק: חמש רמות, תיקיות אחיות צמודות ותיקיות של ספר אחד.
class DeepTree {
  DeepTree({int books = 10}) {
    Category add(
      String title, {
      Category? parent,
      int count = 0,
      int order = 1,
    }) => _byTitle[title] = panelCategory(
      title,
      parent: parent,
      order: order,
      books: (self) => [
        for (var i = 0; i < count; i++)
          TextBook(title: '$title ספר $i', order: i, category: self),
      ],
    );

    final tanach = add('תנך', count: 6);
    final halacha = add('הלכה', count: 5, order: 2);
    final mishneh = add('משנה תורה', parent: halacha, count: 3);
    final zmanim = add('ספר זמנים', parent: mishneh, count: books);
    add('ספר אהבה', parent: mishneh, count: books, order: 2);
    add('ספר קצר', parent: mishneh, count: 1, order: 3);
    add('ספר נוסף', parent: mishneh, count: 1, order: 4);
    final shabbat = add('הלכות שבת', parent: zmanim, count: books);
    add('מפרשים', parent: shabbat, count: books);
    final shulchan = add(
      'שולחן ערוך',
      parent: halacha,
      count: books,
      order: 2,
    );
    add('נושאי כלים', parent: shulchan, count: books);
    library = panelLibrary([
      tanach,
      halacha,
      add('חסידות', count: 8, order: 3),
      add('מוסר', count: 1, order: 4),
      add('שות', count: 14, order: 5),
    ]);
  }

  final _byTitle = <String, Category>{};
  late final Library library;

  Iterable<String> get folders => _byTitle.keys;
  Category operator [](String title) => _byTitle[title]!;

  /// פותח את [titles] (או הכול), בלי תנועה.
  Future<void> open(
    WidgetTester tester,
    LibraryPanelHarness harness, [
    Iterable<String>? titles,
  ]) async {
    harness.memory.expandedPaths.addAll([
      for (final title in titles ?? folders) this[title].path,
    ]);
    harness.panels.close();
    await tester.pumpAndSettle();
    harness.panels.open(SidePanel.library);
    await harness.settle(tester);
  }
}

ScrollPosition treePosition(WidgetTester tester) => tester
    .stateList<ScrollableState>(
      find.descendant(of: panelTree, matching: find.byType(Scrollable)),
    )
    .first
    .position;

Rect treeRect(WidgetTester tester) =>
    tester.getRect(find.byType(LibraryStickyTree));

/// גולל את העץ ל-[pixels] ומחכה שהכותרות יתייצבו.
Future<void> scrollTree(WidgetTester tester, double pixels) async {
  treePosition(tester).jumpTo(pixels);
  await tester.pump();
  await tester.pump();
}

/// הגובה של כל שורה מראש העץ. בכותרת דבוקה — של העותק.
Map<String, double> treeRowTops(WidgetTester tester) {
  final origin = treeRect(tester).top;
  final tops = <String, double>{};
  for (final element in find.byType(LibraryRow).evaluate()) {
    final title = (element.widget as LibraryRow).title;
    final box = element.renderObject! as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy - origin;
    tops[title] = math.max(tops[title] ?? double.negativeInfinity, top);
  }
  return tops;
}

/// הכותרות שדבוקות כרגע, ומקומן מראש העץ.
Map<String, Rect> stickyHeaders(WidgetTester tester) {
  final origin = treeRect(tester).top;
  final inList = <String, double>{};
  final copies = <String, Rect>{};
  for (final element in find.byType(LibraryRow).evaluate()) {
    final title = (element.widget as LibraryRow).title;
    final box = element.renderObject! as RenderBox;
    final rect = box.localToGlobal(Offset(0, -origin)) & box.size;
    if (isStickyCopy(element)) {
      copies[title] = rect;
    } else {
      inList[title] = rect.top;
    }
  }
  return {
    for (final MapEntry(key: title, value: copy) in copies.entries)
      if (copy.top > (inList[title] ?? double.negativeInfinity) + 0.5)
        title: copy,
  };
}

/// השורה שלחיצה בגובה [dy] מראש העץ מפעילה.
String? treeRowAt(WidgetTester tester, double dy) {
  final result = HitTestResult();
  tester.binding.hitTestInView(
    result,
    treeRect(tester).topCenter + Offset(0, dy),
    tester.view.viewId,
  );
  final targets = {for (final entry in result.path) entry.target};
  for (final element in find.byType(LibraryRow).evaluate()) {
    if (targets.contains(element.renderObject)) {
      return (element.widget as LibraryRow).title;
    }
  }
  return null;
}

Future<void> clickTree(WidgetTester tester, double dy) => tester.tapAt(
  treeRect(tester).topCenter + Offset(0, dy),
  kind: PointerDeviceKind.mouse,
);
