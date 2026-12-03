import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as path;

import '../../test_helpers/memory_cache_provider.dart';

import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/companion/tur_shulchan_aruch.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('resolveTurShulchanAruchTarget with a database', () {
    late Directory tempDir;
    final tur = TextBook(id: 1, title: 'טור');
    final yorehDeah = TextBook(id: 2, title: 'שולחן ערוך, יורה דעה');
    final choshenMishpat = TextBook(id: 3, title: 'שולחן ערוך, חושן משפט');

    const sharedMarkerLine = 'טקסט לפני <b>[סעיפים ד, ה]</b> טקסט אחרי';

    setUp(() async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      tempDir = await Directory.systemTemp.createTemp('otzaria-paired-book-');
      AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data'));
      final dbPath = path.join(tempDir.path, 'seforim.db');
      final database = MyDatabase.withPath(dbPath);
      final repository = SeforimRepository(database);
      await repository.ensureInitialized();
      final db = await database.database;
      for (final book in [tur, yorehDeah, choshenMishpat]) {
        db.execute(
          'INSERT INTO book (id, categoryId, sourceId, title) VALUES (?, 1, 1, ?)',
          [book.id, book.title],
        );
      }
      for (final (id, bookId, index, heRef, content) in [
        (1, 1, 20, 'טור, יורה דעה, קסט, א', 'תוכן'),
        (2, 1, 30, 'טור, יורה דעה, כה, א', 'תוכן'),
        (3, 1, 40, 'טור, יורה דעה, הקדמה, ב', 'תוכן'),
        (4, 2, 10, 'שולחן ערוך, יורה דעה, כה, ב', 'תוכן'),
        (5, 2, 30, 'שולחן ערוך, יורה דעה, כה, א', 'תוכן'),
        (6, 3, 10, 'שולחן ערוך, חושן משפט, תכז, א', 'תוכן'),
        (7, 1, 31, 'טור, יורה דעה, כה, ב', 'תוכן'),
        (8, 2, 11, 'שולחן ערוך, יורה דעה, כה, ג', 'תוכן'),
        (9, 1, 32, 'טור, יורה דעה, כה, ג', sharedMarkerLine),
        (10, 2, 12, 'שולחן ערוך, יורה דעה, כה, ד', 'תוכן'),
        (11, 2, 13, 'שולחן ערוך, יורה דעה, כה, ה', 'תוכן'),
        (12, 1, 33, 'טור, יורה דעה, כו, א', 'טקסט [סעיפים ג, ד]'),
      ]) {
        db.execute(
          'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
          'VALUES (?, ?, ?, ?, ?)',
          [id, bookId, index, content, heRef],
        );
      }
      // סעיפי השולחן ערוך שבטור: סעיפים א-ב של סימן כה, בלי סמן לסעיף ג.
      db.execute(
        'INSERT INTO alt_toc_structure (id, bookId, key, title) '
        "VALUES (1, 1, 'ShulchanArukhSeifim', 'סעיפי שולחן ערוך')",
      );
      for (final (id, parentId, level, text, lineId) in [
        (1, null, 0, 'יורה דעה', null),
        (2, 1, 1, 'סימן כה', 2),
        (3, 2, 2, 'סעיף א', 2),
        (4, 2, 2, 'סעיף ב', 7),
      ]) {
        db.execute('INSERT OR IGNORE INTO tocText (text) VALUES (?)', [text]);
        db.execute(
          'INSERT INTO alt_toc_entry '
          '(id, structureId, parentId, textId, level, lineId) '
          'SELECT ?, 1, ?, id, ?, ? FROM tocText WHERE text = ?',
          [id, parentId, level, lineId, text],
        );
      }
      db.execute(
        "INSERT INTO alt_toc_structure (id, bookId, key, title) VALUES (2, 1, 'Topic', 'נושאים')",
      );
      db.execute(
        'INSERT INTO alt_toc_entry '
        '(id, structureId, parentId, textId, level, lineId) '
        'SELECT id + 10, 2, CASE WHEN parentId IS NOT NULL THEN parentId + 10 END, '
        'textId, level, CASE WHEN id = 4 THEN 2 ELSE lineId END '
        'FROM alt_toc_entry WHERE structureId = 1',
      );
      for (final book in [tur, yorehDeah, choshenMishpat]) {
        await repository.rebuildLineRefIndex(book.id!);
      }
      database.close();
      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        dbPath,
      );
      await SqliteDataProvider.instance.initialize();
    });

    tearDown(() async {
      await SqliteDataProvider.instance.dispose();
      AppPaths.debugOverrideDataRootPath(null);
      await tempDir.delete(recursive: true);
    });

    test(
      'a missing Tur siman does not open the beginning of Orach Chaim',
      () async {
        expect(
          await resolveTurShulchanAruchTarget(choshenMishpat, 10, [tur]),
          isNull,
        );
      },
    );

    test(
      'a missing Shulchan Arukh siman does not open its beginning',
      () async {
        expect(
          await resolveTurShulchanAruchTarget(tur, 20, [yorehDeah]),
          isNull,
        );
      },
    );

    test(
      'without seif markers the siman opens at its first seif in both '
      'directions',
      () async {
        expect(await resolveTurShulchanAruchTarget(tur, 30, [yorehDeah]), (
          book: yorehDeah,
          index: 30,
          markerReference: null,
        ));
        // לסעיף ג אין סמן בטור.
        expect(await resolveTurShulchanAruchTarget(yorehDeah, 11, [tur]), (
          book: tur,
          index: 30,
          markerReference: null,
        ));
      },
    );

    test(
      'Shulchan Arukh → the Tur line of the seif marker, scrolled to it',
      () async {
        expect(await resolveTurShulchanAruchTarget(yorehDeah, 10, [tur]), (
          book: tur,
          index: 31,
          markerReference: 'יורה דעה סימן כה סעיף ב',
        ));
        expect(await resolveTurShulchanAruchTarget(yorehDeah, 30, [tur]), (
          book: tur,
          index: 30,
          markerReference: 'יורה דעה סימן כה סעיף א',
        ));
      },
    );

    test(
      'both seifim can open a shared marker outside the first Tur line',
      () async {
        for (final index in [12, 13]) {
          final target = await resolveTurShulchanAruchTarget(yorehDeah, index, [
            tur,
          ]);
          expect(target, (
            book: tur,
            index: 32,
            markerReference: 'סעיפים ד, ה',
          ));
          expect(
            bracketMarkerFractionForReference(
              sharedMarkerLine,
              target!.markerReference!,
            ),
            greaterThan(0),
          );
        }
      },
    );

    group('Tur → the seif read in the paragraph', () {
      const paragraph = '[סעיף א] אלף בית גימל דלת [סעיף ב] הא וו זין';
      Future<({TextBook book, int index, String? markerReference})?> open(
        String content, {
        ReadingAnchor? anchor,
      }) => resolveTurShulchanAruchTarget(
        tur,
        30,
        [yorehDeah],
        lineContent: (line) => line == 30 ? content : null,
        anchor: anchor,
      );

      test('the last marker before the reading anchor', () async {
        expect(
          await open(
            paragraph,
            anchor: const ReadingAnchor(line: 30, intraLineFraction: 0.9),
          ),
          (book: yorehDeah, index: 10, markerReference: null),
        );
        expect(
          await open(
            paragraph,
            anchor: const ReadingAnchor(line: 30, intraLineFraction: 0.2),
          ),
          (book: yorehDeah, index: 30, markerReference: null),
        );
      });

      test('the first marker without an anchor in the line', () async {
        const secondFirst = '[סעיף ב] אלף בית [סעיף א] גימל';
        expect(await open(secondFirst), (
          book: yorehDeah,
          index: 10,
          markerReference: null,
        ));
        expect(
          await open(
            secondFirst,
            anchor: const ReadingAnchor(line: 31, intraLineFraction: 0.9),
          ),
          (book: yorehDeah, index: 10, markerReference: null),
        );
      });

      test('a seif missing in the Shulchan Arukh opens the siman', () async {
        expect(await open('[סעיף ו] אלף בית'), (
          book: yorehDeah,
          index: 30,
          markerReference: null,
        ));
      });
    });

    test(
      'a heading opens the siman before its first rendered marker',
      () async {
        expect(
          await resolveTurShulchanAruchTarget(
            tur,
            28,
            [yorehDeah],
            lineContent: (line) => line == 30 ? '[סעיף ב] טקסט [סעיף א]' : null,
          ),
          (book: yorehDeah, index: 30, markerReference: null),
        );
      },
    );

    test(
      'an introduction still opens the paired book at its beginning',
      () async {
        expect(await resolveTurShulchanAruchTarget(tur, 40, [yorehDeah]), (
          book: yorehDeah,
          index: 0,
          markerReference: null,
        ));
      },
    );

    test(
      'a book heading with a single target still opens its beginning',
      () async {
        expect(await resolveTurShulchanAruchTarget(yorehDeah, 0, [tur]), (
          book: tur,
          index: 0,
          markerReference: null,
        ));
      },
    );

    test('a missing part does not open a different target', () async {
      expect(
        await resolveTurShulchanAruchTarget(tur, 30, [choshenMishpat]),
        isNull,
      );
    });
  });
  group('turShulchanAruchPairTitles', () {
    test('the Tur pairs with the four Shulchan Arukh parts', () {
      expect(turShulchanAruchPairTitles(TextBook(title: 'טור')), [
        'שולחן ערוך, אורח חיים',
        'שולחן ערוך, יורה דעה',
        'שולחן ערוך, אבן העזר',
        'שולחן ערוך, חושן משפט',
      ]);
    });

    test('each Shulchan Arukh part pairs with the Tur', () {
      expect(
        turShulchanAruchPairTitles(TextBook(title: 'שולחן ערוך, אבן העזר')),
        ['טור'],
      );
    });

    test('other and unofficial books have no pair', () {
      expect(
        turShulchanAruchPairTitles(TextBook(title: 'משנה ברורה')),
        isEmpty,
      );
      expect(
        turShulchanAruchPairTitles(TextBook(title: 'שולחן ערוך, הקדמה')),
        isEmpty,
      );
      expect(
        turShulchanAruchPairTitles(
          TextBook(title: 'טור', source: BookSource.user),
        ),
        isEmpty,
      );
    });
  });

  group('turShulchanAruchTarget', () {
    test('Tur → the Shulchan Arukh part at the same siman', () {
      expect(turShulchanAruchTarget('טור', 'טור, אורח חיים,  כה, א'), (
        title: 'שולחן ערוך, אורח חיים',
        refKey: 'כה א',
        seifRef: null,
      ));
      expect(turShulchanAruchTarget('טור', 'טור, חושן משפט, תכז, ג'), (
        title: 'שולחן ערוך, חושן משפט',
        refKey: 'תכז א',
        seifRef: null,
      ));
    });

    test('Tur → the seif read in the Tur', () {
      expect(
        turShulchanAruchTarget('טור', 'טור, אורח חיים, שח, ב', turSeif: 'ו'),
        (title: 'שולחן ערוך, אורח חיים', refKey: 'שח א', seifRef: 'שח ו'),
      );
    });

    test('Shulchan Arukh → the Tur at the same siman and seif', () {
      expect(
        turShulchanAruchTarget(
          'שולחן ערוך, אורח חיים',
          'שולחן ערוך, אורח חיים, תקפח, ב',
        ),
        (
          title: 'טור',
          refKey: 'אורח חיים תקפח א',
          seifRef: 'אורח חיים סימן תקפח סעיף ב',
        ),
      );
    });

    test('extra spaces after the comma are ignored', () {
      expect(
        turShulchanAruchTarget(
          'שולחן ערוך, אבן העזר',
          'שולחן ערוך, אבן העזר,  א, ב',
        ),
        (
          title: 'טור',
          refKey: 'אבן העזר א א',
          seifRef: 'אבן העזר סימן א סעיף ב',
        ),
      );
    });

    test('an introduction opens the other book with no siman', () {
      expect(
        turShulchanAruchTarget(
          'טור',
          'טור, יורה דעה, הקדמה,  ב',
          turSeif: 'א',
        ),
        (title: 'שולחן ערוך, יורה דעה', refKey: null, seifRef: null),
      );
    });

    test('a heRef of another book has no target', () {
      expect(turShulchanAruchTarget('טור', 'משנה ברורה, א, א'), isNull);
      expect(
        turShulchanAruchTarget('שולחן ערוך, יורה דעה', 'טור, יורה דעה, א, א'),
        isNull,
      );
    });
  });

  group('turSeifAt', () {
    const line =
        '<b data-otzaria-tur-seif="true">[סעיף א]</b> אלף בית גימל '
        '<b data-otzaria-tur-seif="true">[סעיף יב]</b> דלת הא וו';

    test('the last marker at or before the fraction', () {
      expect(turSeifAt(line, 0), 'א');
      expect(turSeifAt(line, 0.4), 'א');
      expect(turSeifAt(line, 0.8), 'יב');
    });

    test('the first marker when none precedes the fraction', () {
      expect(turSeifAt('אלף בית [סעיף ג] גימל', 0), 'ג');
    });

    test('a shared marker applies from that point in the paragraph', () {
      const line = '<b>[סעיף ח]</b> אלף <b>[סעיפים ט, י]</b> בית';
      expect(turSeifAt(line, 0), 'ח');
      expect(turSeifAt(line, 0.8), 'ט');
    });

    test('landing tolerance does not skip to a nearby future marker', () {
      const line = '[סעיף א] אלף בית [סעיף ב][סעיף ג] גימל דלת';
      final b = bracketMarkerFractionForReference(line, 'סעיף ב');
      final c = bracketMarkerFractionForReference(line, 'סעיף ג');
      final distance = c - b;
      expect(turSeifAt(line, b, tolerance: distance * 1.01), 'ב');
      expect(turSeifAt(line, b - distance / 4, tolerance: distance * 1.5), 'ב');
      expect(turSeifAt(line, c - distance / 4, tolerance: distance * 1.5), 'ג');
    });

    test('no seif without markers', () {
      expect(turSeifAt('אלף [ו] בית', 0.5), isNull);
    });
  });
}
