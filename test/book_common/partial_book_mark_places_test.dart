import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/partial_book_builder.dart';
import 'package:otzaria/book_common/view/reader_book_title.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/text/partial_book_mark.dart';

import '../support/partial_books_harness.dart';
import '../test_helpers/memory_cache_provider.dart';

class _FakeFileSystemData extends FileSystemData {
  @override
  Future<bool> canDeleteUserBookFromLibrary({
    required String title,
    int? categoryId,
    String fileType = 'txt',
    required BookSource source,
  }) async => false;
}

/// סימון ספר חלקי: מי מקבל אותו, והיכן הוא עומד בספרייה ובכותרת הספר הפתוח.
void main() {
  final icon = find.byIcon(PartialBookMark.icon);
  late FileSystemData original;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    original = FileSystemData.instance;
  });
  setUp(() => FileSystemData.instance = _FakeFileSystemData());
  tearDown(() {
    FileSystemData.instance = original;
    BooksCache.instance.clear();
  });

  Future<void> pump(WidgetTester tester, Widget child, {double width = 400}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Material(
              child: Center(
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
        ),
      );

  group('PartialBookBuilder', () {
    Future<bool> isPartial(WidgetTester tester, Book book) async {
      late bool result;
      await pump(
        tester,
        PartialBookBuilder.book(
          book,
          builder: (_, isPartial) {
            result = isPartial;
            return const SizedBox();
          },
        ),
      );
      return result;
    }

    testWidgets('לפי מזהה, ובלי מזהה לפי כותרת', (tester) async {
      seedPartialBooks({1: 'גיטין'});
      expect(await isPartial(tester, TextBook(id: 1, title: 'שם ישן')), isTrue);
      expect(await isPartial(tester, TextBook(title: 'גיטין')), isTrue);
      expect(await isPartial(tester, TextBook(id: 2, title: 'גיטין')), isFalse);
      expect(await isPartial(tester, TextBook(title: 'קידושין')), isFalse);
    });

    testWidgets('ספר אישי וסריקת PDF עם אותו מזהה אינם חלקיים', (tester) async {
      seedPartialBooks({1: 'גיטין'});
      expect(
        await isPartial(
          tester,
          TextBook(id: 1, title: 'גיטין', source: BookSource.user),
        ),
        isFalse,
      );
      expect(
        await isPartial(tester, PdfBook(id: 1, title: 'גיטין', path: 'a.pdf')),
        isFalse,
      );
    });

    testWidgets('מתעדכן כשהספרייה נטענת וכשהספר הושלם', (tester) async {
      await pump(
        tester,
        PartialBookBuilder.book(
          TextBook(id: 1, title: 'גיטין'),
          builder: (_, isPartial) => Text('$isPartial'),
        ),
      );
      expect(find.text('false'), findsOneWidget);
      seedPartialBooks({1: 'גיטין'});
      await tester.pump();
      expect(find.text('true'), findsOneWidget);
      seedPartialBooks({2: 'קידושין'});
      await tester.pump();
      expect(find.text('false'), findsOneWidget);
    });
  });

  group('שורה בספרייה', () {
    LibraryBookRow row(String title) => LibraryBookRow(
      book: TextBook(id: 1, title: title, author: 'מחבר'),
      level: 1,
      onTap: () {},
      onShowAuthor: (_) {},
      onShowDetails: (_) {},
      onShowCategory: (_) {},
    );

    testWidgets('הסימון אחרי השם, וגובה השורה לא משתנה', (tester) async {
      await pump(tester, row('גיטין'));
      final plain = tester.getSize(find.byType(LibraryBookRow)).height;
      expect(icon, findsNothing);

      seedPartialBooks({1: 'גיטין'});
      await tester.pump();
      expect(tester.getSize(find.byType(LibraryBookRow)).height, plain);
      final name = tester.getRect(find.text('גיטין'));
      expect(name.left - tester.getRect(icon).right, closeTo(4, 0.5));
    });

    testWidgets('שם ארוך נחתך והסימון נשאר', (tester) async {
      final title = 'שיעורים וביאורים ' * 8;
      seedPartialBooks({1: title});
      await pump(tester, row(title), width: 260);
      expect(icon.hitTestable(), findsOneWidget);
      expect(find.byTooltip(title), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('כותרת הספר הפתוח', () {
    for (final (label, fillWidth, width, title) in [
      ('שם ומיקום', true, 600.0, 'הלכות שבת, סימן א'),
      ('שם בלבד', true, 600.0, 'הלכות שבת'),
      ('פסקה אחת', false, 600.0, 'הלכות שבת, סימן א'),
      ('צר: השם נחתך', true, 150.0, 'הלכות שבת, סימן א'),
      ('צר מאוד', true, 60.0, 'הלכות שבת, סימן א'),
    ]) {
      testWidgets('$label: הסימון לפני השם ובתוך הסרגל', (tester) async {
        await pump(
          tester,
          ReaderBookTitle(
            title: title,
            bookTitle: 'הלכות שבת',
            subtitle: 'מחבר',
            fillWidth: fillWidth,
            isPartial: true,
          ),
          width: width,
        );
        expect(tester.takeException(), isNull);
        final mark = tester.getRect(icon);
        final bar = tester.getRect(find.byType(ReaderBookTitle));
        expect(mark.right, lessThanOrEqualTo(bar.right + 0.5));
        final name = tester.getRect(
          find
              .byWidgetPredicate(
                (w) => w is Text && (w.data ?? '').isNotEmpty,
              )
              .first,
        );
        expect(mark.left, greaterThanOrEqualTo(name.right - 0.5));
      });
    }

    testWidgets('אין מקום לסימון: הכותרת מוצגת בלי גלישה', (tester) async {
      await pump(
        tester,
        const ReaderBookTitle(
          title: 'הלכות שבת',
          bookTitle: 'הלכות שבת',
          isPartial: true,
        ),
        width: 20,
      );
      expect(tester.takeException(), isNull);
      expect(icon, findsNothing);
    });
  });
}
