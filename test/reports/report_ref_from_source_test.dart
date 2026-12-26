import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/report_source_library.dart';
import '../test_helpers/memory_cache_provider.dart';

/// כתובת השורה בדיווח על טעות נלקחת מאותו מסד ואותו ספר שמהם אומתה השורה,
/// בשאילתה אחת: בלי לקרוא את כל עץ הכותרות, ובלי עץ ישן מלפני עדכון ספרייה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  /// מחיל על המסד [sql] — כמו עדכון ספרייה שמשנה את המסד מתחת לקורא פתוח.
  void updateDb(List<String> sql) {
    final db = sqlite3.sqlite3.open(SqliteDataProvider.instance.dbPath);
    try {
      sql.forEach(db.execute);
    } finally {
      db.close();
    }
  }

  testWidgets('הכתובת מהמסד הנוכחי, בלי קריאת עץ הכותרות ובלי עץ ישן', (
    tester,
  ) async {
    const lines = ['שורה ראשונה', 'שורה שנייה'];
    final library = await useReportSourceLibrary(tester, lines);
    // העץ שהקורא טען לפני העדכון: "פרק א".
    final book = _CountingTocBook(library);
    await tester.runAsync(() async {
      // השורות לא השתנו בעדכון, רק שם הכותרת שמעליהן.
      updateDb([
        'INSERT INTO line_toc VALUES (100, 1), (101, 1)',
        "UPDATE tocText SET text = 'פרק ב' WHERE id = 1",
      ]);
      final source = await ErrorReportHelper.resolveReportSource(
        book: book,
        lineIndex: 1,
        content: lines,
      );
      expect(source, isNotNull);

      expect(await ErrorReportHelper.resolveReportRef(source!, book), 'פרק ב');
    });
    expect(book.tocReads, 0);
  });

  testWidgets('החלפת מסד באותו נתיב אינה מפנה למזהה של ספר אחר', (
    tester,
  ) async {
    const lines = ['שורה ראשונה'];
    final book = _CountingTocBook(await useReportSourceLibrary(tester, lines));
    await tester.runAsync(() async {
      final provider = SqliteDataProvider.instance;
      final path = provider.dbPath;
      final repository = provider.repository;
      updateDb(['INSERT INTO line_toc VALUES (100, 1)']);
      final source = await ErrorReportHelper.resolveReportSource(
        book: book,
        lineIndex: 0,
        content: lines,
      );
      final originalBook = source!;

      await provider.closeForExternalWrite();
      try {
        updateDb([
          "UPDATE book SET title = 'ספר אחר' WHERE id = ${originalBook.bookId}",
          "UPDATE tocText SET text = 'פרק מספר אחר' WHERE id = 1",
        ]);
      } finally {
        await provider.reopenAfterExternalWrite();
      }
      expect(provider.dbPath, path);
      expect(provider.repository, isNot(same(repository)));

      expect(
        await ErrorReportHelper.resolveReportRef(originalBook, book),
        'פרק א',
      );
    });
    expect(book.tocReads, 1);
  });

  testWidgets('שורה בלי מיפוי כותרת במסד — הכתובת מעץ הכותרות, כמו קודם', (
    tester,
  ) async {
    const lines = ['שורה ראשונה'];
    final book = _CountingTocBook(
      await useReportSourceLibrary(tester, lines),
    );
    await tester.runAsync(() async {
      final source = await ErrorReportHelper.resolveReportSource(
        book: book,
        lineIndex: 0,
        content: lines,
      );

      expect(await ErrorReportHelper.resolveReportRef(source!, book), 'פרק א');
    });
    expect(book.tocReads, 1);
  });
}

/// הספר של [useReportSourceLibrary], שעץ הכותרות שלו ("פרק א") נספר בכל קריאה.
class _CountingTocBook extends TextBook {
  _CountingTocBook(TextBook book)
    : super(title: book.title, categoryId: book.categoryId);

  int tocReads = 0;

  @override
  Future<List<TocEntry>> get tableOfContents async {
    tocReads++;
    return [TocEntry(text: 'פרק א', index: 0, level: 1)];
  }
}
