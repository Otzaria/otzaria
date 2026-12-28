import 'dart:async';
import 'dart:io';

import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';

import '../../helpers/seforim_fixture_db.dart';
import '../../test_helpers/memory_cache_provider.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';

class _FakeFileSystemData extends FileSystemData {
  _FakeFileSystemData({this.canDelete = false});

  /// האם מחיקה מהספרייה מותרת (מדמה ספר "עותק עצמאי" כשהוא true).
  bool canDelete;
  int canDeleteCalls = 0;

  @override
  Future<bool> canDeleteUserBookFromLibrary({
    required String title,
    int? categoryId,
    String fileType = 'txt',
    required BookSource source,
  }) async {
    canDeleteCalls++;
    return canDelete;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FileSystemData originalFileSystemData;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    originalFileSystemData = FileSystemData.instance;
  });

  setUp(() {
    // ברירת מחדל: מחיקה מהספרייה אסורה (כמו ספר רשמי / קריאה מהקבצים).
    FileSystemData.instance = _FakeFileSystemData(canDelete: false);
  });

  tearDown(() {
    FileSystemData.instance = originalFileSystemData;
  });

  Widget buildRow(
    Book book, {
    bool showPath = false,
    bool isMarked = false,
    double width = 260,
  }) => MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        child: Center(
          child: SizedBox(
            width: width,
            child: LibraryBookRow(
              book: book,
              showPath: showPath,
              isMarked: isMarked,
              onTap: () {},
              onShowAuthor: (_) {},
              onShowDetails: (_) {},
              onShowCategory: (_) {},
            ),
          ),
        ),
      ),
    ),
  );

  group('LibraryBookRow', () {
    testWidgets('שם שנחתך בשורה מוצג במלואו בריחוף', (tester) async {
      const title = 'ספר עם שם ארוך מאודמאודשנחתךבאמצעהמילה';
      await tester.pumpWidget(
        buildRow(PdfBook(title: title, path: r'C:\library\book.pdf')),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip(title), findsOneWidget);
      // הסגנון מגיע מ-TooltipTheme ש-OverflowTooltipText עוטף בו את ה-Tooltip.
      final theme = TooltipTheme.of(tester.element(find.byTooltip(title)));
      expect(theme.preferBelow, isFalse);
      expect(theme.verticalOffset, 18);
    });

    testWidgets('בתוצאות מוצג נתיב הקטגוריות, ורק בלעדיו הנושאים', (
      tester,
    ) async {
      const topics = 'נתיב ארוך מאוד מאוד שנחתך בתצוגת הספריה ומחייב tooltip';
      const categoryPath = 'קטגוריה ראשית, קטגוריה משנית, נתיב מלא וארוך מאוד';
      PdfBook book({String? path}) => PdfBook(
        title: 'א',
        path: r'C:\library\book.pdf',
        topics: topics,
        categoryPath: path,
      );

      await tester.pumpWidget(
        buildRow(book(path: categoryPath), showPath: true),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip(categoryPath), findsOneWidget);
      expect(find.text(topics), findsNothing);
      expect(find.byTooltip('א'), findsNothing);

      await tester.pumpWidget(buildRow(book(), showPath: true));
      await tester.pumpAndSettle();
      expect(find.byTooltip(topics), findsOneWidget);
    });

    testWidgets('בעץ הנתיב אינו מוצג: התיקייה כבר מעל הספר', (tester) async {
      await tester.pumpWidget(
        buildRow(TextBook(title: 'א', topics: 'הלכה', categoryPath: 'הלכה')),
      );
      await tester.pumpAndSettle();
      expect(find.text('הלכה'), findsNothing);
    });

    testWidgets('תפריט האפשרויות מוצג רק לספר שאפשר למחוק, בקצה השורה', (
      tester,
    ) async {
      final menu = find.byIcon(FluentIcons.more_vertical_24_regular);
      for (final canDelete in [true, false]) {
        // "עותק עצמאי" נמחק מהספרייה; "קריאה מהקבצים" נמחק רק מהדיסק.
        FileSystemData.instance = _FakeFileSystemData(canDelete: canDelete);
        await tester.pumpWidget(
          buildRow(
            TextBook(title: 'ספר', categoryId: 42, source: BookSource.user),
          ),
        );
        await tester.pumpAndSettle();
        expect(menu, canDelete ? findsOneWidget : findsNothing);
        if (canDelete) {
          expect(
            tester.getCenter(menu).dx,
            lessThan(tester.getCenter(find.text('ספר')).dx),
          );
        }
      }
    });

    testWidgets('קובץ Word (docx) מקבל אייקון ייעודי נבדל מספר טקסט', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildRow(DocxBook(title: 'מסמך וורד', path: r'C:\library\doc.docx')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byIcon(OtzariaIcons.document_word_24_regular),
        findsOneWidget,
      );
      expect(find.byIcon(OtzariaIcons.document_alef_24_regular), findsNothing);
    });

    // LQ-6: בשורה מסומנת תג האייקון לא נבלע ברקע הבחירה.
    testWidgets('בשורה מסומנת תג הספר נבדל מרקע הבחירה', (tester) async {
      await tester.pumpWidget(buildRow(TextBook(title: 'ספר'), isMarked: true));
      await tester.pumpAndSettle();
      final row = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(LibraryRow),
              matching: find.byType(Material),
            )
            .first,
      );
      final badge = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(LibraryRow),
              matching: find.byType(Container),
            )
            .first,
      );
      expect((badge.decoration! as BoxDecoration).color, isNot(row.color));
    });
  });

  group('externalCatalogLogoAsset', () {
    test('ספר היברובוקס מקומי (PdfBook עם hb:) מקבל לוגו היברובוקס', () {
      final book = PdfBook(
        title: 'ספר',
        path: r'C:\hb\Hebrewbooks_org_123.pdf',
        externalLibraryId: 'hb:123',
      );
      expect(externalCatalogLogoAsset(book), 'assets/logos/hebrew_books.png');
    });

    test('ספר PDF מקומי רגיל ללא מקור חיצוני אינו מקבל לוגו', () {
      // הנתיב מכיל "otzaria" (תיקיית התוכנה) ואסור שיגרום לזיהוי שגוי.
      final book = PdfBook(
        title: 'ספר',
        path: r'C:\Users\x\AppData\Roaming\otzaria\books\ספר.pdf',
      );
      expect(externalCatalogLogoAsset(book), isNull);
    });

    test('ספר היברובוקס חיצוני מקבל לוגו לפי הקישור', () {
      final book = ExternalLibraryBook(
        title: 'ספר',
        id: 5,
        author: '',
        link: 'https://hebrewbooks.org/5',
      );
      expect(externalCatalogLogoAsset(book), 'assets/logos/hebrew_books.png');
    });

    test('ספר אוצר החכמה חיצוני מקבל לוגו אוצר', () {
      final book = ExternalLibraryBook(
        title: 'ספר',
        id: 7,
        author: '',
        link: 'https://tablet.otzar.org/book/book.php?book=7',
      );
      expect(externalCatalogLogoAsset(book), 'assets/logos/otzar.ico');
    });
  });

  group('BookActionsMenuButton', () {
    Widget buildMenu(Book book) => MaterialApp(
      home: Material(
        child: Center(
          child: BookActionsMenuButton(book: book, onBookDeleted: () {}),
        ),
      ),
    );

    testWidgets('מציג את התפריט ואת פעולת המחיקה לספר "עותק עצמאי"', (
      tester,
    ) async {
      FileSystemData.instance = _FakeFileSystemData(canDelete: true);
      final book = TextBook(
        title: 'ספר עצמאי',
        categoryId: 3,
        source: BookSource.user,
      );

      await tester.pumpWidget(buildMenu(book));
      await tester.pumpAndSettle();

      expect(find.byIcon(FluentIcons.more_vertical_24_regular), findsOneWidget);
      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      expect(find.text('מחק מהספרייה'), findsOneWidget);
    });

    testWidgets('נעלם כשאין פעולה זמינה', (tester) async {
      FileSystemData.instance = _FakeFileSystemData(canDelete: false);
      final book = TextBook(
        title: 'ספר מקובץ',
        categoryId: 4,
        source: BookSource.user,
      );

      await tester.pumpWidget(buildMenu(book));
      await tester.pumpAndSettle();

      expect(find.byIcon(FluentIcons.more_vertical_24_regular), findsNothing);
    });

    group('שאילתות הפעולות', () {
      late _FakeFileSystemData fake;
      late List<Book> probedBooks;
      late Book book;
      late StateSetter rebuild;

      setUp(() {
        fake = _FakeFileSystemData(canDelete: false);
        FileSystemData.instance = fake;
        probedBooks = [];
        bookVersionsProbeForTesting = (probed) async {
          probedBooks.add(probed);
          return probed.title == 'עם גרסאות';
        };
      });

      tearDown(() => bookVersionsProbeForTesting = null);

      Widget buildRebuildable(Book initial) {
        book = initial;
        return MaterialApp(
          home: Material(
            child: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return BookActionsMenuButton(book: book, onBookDeleted: () {});
              },
            ),
          ),
        );
      }

      testWidgets('תוצאות חיוביות נשמרות בבנייה מחדש של ההורה', (
        tester,
      ) async {
        fake.canDelete = true;
        await tester.pumpWidget(
          buildRebuildable(TextBook(title: 'עם גרסאות', categoryId: 1)),
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < 10; i++) {
          rebuild(() {});
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(fake.canDeleteCalls, 1);
        expect(probedBooks, hasLength(1));
        expect(
          find.byIcon(FluentIcons.more_vertical_24_regular),
          findsOneWidget,
        );
      });

      testWidgets('גרסאות ואייקון מתאוששים לאחר כשל מסד באותו ספר', (
        tester,
      ) async {
        bookVersionsProbeForTesting = null;
        final originalRegistry = AttachedLibraryRegistry.instance;
        final directory = Directory.systemTemp.createTempSync(
          'book-actions-recovery',
        );
        final dbPath = SeforimFixtureDb.create(
          directory,
          SeforimFixtureVariant.full,
        );
        final registry = AttachedLibraryRegistry(idleTimeout: null);
        // אתחול ה-worker וההמתנה לסגירתו צריכים להישאר מחוץ ל-fakeAsync.
        await tester.runAsync(() async {
          registry.update([
            AttachedLibrary(
              slug: 'recovery',
              displayName: 'בדיקה',
              path: dbPath,
              addedAt: DateTime.now(),
            ),
          ]);
        });
        AttachedLibraryRegistry.instance = registry;
        final provider = DatabaseLibraryProvider.instance;
        provider.clearCache();
        addTearDown(() async {
          AttachedLibraryRegistry.instance = originalRegistry;
          provider.clearCache();
          await tester.runAsync(() => registry.closeAll());
          directory.deleteSync(recursive: true);
        });
        book = TextBook(
          title: 'בראשית',
          categoryId: SeforimFixtureIds.torahCategoryId,
          source: BookSource.attached('recovery'),
        );
        expect(
          await tester.runAsync(() => hasBookVersionsToOpen(book)),
          isTrue,
        );
        provider.clearCache();
        final saved = File(dbPath).renameSync('$dbPath.saved');
        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              home: Material(
                child: StatefulBuilder(
                  builder: (context, setState) {
                    rebuild = setState;
                    return Row(
                      children: [
                        BookFormatIcon(book: book),
                        BookActionsMenuButton(book: book, onBookDeleted: () {}),
                      ],
                    );
                  },
                ),
              ),
            ),
          );
          expect(await hasBookVersionsToOpen(book), isFalse);
        });
        await tester.pumpAndSettle();
        expect(find.byIcon(FluentIcons.more_vertical_24_regular), findsNothing);
        expect(
          find.byIcon(FluentIcons.document_multiple_24_regular),
          findsNothing,
        );
        saved.renameSync(dbPath);
        rebuild(() {});
        await tester.runAsync(() async {
          await tester.pump();
          expect(await hasBookVersionsToOpen(book), isTrue);
        });
        await tester.pumpAndSettle();
        expect(
          find.byIcon(FluentIcons.document_multiple_24_regular),
          findsOneWidget,
        );
        await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
        await tester.pumpAndSettle();
        expect(find.text('גרסאות'), findsOneWidget);
      });

      testWidgets('מחיקה שלילית נבדקת שוב גם כשגרסאות כבר זמינות', (
        tester,
      ) async {
        await tester.pumpWidget(
          buildRebuildable(
            TextBook(
              title: 'עם גרסאות',
              categoryId: 1,
              source: BookSource.user,
            ),
          ),
        );
        await tester.pumpAndSettle();
        fake.canDelete = true;
        rebuild(() {});
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
        await tester.pumpAndSettle();
        expect(find.text('מחק מהספרייה'), findsOneWidget);
        expect(probedBooks, hasLength(1));
      });

      testWidgets('גרסאות שליליות נבדקות שוב גם כשמחיקה כבר זמינה', (
        tester,
      ) async {
        fake.canDelete = true;
        var available = false;
        bookVersionsProbeForTesting = (_) async => available;
        await tester.pumpWidget(
          buildRebuildable(
            TextBook(title: 'ספר', categoryId: 1, source: BookSource.user),
          ),
        );
        await tester.pumpAndSettle();
        available = true;
        rebuild(() {});
        await tester.pumpAndSettle();
        expect(fake.canDeleteCalls, 1);
        await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
        await tester.pumpAndSettle();
        expect(find.text('גרסאות'), findsOneWidget);
      });

      testWidgets('בניות בזמן שאילתה פעילה אינן יוצרות ניסיונות נוספים', (
        tester,
      ) async {
        final pending = Completer<bool>();
        bookVersionsProbeForTesting = (probed) {
          probedBooks.add(probed);
          return pending.future;
        };
        await tester.pumpWidget(
          buildRebuildable(TextBook(title: 'ספר', categoryId: 1)),
        );
        for (var i = 0; i < 10; i++) {
          rebuild(() {});
          await tester.pump();
        }
        expect(fake.canDeleteCalls, 1);
        expect(probedBooks, hasLength(1));
        pending.complete(true);
        await tester.pumpAndSettle();
        expect(probedBooks, hasLength(1));
        expect(
          find.byIcon(FluentIcons.more_vertical_24_regular),
          findsOneWidget,
        );
      });

      testWidgets('פעולה זמינה נשארת מוצגת בזמן ניסיון חוזר', (tester) async {
        fake.canDelete = true;
        await tester.pumpWidget(
          buildRebuildable(TextBook(title: 'בלי גרסאות', categoryId: 1)),
        );
        await tester.pumpAndSettle();
        final pending = Completer<bool>();
        bookVersionsProbeForTesting = (_) => pending.future;
        rebuild(() {});
        await tester.pump();
        expect(
          find.byIcon(FluentIcons.more_vertical_24_regular),
          findsOneWidget,
        );
        for (var i = 0; i < 5; i++) {
          rebuild(() {});
          await tester.pump();
        }
        expect(fake.canDeleteCalls, 1);
        pending.complete(true);
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
        await tester.pumpAndSettle();
        expect(find.text('גרסאות'), findsOneWidget);
      });

      testWidgets('תוצאת ספר ישן אינה מוצגת או נשמרת לספר החדש', (
        tester,
      ) async {
        final oldResult = Completer<bool>();
        final newResult = Completer<bool>();
        bookVersionsProbeForTesting = (probed) {
          probedBooks.add(probed);
          return probed.title == 'ישן' ? oldResult.future : newResult.future;
        };
        book = TextBook(title: 'ישן', categoryId: 1);
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return Row(
                  children: [
                    BookFormatIcon(book: book),
                    BookActionsMenuButton(book: book, onBookDeleted: () {}),
                  ],
                );
              },
            ),
          ),
        );
        rebuild(() => book = TextBook(title: 'חדש', categoryId: 2));
        await tester.pump();
        oldResult.complete(true);
        await tester.pump();
        expect(find.byIcon(FluentIcons.more_vertical_24_regular), findsNothing);
        expect(
          find.byIcon(FluentIcons.document_multiple_24_regular),
          findsNothing,
        );
        newResult.complete(false);
        await tester.pumpAndSettle();
        rebuild(() {});
        await tester.pumpAndSettle();
        expect(probedBooks.map((b) => b.title), [
          'ישן',
          'ישן',
          'חדש',
          'חדש',
          'חדש',
          'חדש',
        ]);
        expect(find.byIcon(FluentIcons.more_vertical_24_regular), findsNothing);
        expect(
          find.byIcon(FluentIcons.document_multiple_24_regular),
          findsNothing,
        );
      });

      testWidgets('ספר חדש אינו יורש פעולה זמינה בזמן טעינה', (tester) async {
        await tester.pumpWidget(
          buildRebuildable(TextBook(title: 'עם גרסאות', categoryId: 1)),
        );
        await tester.pumpAndSettle();
        final pending = Completer<bool>();
        bookVersionsProbeForTesting = (_) => pending.future;
        rebuild(() => book = TextBook(title: 'חדש', categoryId: 2));
        await tester.pump();
        expect(find.byIcon(FluentIcons.more_vertical_24_regular), findsNothing);
        pending.complete(false);
        await tester.pumpAndSettle();
      });

      testWidgets('האייקון שומר הצלחה אך מתרענן כשהמקור מתחלף', (tester) async {
        book = TextBook(title: 'עם גרסאות', categoryId: 1);
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return BookFormatIcon(book: book);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < 5; i++) {
          rebuild(() {});
          await tester.pump();
        }
        expect(probedBooks, hasLength(1));
        expect(
          find.byIcon(FluentIcons.document_multiple_24_regular),
          findsOneWidget,
        );
        final pending = Completer<bool>();
        bookVersionsProbeForTesting = (probed) {
          probedBooks.add(probed);
          return pending.future;
        };
        rebuild(
          () => book = TextBook(
            title: 'עם גרסאות',
            categoryId: 1,
            source: BookSource.attached('other'),
          ),
        );
        await tester.pump();
        expect(probedBooks, hasLength(2));
        expect(
          find.byIcon(FluentIcons.document_multiple_24_regular),
          findsNothing,
        );
        for (var i = 0; i < 5; i++) {
          rebuild(() {});
          await tester.pump();
        }
        expect(probedBooks, hasLength(2));
        pending.complete(false);
        await tester.pumpAndSettle();
        bookVersionsProbeForTesting = (probed) async {
          probedBooks.add(probed);
          return true;
        };
        rebuild(() {});
        await tester.pumpAndSettle();
        expect(probedBooks, hasLength(3));
        expect(
          find.byIcon(FluentIcons.document_multiple_24_regular),
          findsOneWidget,
        );
      });

      testWidgets('ספר אחר באותו מקום מריץ את השאילתות מחדש', (tester) async {
        await tester.pumpWidget(
          buildRebuildable(TextBook(title: 'עם גרסאות', categoryId: 1)),
        );
        await tester.pumpAndSettle();
        expect(
          find.byIcon(FluentIcons.more_vertical_24_regular),
          findsOneWidget,
        );

        rebuild(() => book = TextBook(title: 'בלי גרסאות', categoryId: 2));
        await tester.pumpAndSettle();

        expect(fake.canDeleteCalls, 2);
        expect(probedBooks.map((b) => b.title), ['עם גרסאות', 'בלי גרסאות']);
        expect(find.byIcon(FluentIcons.more_vertical_24_regular), findsNothing);
      });

      testWidgets('מופע ספר חדש עם אותם שדות מריץ את השאילתות מחדש', (
        tester,
      ) async {
        await tester.pumpWidget(
          buildRebuildable(TextBook(title: 'בלי גרסאות', categoryId: 1)),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(FluentIcons.more_vertical_24_regular), findsNothing);

        fake.canDelete = true;
        rebuild(() => book = TextBook(title: 'בלי גרסאות', categoryId: 1));
        await tester.pumpAndSettle();

        expect(fake.canDeleteCalls, 2);
        expect(
          find.byIcon(FluentIcons.more_vertical_24_regular),
          findsOneWidget,
        );
      });
    });
  });
}
