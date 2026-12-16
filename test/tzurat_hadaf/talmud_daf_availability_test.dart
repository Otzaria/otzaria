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
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/zstd_test_lib.dart';
import 'integrated_page_test_support.dart';
import 'talmud_daf_test_support.dart';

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
  test(
    'standalone source-free v1 remains readable without embedded integration',
    () async {
      final path = '${fixture.directory.path}/legacy.db';
      writeTestDb(path, {
        'ברכות': ['ב-א'],
      });
      final repository = await TalmudDafRepository.acquire(
        path,
        decompressor: identityDecompressor,
      );
      try {
        expect(repository.coverage, isNull);
        expect(
          (await repository.load(repository.pages('ברכות').first)).elements,
          isNotEmpty,
        );
      } finally {
        await repository.release();
      }
      expect(File(path).existsSync(), isTrue);
    },
  );
}
