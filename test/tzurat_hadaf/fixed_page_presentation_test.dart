import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/integrated_page_database.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/models/fixed_page_presentation.dart';
import 'package:otzaria/tzurat_hadaf/models/fixed_page_session.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_locator.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import 'integrated_page_test_support.dart';

Map<String, Object?> _group(
  int order, {
  String id = 'shas',
  String title = 'תלמוד בבלי',
}) => {
  'group': {'id': id, 'title': title, 'order': order},
};

String _tract(String edition, String volume) => jsonEncode([edition, volume]);

TextBook _book(int index) {
  final (id, title, _) = integratedTestSources[index];
  return TextBook(
    id: id,
    title: title,
    source: BookSource.official,
    categoryPath: 'מקור כללי',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IntegratedPageFixture fixture;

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

  Future<TalmudDafRepository> open() async {
    final repository = await TalmudDafRepository.open(fixture.path);
    addTearDown(repository.close);
    return repository;
  }

  group('parsing', () {
    FixedPagePresentation parse(Object? value, {List<int>? books}) =>
        FixedPagePresentation.parse(
          jsonEncode(value),
          books: books == null ? null : jsonEncode(books),
        );

    test('a full declaration is read', () {
      final value = parse(
        {
          ..._group(3),
          'primaryBooks': [101, 102],
          'firstSide': 'right',
        },
        books: [101, 102, 103],
      );
      expect(value.group, (id: 'shas', title: 'תלמוד בבלי', order: 3));
      expect(value.primaryBooks, {101, 102});
      expect(value.isPrimary(103), isFalse);
      expect(value.firstSide, DafFirstSide.right);
      expect(value.ignored, isEmpty);
    });

    test('without a declaration every book is primary and nothing changes', () {
      for (final value in [FixedPagePresentation.parse(null), parse({})]) {
        expect(value.group, isNull);
        expect(value.primaryBooks, isNull);
        expect(value.isPrimary(999), isTrue);
        expect(value.firstSide, DafFirstSide.left);
        expect(value.ignored, isEmpty);
      }
    });

    test('an invalid value is ignored alone', () {
      for (final (bad, key) in <(Map<String, Object?>, String)>[
        ({'group': 'shas'}, 'group'),
        ({'group': null}, 'group'),
        (
          {
            'group': {'id': 'shas', 'title': 'תלמוד'},
          },
          'group',
        ),
        (_group(1, id: ''), 'group'),
        (_group(1, title: ''), 'group'),
        (
          {
            'group': {'id': 'shas', 'title': 'תלמוד', 'order': 1.5},
          },
          'group',
        ),
        ({'primaryBooks': <int>[]}, 'primaryBooks'),
        ({'primaryBooks': 101}, 'primaryBooks'),
        (
          {
            'primaryBooks': ['101'],
          },
          'primaryBooks',
        ),
        (
          {
            'primaryBooks': [999],
          },
          'primaryBooks',
        ),
        ({'firstSide': 'middle'}, 'firstSide'),
        ({'firstSide': 1}, 'firstSide'),
        ({'future': true}, 'future'),
      ]) {
        final value = parse(
          {
            ..._group(2),
            'primaryBooks': [101],
            'firstSide': 'right',
            ...bad,
          },
          books: [101, 102],
        );
        expect(value.ignored, [key], reason: '$bad');
        expect(value.group?.order, key == 'group' ? null : 2);
        expect(value.primaryBooks, key == 'primaryBooks' ? null : {101});
        expect(
          value.firstSide,
          key == 'firstSide' ? DafFirstSide.left : DafFirstSide.right,
        );
      }
      for (final value in [null, 'shas', 7, <int>[]]) {
        expect(parse(value).ignored, ['presentation'], reason: '$value');
      }
    });
  });

  group('groups', () {
    test('37 editions are one edition, in the declared order', () async {
      // סדר המזהים הפוך לסדר המוצהר.
      for (var order = 1; order <= 37; order++) {
        fixture.edition(
          'shas-${(99 - order)}',
          volume: 'מסכת $order',
          presentation: _group(order),
        );
      }
      final source = await open();
      final expected = [
        for (var order = 1; order <= 37; order++)
          _tract('shas-${99 - order}', 'מסכת $order'),
      ];
      for (final tract in [expected.first, expected[20], expected.last]) {
        expect(await source.groupTracts(tract), expected);
        expect(source.editionTitle(tract), 'תלמוד בבלי');
        expect(
          (await dafPrintEditionPages(source, tract)).map((page) => page.tract),
          expected,
        );
      }
      expect(
        await dafPrintEditionPages(source, expected[4], wholeGroup: false),
        source.pages(expected[4]),
      );
    });

    test(
      'an edition that is not available leaves the rest of its print group',
      () async {
        for (var order = 1; order <= 5; order++) {
          fixture.edition(
            'shas-$order',
            volume: 'מסכת $order',
            requiredRenderer: order == 3 ? '99.0.0' : '0.9.0',
            presentation: _group(order),
          );
        }
        fixture.db.execute(
          "UPDATE fixed_page_edition SET inputHash='new' WHERE id='shas-2'",
        );
        fixture.db.execute(
          "UPDATE fixed_page_page SET coverageJson='[7]' WHERE editionId='shas-5'",
        );
        final source = await open();
        final first = _tract('shas-1', 'מסכת 1');
        expect(
          (await dafPrintEditionPages(source, first)).map((page) => page.tract),
          [
            _tract('shas-1', 'מסכת 1'),
            _tract('shas-4', 'מסכת 4'),
          ],
        );
      },
    );

    test('each covered book knows its group, for the view preference', () {
      fixture.edition('a-1', volume: 'א1', presentation: _group(1));
      fixture.edition(
        'b-1',
        volume: 'ב1',
        presentation: _group(1, id: 'b'),
      );
      final read = readIntegratedSourceBooks(fixture.path);
      expect(read.groups.keys.toSet(), read.books);
      expect(read.groups.values.toSet(), {'b'});
    });

    test('the source-book table carries the group as well', () {
      fixture.edition(
        'b-1',
        volume: 'ב1',
        presentation: _group(1, id: 'b'),
      );
      final books = readIntegratedSourceBooks(fixture.path).books;
      fixture.db.execute(
        'CREATE TABLE fixed_page_source_book(editionId TEXT NOT NULL,bookId INTEGER NOT NULL,PRIMARY KEY(editionId,bookId)) WITHOUT ROWID',
      );
      for (final (id, _) in books) {
        fixture.db.execute(
          "INSERT INTO fixed_page_source_book VALUES('b-1',?)",
          [id],
        );
      }
      final read = readIntegratedSourceBooks(fixture.path);
      expect(read.books, books);
      expect(read.groups, {for (final book in books) book: 'b'});
    });

    test('two groups and ungrouped editions stay apart', () async {
      fixture.page(volume: 'כרך שני');
      fixture.edition('a-2', volume: 'א2', presentation: _group(2));
      fixture.edition(
        'b-1',
        volume: 'ב1',
        presentation: _group(1, id: 'b', title: 'קבוצה שנייה'),
      );
      fixture.edition('a-1', volume: 'א1', presentation: _group(1));
      // שני כרכים במהדורה אחת של הקבוצה נשארים בסדרם.
      fixture.page(edition: 'a-1', volume: 'ת-א1');
      fixture.edition('plain');
      final source = await open();
      final first = [
        _tract('a-1', 'א1'),
        _tract('a-1', 'ת-א1'),
        _tract('a-2', 'א2'),
      ];
      for (final tract in first) {
        expect(await source.groupTracts(tract), first);
      }
      final other = _tract('b-1', 'ב1');
      expect(await source.groupTracts(other), [other]);
      expect(source.editionTitle(other), 'קבוצה שנייה');

      final volume = _tract('rambam', 'הלכות תשובה');
      expect(await source.groupTracts(volume), isNull);
      expect(source.editionTitle(volume), 'rambam');
      expect(
        (await dafPrintEditionPages(source, volume)).map((page) => page.tract),
        [volume, _tract('rambam', 'כרך שני')],
      );
      final plain = _tract('plain', 'הלכות תשובה');
      expect(await dafPrintEditionPages(source, plain), source.pages(plain));
    });

    test(
      'a grouped volume reports the group name and its own identity',
      () async {
        fixture.db.execute('DELETE FROM fixed_page_edition');
        fixture.edition(
          'shas-1',
          volume: 'ברכות',
          presentation: {..._group(1), 'firstSide': 'right'},
        );
        final source = await open();
        final location = await locateTalmudDaf(
          _book(0),
          0,
          source,
          toc: const [],
          verifySource: (_) async => BookProtection.none,
        );
        expect(location!.tract, _tract('shas-1', 'ברכות'));
        expect(
          TalmudDafRef.fromViewHint(location.ref.viewHint),
          TalmudDafRef(_tract('shas-1', 'ברכות'), 'א'),
        );
        final volume = FixedPageVolume.ofRepository(
          source,
          location,
          book: _book(0),
          baseProtection: () => BookProtection.none,
          displayProfile: () => null,
        );
        expect(volume.editionName, 'תלמוד בבלי');
        expect(source.firstSideOf(location.tract), DafFirstSide.right);
      },
    );

    testWidgets('pages of another edition are printed in its own fonts', (
      tester,
    ) async {
      await tester.runAsync(() async {
        fixture.edition('shas-1', volume: 'א', presentation: _group(1));
        fixture.edition(
          'shas-2',
          volume: 'ב',
          fonts: {'FrankRuehlCLM-Medium.ttf': '0' * 64},
          presentation: _group(2),
        );
        final source = await open();
        final own = _tract('shas-1', 'א'), other = _tract('shas-2', 'ב');
        const style = DafStyle(showPageBorder: false);
        final styleFor = dafPrintStyles(source, own, style);
        expect(await styleFor(source.pages(own).single), same(style));
        final printed = await styleFor(source.pages(other).single);
        expect(printed.fonts.square, isNot(style.fonts.square));
        expect(printed.faces, isNotEmpty);
        expect(printed.showPageBorder, isFalse);
        expect(await styleFor(source.pages(other).single), same(printed));
      });
    });
  });

  group('primary books', () {
    Future<TalmudDafLocation?> locate(
      TalmudDafRepository source,
      int book, {
      TalmudDafRef? preferred,
    }) => locateTalmudDaf(
      _book(book),
      0,
      source,
      toc: const [],
      preferredPage: preferred,
      verifySource: (_) async => BookProtection.none,
    );

    void primaries(String edition, List<int> books) => fixture.db.execute(
      "UPDATE fixed_page_edition SET recipeJson=json_set(recipeJson,'\$.presentation',json(?)) WHERE id=?",
      [
        jsonEncode({'primaryBooks': books}),
        edition,
      ],
    );

    test('only they offer the fixed page', () async {
      primaries('rambam', [101]);
      expect(fixture.sourceBooks, {
        (101, integratedTestSources.first.$2),
      });
      await TalmudDafAvailability.ensureLoaded();
      expect(TalmudDafAvailability.supports(_book(0)), isTrue);
      expect(TalmudDafAvailability.supports(_book(1)), isFalse);

      // בחירה שנשמרה למפרש אינה פותחת את המהדורה, ואינה נמחקת.
      await FixedPagePreferences.save(_book(1), true);
      expect(await TalmudDafAvailability.canOpen(_book(1), const []), isFalse);
      expect(FixedPagePreferences.get(_book(1)), isTrue);

      final source = await open();
      expect((await locate(source, 0))?.tract, isNotNull);
      expect(await locate(source, 1), isNull);
      // הכיסוי עצמו נשאר: העתקה, מפרשים והדגשות.
      expect(source.sourceIndex.forBook(_book(1)), isNotEmpty);
    });

    test('a book opens the edition it is primary in', () async {
      // המהדורה שבה הספר הוא מפרש קודמת בסדר המזהים.
      fixture.edition(
        'a-other',
        presentation: {
          'primaryBooks': [102],
        },
      );
      primaries('rambam', [101]);
      final source = await open();
      const volume = 'הלכות תשובה';
      expect((await locate(source, 0))?.tract, _tract('rambam', volume));
      expect((await locate(source, 1))?.tract, _tract('a-other', volume));
      expect(await locate(source, 2), isNull);

      // מקום שנשמר בעמוד של המהדורה האחרת נפתח בה.
      final saved = TalmudDafRef(_tract('a-other', volume), 'א');
      expect((await locate(source, 0, preferred: saved))?.ref, saved);
    });

    test('an edition without the key offers every covered book', () async {
      fixture.edition(
        'a-other',
        presentation: {
          'primaryBooks': [102],
        },
      );
      expect(
        fixture.sourceBooks.map((book) => book.$1).toSet(),
        {101, 102, 103},
      );
    });
  });

  test(
    'invalid presentations keep every edition and are logged once',
    () async {
      AppPaths.debugOverrideDataRootPath(fixture.directory.path);
      addTearDown(() => AppPaths.debugOverrideDataRootPath(null));
      fixture.edition(
        'broken',
        volume: 'פגום',
        presentation: {..._group(1), 'primaryBooks': 'all', 'color': 'red'},
      );
      fixture.edition('scalar', volume: 'ערך', presentation: 'shas');
      fixture.edition('valid', volume: 'תקין', presentation: _group(2));
      expect(fixture.sourceBooks, hasLength(3));
      final source = await open();
      expect(source.tracts, hasLength(4));
      expect(await source.groupTracts(_tract('valid', 'תקין')), [
        _tract('broken', 'פגום'),
        _tract('valid', 'תקין'),
      ]);
      await open();
      await ErrorLogFile.flushPending();
      final log = ErrorLogFile.resolveFile().readAsStringSync();
      int count(String text) => text.allMatches(log).length;
      expect(count('presentation ignored'), 2);
      expect(count('presentation keys: color, primaryBooks'), 1);
      expect(count('presentation keys: presentation'), 1);
    },
  );
}
