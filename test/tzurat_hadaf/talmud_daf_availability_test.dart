import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/calendar/helpers/daf_yomi_navigation.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/integrated_page_database.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/zstd_test_lib.dart';
import 'integrated_page_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IntegratedPageFixture fixture;
  TextBook book(
    int id,
    String title, {
    BookSource source = BookSource.official,
  }) =>
      TextBook(id: id, title: title, source: source, categoryPath: 'מקור כללי');
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    fixture = IntegratedPageFixture();
    await Settings.setValue(
      SettingsRepository.keyDbEffectivePath,
      fixture.path,
    );
    TalmudDafAvailability.invalidate();
  });
  tearDown(() async {
    await TalmudDafAvailability.waitForReads();
    TalmudDafAvailability.invalidate();
    await TalmudDafRepository.debugCloseAll();
    fixture.close();
  });
  test('an edition that needs a newer renderer is not offered', () async {
    final source = integratedTestSources.first;
    final candidate = book(source.$1, source.$2);
    for (final (version, offered) in [
      ('99.0.0', false),
      (null, false),
      (kDafRendererVersion, true),
      ('0.1.0', true),
    ]) {
      fixture.setRequiredRenderer(version);
      expect(fixture.index.pages.isNotEmpty, offered, reason: '$version');
      TalmudDafAvailability.invalidate();
      await TalmudDafAvailability.ensureLoaded();
      expect(
        TalmudDafAvailability.supports(candidate),
        offered,
        reason: '$version',
      );
    }
  });
  test('a malformed edition is logged once and hides no other', () async {
    AppPaths.debugOverrideDataRootPath(fixture.directory.path);
    addTearDown(() => AppPaths.debugOverrideDataRootPath(null));
    DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
    addTearDown(() => DafOutputPolicy.debugResolve = null);
    fixture.edition('bad-recipe', volume: 'א');
    fixture.edition('bad-order', volume: 'ב');
    fixture.edition('bad-coverage', volume: 'ג');
    fixture.db.execute(
      "UPDATE fixed_page_edition SET recipeJson='{oops' WHERE id='bad-recipe'",
    );
    fixture.db.execute(
      "UPDATE fixed_page_page SET ordinal=1 WHERE editionId='bad-order'",
    );
    fixture.db.execute(
      "UPDATE fixed_page_page SET coverageJson='[{}]' WHERE editionId='bad-coverage'",
    );
    final source = integratedTestSources.first;
    final candidate = book(source.$1, source.$2);
    for (var i = 0; i < 2; i++) {
      TalmudDafAvailability.invalidate();
      await TalmudDafAvailability.ensureLoaded();
      expect(TalmudDafAvailability.supports(candidate), isTrue);
      expect(await TalmudDafAvailability.canOpen(candidate, const []), isTrue);
    }
    await ErrorLogFile.flushPending();
    final log = ErrorLogFile.resolveFile().readAsStringSync();
    int count(String text) => text.allMatches(log).length;
    expect(count('invalid edition hidden'), 3);
    for (final edition in ['bad-recipe', 'bad-order', 'bad-coverage']) {
      expect(count(edition), 1, reason: edition);
    }
  });
  test('daf yomi opens the text when the fixed page can show it', () async {
    final source = integratedTestSources.first;
    final text = book(source.$1, source.$2);
    final pdf = PdfBook(title: source.$2, path: '/pdf/${source.$2}.pdf');
    expect(await pickDafYomiBook([pdf, text], source.$2), same(text));
    final partial = TextBook(title: 'פירוש ${source.$2}', id: 999);
    expect(await pickDafYomiBook([partial, pdf, text], source.$2), same(text));
    await PageShapeSettingsManager.saveViewModePreference(source.$2, true);
    expect(await pickDafYomiBook([pdf, text], source.$2), same(pdf));
    await FixedPagePreferences.save(text, true);
    expect(await pickDafYomiBook([pdf, text], source.$2), same(text));
    await FixedPagePreferences.save(text, false);
    expect(await pickDafYomiBook([pdf, text], source.$2), same(pdf));
    final unsupported = book(999, source.$2);
    expect(await pickDafYomiBook([pdf, unsupported], source.$2), same(pdf));
  });

  test('availability comes from main library source identity for every kind of book', () async {
    await Future.wait(
      List.generate(20, (_) => TalmudDafAvailability.ensureLoaded()),
    );
    for (final source in integratedTestSources) {
      expect(
        TalmudDafAvailability.supports(book(source.$1, source.$2)),
        isTrue,
      );
      expect(TalmudDafAvailability.supports(book(999, source.$2)), isFalse);
      expect(
        TalmudDafAvailability.supports(book(source.$1, 'שם אחר')),
        isFalse,
      );
      expect(
        TalmudDafAvailability.supports(
          book(source.$1, source.$2, source: BookSource.user),
        ),
        isFalse,
      );
      expect(
        TalmudDafAvailability.supports(
          book(source.$1, source.$2).copyWith(versionTitle: 'other'),
        ),
        isFalse,
      );
    }
  });
  test('changed library path drops previous cached identities without compiled book names', () async {
    await TalmudDafAvailability.ensureLoaded();
    final source = integratedTestSources.first;
    expect(TalmudDafAvailability.supports(book(source.$1, source.$2)), isTrue);
    final other = IntegratedPageFixture();
    try {
      other.db.execute('UPDATE fixed_page_edition SET builtInputHash=NULL');
      await Settings.setValue(
        SettingsRepository.keyDbEffectivePath,
        other.path,
      );
      expect(
        TalmudDafAvailability.supports(book(source.$1, source.$2)),
        isFalse,
      );
      await TalmudDafAvailability.ensureLoaded();
      expect(
        TalmudDafAvailability.supports(book(source.$1, source.$2)),
        isFalse,
      );
    } finally {
      other.close();
    }
  });
  test(
    'a format 2 edition offers its sources without decoding pages',
    () async {
      fixture.db.execute('DELETE FROM fixed_page_edition');
      fixture.edition('anchored', format: 2);
      await TalmudDafAvailability.ensureLoaded();
      for (final source in integratedTestSources) {
        expect(
          TalmudDafAvailability.supports(book(source.$1, source.$2)),
          isTrue,
        );
      }
    },
    skip: openZstdForTests() == null ? 'libzstd אינו זמין' : null,
  );
  test('stale edition is removed on refresh', () async {
    await TalmudDafAvailability.ensureLoaded();
    fixture.db.execute("UPDATE fixed_page_edition SET inputHash='new'");
    TalmudDafAvailability.invalidate();
    await TalmudDafAvailability.ensureLoaded();
    final source = integratedTestSources.first;
    expect(TalmudDafAvailability.supports(book(source.$1, source.$2)), isFalse);
  });
  test('a library without fixed-page tables is unavailable', () async {
    final path = '${fixture.directory.path}/legacy.db';
    final db = sqlite3.open(path);
    db.execute('CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    db.execute('CREATE TABLE book(id INTEGER PRIMARY KEY,title TEXT)');
    db.close();
    expect(readIntegratedSourceBooks(path).books, isEmpty);
    await expectLater(
      TalmudDafRepository.acquire(path),
      throwsA(isA<TalmudDafMissingDataException>()),
    );
    expect(File(path).existsSync(), isTrue);
  });

  test(
    'the edition group is kept for opening before the library is read',
    () async {
      fixture.edition(
        'grouped',
        volume: 'כרך בקבוצה',
        presentation: {
          'group': {'id': 'g', 'title': 'קבוצה', 'order': 1},
        },
      );
      final source = integratedTestSources.first;
      await TalmudDafAvailability.ensureLoaded();
      expect(TalmudDafAvailability.groupIdOf(book(source.$1, source.$2)), 'g');
      TalmudDafAvailability.invalidate();
      await TalmudDafAvailability.waitForReads();
      // מסד שאינו קיים: הקריאה נכשלת, והקבוצות עדיין ידועות בהמשך ההפעלה.
      await Settings.setValue(
        SettingsRepository.keyDbEffectivePath,
        '${fixture.path}.missing',
      );
      TalmudDafAvailability.invalidate();
      await TalmudDafAvailability.ensureLoaded();
      expect(
        TalmudDafAvailability.supports(book(source.$1, source.$2)),
        isFalse,
      );
      expect(TalmudDafAvailability.groupIdOf(book(source.$1, source.$2)), 'g');
      expect(
        Settings.getValue<String>(TalmudDafAvailability.groupsSettingsKey),
        contains('"g"'),
      );
      TalmudDafAvailability.invalidate();
      expect(
        TalmudDafAvailability.groupIdOf(
          TextBook(
            title: source.$2,
            source: BookSource.official,
            categoryPath: 'מקור כללי',
          ),
        ),
        'g',
      );
    },
  );

  group('fixed_page_source_book', () {
    void listSources(Iterable<(int, String)> rows) {
      fixture.db.execute(
        'CREATE TABLE fixed_page_source_book(editionId TEXT NOT NULL,bookId INTEGER NOT NULL,PRIMARY KEY(editionId,bookId)) WITHOUT ROWID',
      );
      for (final (bookId, edition) in rows) {
        fixture.db.execute('INSERT INTO fixed_page_source_book VALUES(?,?)', [
          edition,
          bookId,
        ]);
      }
    }

    test('both schema variants offer the same books', () async {
      final scanned = fixture.sourceBooks;
      expect(scanned, isNotEmpty);
      listSources([for (final (id, _) in scanned) (id, 'rambam')]);
      expect(fixture.sourceBooks, scanned);
    });

    test('the table decides, without reading page coverage', () async {
      listSources([(integratedTestSources.first.$1, 'rambam')]);
      fixture.db.execute("UPDATE fixed_page_page SET coverageJson='[]'");
      expect(fixture.sourceBooks, {
        (integratedTestSources.first.$1, integratedTestSources.first.$2),
      });
    });

    test('the index reads only the editions of the opened book', () async {
      fixture.edition('other', volume: 'כרך אחר');
      listSources([
        for (final (id, _, _) in integratedTestSources) (id, 'rambam'),
      ]);
      final repository = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(repository.release);
      final source = integratedTestSources.first;
      await repository.prepareFor(book(source.$1, source.$2));
      final entries = repository.sourceIndex.forBook(
        book(source.$1, source.$2),
      );
      expect(entries, isNotEmpty);
      expect(
        {
          for (final entry in entries)
            (jsonDecode(entry.page.tract) as List)[0],
        },
        {'rambam'},
      );
    });

    test(
      'a corrupt edition removes only its exclusive books when discovered',
      () async {
        final shared = book(
          integratedTestSources.first.$1,
          integratedTestSources.first.$2,
        );
        final exclusive = book(
          integratedTestSources.last.$1,
          integratedTestSources.last.$2,
        );
        fixture.edition('other');
        listSources([
          (shared.id!, 'rambam'),
          (exclusive.id!, 'rambam'),
          (shared.id!, 'other'),
        ]);
        fixture.db.execute(
          "UPDATE fixed_page_page SET coverageJson='[7]' WHERE editionId='rambam'",
        );
        DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
        addTearDown(() => DafOutputPolicy.debugResolve = null);

        await TalmudDafAvailability.ensureLoaded();
        expect(TalmudDafAvailability.supports(exclusive), isTrue);
        expect(await TalmudDafAvailability.canOpen(shared, const []), isTrue);
        expect(TalmudDafAvailability.supports(shared), isTrue);
        expect(TalmudDafAvailability.supports(exclusive), isFalse);
      },
    );
  });

  test('returning to the app does not reload unchanged availability', () async {
    await TalmudDafAvailability.ensureLoaded();
    final source = integratedTestSources.first;
    expect(TalmudDafAvailability.supports(book(source.$1, source.$2)), isTrue);
    await pumpEventQueue();
    final before = TalmudDafAvailability.changes.value;
    await TalmudDafAvailability.refreshIfChanged();
    await pumpEventQueue();
    expect(TalmudDafAvailability.changes.value, before);
    expect(TalmudDafAvailability.supports(book(source.$1, source.$2)), isTrue);
    // שינוי בקובץ הספרייה מחוץ לאפליקציה נקרא שוב בחזרה אליה.
    fixture.db.execute("UPDATE fixed_page_edition SET inputHash='new'");
    await TalmudDafAvailability.refreshIfChanged();
    await pumpEventQueue();
    expect(TalmudDafAvailability.supports(book(source.$1, source.$2)), isFalse);
    expect(TalmudDafAvailability.changes.value, greaterThan(before));
  });

  test('an atomic library replacement retires the reader on resume', () async {
    await TalmudDafAvailability.ensureLoaded();
    final reader = await TalmudDafRepository.acquire(fixture.path);
    addTearDown(reader.release);
    final tract = reader.tracts.single.name;
    expect(reader.editionTitle(tract), 'rambam');
    await reader.load(reader.pages(tract).single);

    final replacement = IntegratedPageFixture();
    addTearDown(replacement.close);
    replacement.db.execute("UPDATE fixed_page_edition SET title='rambam2'");
    final original = File(fixture.path).statSync();
    final nextFile = File(replacement.path);
    expect(nextFile.lengthSync(), original.size);
    nextFile.setLastModifiedSync(original.modified);
    final serial = TalmudDafRepository.librarySerial;
    nextFile.renameSync(fixture.path);
    expect(File(fixture.path).statSync().modified, original.modified);

    await TalmudDafAvailability.refreshIfChanged();
    expect(reader.isClosed, isTrue);
    expect(TalmudDafRepository.librarySerial, greaterThan(serial));
    final fresh = await TalmudDafRepository.acquire(fixture.path);
    addTearDown(fresh.release);
    expect(fresh.editionTitle(tract), 'rambam2');
  }, skip: Platform.isWindows);

  test(
    'a library write keeps the offered books until the new ones are read',
    () async {
      await TalmudDafAvailability.ensureLoaded();
      final source = integratedTestSources.first;
      TalmudDafAvailability.invalidate();
      expect(
        TalmudDafAvailability.supports(book(source.$1, source.$2)),
        isTrue,
      );
      await TalmudDafAvailability.waitForReads();
    },
  );

  test(
    'a finished library write reloads the offered books by itself',
    () async {
      await TalmudDafAvailability.ensureLoaded();
      final source = integratedTestSources.first;
      expect(
        TalmudDafAvailability.supports(book(source.$1, source.$2)),
        isTrue,
      );
      final before = TalmudDafAvailability.changes.value;
      fixture.db.execute("UPDATE fixed_page_edition SET inputHash='new'");
      // כמו reopenAfterExternalWrite: בלי פתיחת ספר ובלי ensureLoaded.
      TalmudDafAvailability.invalidate();
      await pumpEventQueue();
      await TalmudDafAvailability.waitForReads();
      await pumpEventQueue();
      expect(TalmudDafAvailability.changes.value, greaterThan(before));
      expect(
        TalmudDafAvailability.supports(book(source.$1, source.$2)),
        isFalse,
      );
    },
  );

  test('a library reset reloads the offered books when it ends', () async {
    await TalmudDafAvailability.ensureLoaded();
    final source = integratedTestSources.first;
    expect(TalmudDafAvailability.supports(book(source.$1, source.$2)), isTrue);
    final before = TalmudDafAvailability.changes.value;
    fixture.db.execute("UPDATE fixed_page_edition SET inputHash='new'");
    // כמו resetLibraryRuntimeState: הביטול קורה בתוך השהיית הקריאה.
    await TalmudDafRepository.withLibraryReadHold(() async {
      TalmudDafAvailability.invalidate();
      await pumpEventQueue();
    });
    await pumpEventQueue();
    await TalmudDafAvailability.waitForReads();
    await pumpEventQueue();
    expect(TalmudDafAvailability.changes.value, greaterThan(before));
    expect(TalmudDafAvailability.supports(book(source.$1, source.$2)), isFalse);
  });
}
