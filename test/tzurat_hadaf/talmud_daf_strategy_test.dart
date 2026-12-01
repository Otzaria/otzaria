import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';
import 'package:path/path.dart' as p;

import 'talmud_daf_test_support.dart';

void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = tempDir();
    path = p.join(dir.path, 'daf.db');
    writeTestDb(path, {
      'ברכות': ['ב-א', 'ב-ב'],
    });
  });
  tearDown(() async {
    await TalmudDafRepository.debugCloseAll();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows: הקובץ עוד פתוח; תיקייה זמנית.
    }
  });

  // ספר שאינו מסכת בבלי ושאינו במסד: האיתור מחזיר null בלי תוכן עניינים,
  // והתצוגה מגיעה למצב "חסר" בלי לטעון עמודים.
  final book = TextBook(title: 'שבת', categoryPath: 'אחר');

  Widget view({TextBook? testBook}) => MaterialApp(
    theme: AppThemeData.light(
      AppThemeData.createColorScheme(
        AppSeedColors.defaultLight,
        Brightness.light,
      ),
      compactMenuMode: false,
    ),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: TalmudDafBookView(
          dbPath: path,
          book: testBook ?? book,
          textIndex: 0,
          lineCount: 12,
        ),
      ),
    ),
  );

  /// אחרי שכל המשתמשים שחררו החיבור סגור: acquire חדש פותח חיבור אחר.
  Future<void> expectNoUsers(WidgetTester tester) async {
    await tester.runAsync(() async {
      final r = await TalmudDafRepository.acquire(path);
      final ref = r.pages('ברכות').first;
      await r.release();
      await expectLater(r.load(ref), throwsStateError);
    });
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump();
  }

  testWidgets('disposed after the db opened: the connection is released', (
    tester,
  ) async {
    await tester.pumpWidget(view());
    await wait(tester);
    await wait(tester);
    await tester.pumpWidget(const SizedBox());
    await wait(tester);
    await expectNoUsers(tester);
  });

  testWidgets('disposed while the db is opening: the connection is released', (
    tester,
  ) async {
    await tester.pumpWidget(view());
    await tester.pumpWidget(const SizedBox());
    // הפתיחה מסתיימת (isolate) וההמשך שלה רץ בזמן המדומה של הבדיקה.
    for (var i = 0; i < 4; i++) {
      await wait(tester);
    }
    await expectNoUsers(tester);
  });

  testWidgets('a non-Bavli book with a matching title does not open a daf', (
    tester,
  ) async {
    await tester.pumpWidget(
      view(
        testBook: TextBook(title: 'ברכות', categoryPath: 'משנה/סדר זרעים'),
      ),
    );
    await wait(tester);
    await wait(tester);
    final unavailable = find.text('אין לספר הזה צורת דף').evaluate().length;
    await tester.pumpWidget(const SizedBox());
    await wait(tester);
    expect(unavailable, 1);
  });

  test('the lines of a page run from its anchor to the next one', () {
    final stems = ['ב-א', 'ב-ב', 'ג-א', 'ג-ב'];
    // ג. has no heading: its line is the anchor of the page before it
    final root = TocEntry(text: 'ברכות', index: 0, level: 0);
    root.children = [
      for (final (label, index) in [('דף ב.', 1), ('דף ב:', 5), ('דף ג:', 9)])
        TocEntry(text: label, index: index, level: 1, parent: root),
    ];
    final toc = [root];
    final map = TalmudDafIndexMap.fromToc(stems, toc);
    expect(talmudDafPageLines(map, 0, lineCount: 12), [1, 2, 3, 4]);
    expect(talmudDafPageLines(map, 1, lineCount: 12), [5, 6, 7, 8]);
    expect(talmudDafPageLines(map, 2, lineCount: 12), [5]);
    expect(talmudDafPageLines(map, 3, lineCount: 12), [9, 10, 11]);
    expect(talmudDafPageLines(map, 0, lineCount: 12, maxLines: 2), [1, 2]);
    expect(talmudDafPageLines(map, 9, lineCount: 12), isEmpty);
  });
}
