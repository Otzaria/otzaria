import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/text_book/companion/companion_book_sync.dart';
import 'package:otzaria/text_book/companion/companion_books.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/reader_screen_rig.dart';
import '../../test_helpers/stub_tabs_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  TextBookTab textTab(
    String title, {
    BookSource source = BookSource.official,
  }) => TextBookTab(
    book: TextBook(title: title, source: source),
    index: 0,
  );

  group('companion pairs', () {
    test('only the listed primaries have a companion', () {
      expect(companionTitleOf(TextBook(title: 'משנה ברורה')), 'ביאור הלכה');
      expect(companionTitleOf(TextBook(title: 'ביאור הלכה')), isNull);
      expect(companionTitleOf(TextBook(title: 'שער הציון')), isNull);
      expect(
        companionTitleOf(TextBook(title: 'חוות דעת חדושים')),
        'חוות דעת ביאורים',
      );
      expect(companionTitleOf(TextBook(title: 'חוות דעת ביאורים')), isNull);
      expect(
        companionTitleOf(
          TextBook(title: 'נתיבות המשפט, חידושים על שולחן ערוך חושן משפט'),
        ),
        'נתיבות המשפט, ביאורים על שולחן ערוך חושן משפט',
      );
    });

    test('Urim and Kreti open with Tumim and Pleti', () {
      expect(
        companionTitleOf(TextBook(title: 'אורים ותומים, אורים')),
        'אורים ותומים, תומים',
      );
      expect(companionTitleOf(TextBook(title: 'אורים ותומים, תומים')), isNull);
      expect(
        companionTitleOf(TextBook(title: 'כרתי על שולחן ערוך יורה דעה')),
        'פלתי על שולחן ערוך יורה דעה',
      );
      expect(
        companionTitleOf(TextBook(title: 'פלתי על שולחן ערוך יורה דעה')),
        isNull,
      );
      expect(
        partnerTitleOf(TextBook(title: 'אורים ותומים, תומים')),
        'אורים ותומים, אורים',
      );
      expect(
        partnerTitleOf(TextBook(title: 'פלתי על שולחן ערוך יורה דעה')),
        'כרתי על שולחן ערוך יורה דעה',
      );
      expect(companionLabelOf('אורים ותומים, תומים'), 'תומים');
      expect(companionLabelOf('פלתי על שולחן ערוך יורה דעה'), 'פלתי');
      // בתוך הספר המשני הכפתור מציג את התווית הקצרה של הראשי.
      expect(companionLabelOf('אורים ותומים, אורים'), 'אורים');
      expect(companionLabelOf('כרתי על שולחן ערוך יורה דעה'), 'כרתי');
      // הזוגות האלה עוקבים לפי קישורי הבסיס, לא לפי כותרות.
      expect(syncsByHeadings(TextBook(title: 'אורים ותומים, אורים')), isFalse);
      expect(
        syncsByHeadings(TextBook(title: 'כרתי על שולחן ערוך יורה דעה')),
        isFalse,
      );
    });

    test('each book of a pair finds the other', () {
      expect(partnerTitleOf(TextBook(title: 'משנה ברורה')), 'ביאור הלכה');
      expect(partnerTitleOf(TextBook(title: 'ביאור הלכה')), 'משנה ברורה');
      expect(
        partnerTitleOf(TextBook(title: 'פרי מגדים אשל אברהם על אורח חיים')),
        'פרי מגדים משבצות זהב על אורח חיים',
      );
      expect(partnerTitleOf(TextBook(title: 'שער הציון')), isNull);
      expect(
        partnerTitleOf(TextBook(title: 'ביאור הלכה', source: BookSource.user)),
        isNull,
      );
    });

    test('בדיקת עוגנים חלופיים: אורים ותומים, כרתי ופלתי ופרי מגדים', () {
      final titles = kCompanionBookTitles.entries.expand(
        (entry) => [entry.key, entry.value],
      );
      expect(
        titles.where(
          (title) => triesAlternateBaseLinks(TextBook(title: title)),
        ),
        unorderedEquals([
          'אורים ותומים, אורים',
          'אורים ותומים, תומים',
          'כרתי על שולחן ערוך יורה דעה',
          'פלתי על שולחן ערוך יורה דעה',
          // ט"ז / מגן אברהם, ולצדם השולחן ערוך (issue #8643).
          'פרי מגדים משבצות זהב על אורח חיים',
          'פרי מגדים אשל אברהם על אורח חיים',
        ]),
      );
    });

    test('only a primary opens with its companion', () {
      expect(
        companionTitleOf(
          TextBook(title: 'פרי מגדים משבצות זהב על אורח חיים'),
        ),
        'פרי מגדים אשל אברהם על אורח חיים',
      );
      expect(
        companionTitleOf(TextBook(title: 'פרי מגדים אשל אברהם על אורח חיים')),
        isNull,
      );
    });

    test('long companion titles get a short toolbar label', () {
      expect(companionLabelOf('ביאור הלכה'), 'ביאור הלכה');
      expect(companionLabelOf('חוות דעת ביאורים'), 'ביאורים');
      expect(
        companionLabelOf('נתיבות המשפט, ביאורים על שולחן ערוך חושן משפט'),
        'ביאורים',
      );
      expect(companionLabelOf('חוות דעת חדושים'), 'חידושים');
      expect(
        companionLabelOf('פרי מגדים משבצות זהב על אורח חיים'),
        'משבצות זהב',
      );
      expect(
        companionLabelOf('פרי מגדים אשל אברהם על אורח חיים'),
        'אשל אברהם',
      );
    });

    test('a personal book with the same title has no companion', () {
      final book = TextBook(
        title: 'משנה ברורה',
        source: BookSource.user,
      );
      expect(companionTitleOf(book), isNull);
    });

    test('the right pane of a pair leads, whichever book it is', () {
      final mb = textTab('משנה ברורה');
      final bh = textTab('ביאור הלכה');

      final pair = companionPairOf(CombinedTab(rightTab: bh, leftTab: mb));

      expect(pair?.primary, same(bh));
      expect(pair?.companion, same(mb));
      expect(
        openCompanionPane([CombinedTab(rightTab: mb, leftTab: bh)], mb),
        same(bh),
      );
      expect(
        openCompanionPane([CombinedTab(rightTab: mb, leftTab: bh)], bh),
        same(mb),
      );
    });

    test('the active pane leads, so swapping sides keeps the leader', () {
      final mb = textTab('משנה ברורה');
      final bh = textTab('ביאור הלכה');
      final swapped = CombinedTab(rightTab: bh, leftTab: mb);

      final pair = companionPairOf(swapped, active: mb);

      expect(pair?.primary, same(mb));
      expect(pair?.companion, same(bh));
      expect(companionPairOf(swapped, active: bh)?.primary, same(bh));
    });

    test('only Torat HaBayit follows by headings', () {
      // פרי מגדים: דרך סעיף השולחן ערוך, ובלי קישור רק סימן (issue #8643).
      expect(
        syncsByHeadings(TextBook(title: 'פרי מגדים אשל אברהם על אורח חיים')),
        isFalse,
      );
      expect(
        fallsBackToSiman(TextBook(title: 'פרי מגדים אשל אברהם על אורח חיים')),
        isTrue,
      );
      expect(fallsBackToSiman(TextBook(title: 'משנה ברורה')), isFalse);
      expect(syncsByHeadings(TextBook(title: 'תורת הבית הארוך')), isTrue);
      expect(syncsByHeadings(TextBook(title: 'תורת הבית הקצר')), isTrue);
      expect(syncsByHeadings(TextBook(title: 'משנה ברורה')), isFalse);
    });

    test('תורת הבית הקצר נפתח לצד הארוך (Otzaria/otzaria#6775)', () {
      expect(
        companionTitleOf(TextBook(title: 'תורת הבית הארוך')),
        'תורת הבית הקצר',
      );
      expect(companionTitleOf(TextBook(title: 'תורת הבית הקצר')), isNull);
      expect(
        partnerTitleOf(TextBook(title: 'תורת הבית הקצר')),
        'תורת הבית הארוך',
      );
      expect(companionLabelOf('תורת הבית הקצר'), 'הבית הקצר');
      expect(companionLabelOf('תורת הבית הארוך'), 'הבית הארוך');
      expect(
        usesHouseAndGateHeadings(TextBook(title: 'תורת הבית הארוך')),
        isTrue,
      );
      expect(
        usesHouseAndGateHeadings(TextBook(title: 'תורת הבית הקצר')),
        isTrue,
      );
      expect(
        usesHouseAndGateHeadings(
          TextBook(
            title: 'תורת הבית הארוך',
            source: BookSource.attached('test'),
          ),
        ),
        isFalse,
      );
    });

    test('another book beside Mishnah Berurah is not its companion', () {
      final mb = textTab('משנה ברורה');
      final other = CombinedTab(rightTab: mb, leftTab: textTab('שער הציון'));

      expect(companionPairOf(other), isNull);
      expect(openCompanionPane([other], mb), isNull);
    });
  });

  group('baseLinksNear', () {
    Link source(int line, {int provenance = 0}) => Link(
      heRef: 'שולחן ערוך',
      index1: line + 1,
      path2: 'שולחן ערוך, אורח חיים',
      index2: 10 + line,
      connectionType: LinkTypes.source,
      baseProvenance: provenance,
    );

    test('takes the base link of the line itself', () {
      final link = source(5);
      expect(
        CompanionBookSync.baseLinksNear(
          {
            6: [link],
          },
          5,
          includeAlternates: false,
        ),
        [link],
      );
    });

    test('looks back past a heading line without links', () {
      final link = source(3);
      expect(
        CompanionBookSync.baseLinksNear(
          {
            4: [link],
          },
          5,
          includeAlternates: false,
        ),
        [link],
      );
    });

    group('at a heading (issue #7827)', () {
      test('goes forward to its section, not back to the previous one', () {
        final previous = source(3);
        final first = source(7);
        expect(
          CompanionBookSync.baseLinksNear(
            {
              4: [previous],
              8: [first],
            },
            5,
            includeAlternates: false,
            headingLines: {5},
          ),
          [first],
        );
      });

      test('tries the seifim of its section in order, up to the next one', () {
        final links = {
          7: [source(6)],
          8: [source(7)],
          11: [source(10)],
        };
        expect(
          CompanionBookSync.baseLinksNear(
            links,
            5,
            includeAlternates: false,
            headingLines: {5, 9},
          ),
          [links[7]!.single, links[8]!.single],
        );
      });

      test('a line right after the heading also looks forward', () {
        final next = source(8);
        expect(
          CompanionBookSync.baseLinksNear(
            {
              4: [source(3)],
              9: [next],
            },
            6,
            includeAlternates: false,
            headingLines: {5},
          ),
          [next],
        );
      });

      test('a sub-heading then looks back, but not past its parent', () {
        // סימן בשורה 2 ובו סעיפים בשורות 4 ו-6; לסעיף שבשורה 6 אין קישור.
        final previousSeif = source(5);
        expect(
          CompanionBookSync.baseLinksNear(
            {
              6: [previousSeif],
            },
            6,
            includeAlternates: false,
            headingLines: {2, 4, 6},
            subHeadingParents: {4: 2, 6: 2},
          ),
          [previousSeif],
        );
        // הסעיף הראשון בסימן אינו חוזר לסימן הקודם (שורה 1).
        expect(
          CompanionBookSync.baseLinksNear(
            {
              2: [source(1)],
            },
            4,
            includeAlternates: false,
            headingLines: {2, 4},
            subHeadingParents: {4: 2},
          ),
          isEmpty,
        );
      });

      test('a line inside a seif still takes the seif above it', () {
        final seif = source(3);
        expect(
          CompanionBookSync.baseLinksNear(
            {
              4: [seif],
              9: [source(8)],
            },
            6,
            includeAlternates: false,
            headingLines: {1},
          ),
          [seif],
        );
      });
    });

    test('prefers the declared base relation', () {
      final weak = source(5);
      final declared = source(5, provenance: 2);
      expect(
        CompanionBookSync.baseLinksNear(
          {
            6: [weak, declared],
          },
          5,
          includeAlternates: true,
        ),
        [declared],
      );
    });

    test('שומר על סדר הקישורים באותה דרגה בשורה הקרובה', () {
      final first = source(5, provenance: 2);
      final second = first.withTargetRange(20, 20);
      final links = {
        5: [source(4, provenance: 2)],
        6: [first, source(5, provenance: 1), second],
      };
      expect(
        CompanionBookSync.baseLinksNear(links, 6, includeAlternates: true),
        [
          first,
          second,
        ],
      );
      expect(
        CompanionBookSync.baseLinksNear(links, 6, includeAlternates: false),
        [
          first,
        ],
      );
    });

    test('ignores commentary links', () {
      final commentary = Link(
        heRef: 'שער הציון',
        index1: 6,
        path2: 'שער הציון',
        index2: 3,
        connectionType: 'commentary',
      );
      expect(
        CompanionBookSync.baseLinksNear(
          {
            6: [commentary],
          },
          5,
          includeAlternates: true,
        ),
        isEmpty,
      );
    });
  });

  group('sameSimanLine', () {
    List<TocEntry> toc(
      String section,
      Map<String, List<(String, int)>> simanim,
    ) {
      final root = TocEntry(text: section, index: 0);
      for (final MapEntry(key: siman, value: seifim) in simanim.entries) {
        final first = seifim.first.$2 - 1;
        final s = TocEntry(text: siman, index: first, level: 2, parent: root);
        root.children.add(s);
        for (final (seif, index) in seifim) {
          s.children.add(
            TocEntry(text: seif, index: index, level: 3, parent: s),
          );
        }
      }
      return [root];
    }

    final zahav = toc('משבצות זהב', {
      'סימן א': [('סעיף א', 11), ('סעיף ב', 15)],
      'סימן ב': [('סעיף א', 21), ('סעיף ג', 25)],
    });
    final eshel = toc('אשל אברהם', {
      'סימן א': [('סעיף ב', 101)],
      'סימן ב': [('סעיף א', 201), ('סעיף ב', 205)],
    });

    test('lands on the same seif of the same siman', () {
      expect(CompanionBookSync.sameSimanLine(zahav, 22, eshel), 201);
      expect(CompanionBookSync.sameSimanLine(zahav, 16, eshel), 101);
    });

    test('falls back to the siman when the seif is missing', () {
      expect(CompanionBookSync.sameSimanLine(zahav, 26, eshel), 200);
    });

    test('כותרת משנה בתוך סעיף שומרת את הסעיף עד לסימן הבא', () {
      final source = toc('משבצות זהב', {
        'סימן א': [('סעיף ב', 11)],
        'סימן ב': [('סעיף א', 21)],
      });
      final seif = source.single.children.first.children.single;
      seif.children.add(
        TocEntry(text: 'ביאור', index: 13, level: 4, parent: seif),
      );

      expect(CompanionBookSync.sameSimanLine(source, 19, eshel), 101);
      expect(CompanionBookSync.sameSimanLine(source, 20, eshel), 200);
      expect(CompanionBookSync.sameSimanLine(eshel, 101, source), 11);
    });

    test('a line before any siman does not move the companion', () {
      expect(CompanionBookSync.sameSimanLine(zahav, 3, eshel), isNull);
    });

    test('כותרות סימן וסעיף נשמרות במלואן', () {
      final source = toc('משבצות זהב', {
        'סימן א: נוסח א': [('סעיף א', 11)],
        'סימן א: נוסח ב': [('סעיף א: ביאור', 21), ('סעיף א: השלמה', 25)],
      });
      final target = toc('אשל אברהם', {
        'סימן א: נוסח א': [('סעיף א', 101)],
        'סימן א: נוסח ב': [('סעיף א: ביאור', 201), ('סעיף א: השלמה', 205)],
      });
      final seif = source.single.children.last.children.last;
      seif.children.add(
        TocEntry(text: 'הבית הראשון', index: 26, level: 4, parent: seif),
      );
      seif.children.add(
        TocEntry(text: 'השער הראשון', index: 27, level: 4, parent: seif),
      );

      for (final line in [25, 26, 27]) {
        expect(CompanionBookSync.sameSimanLine(source, line, target), 205);
      }
      expect(CompanionBookSync.sameSimanLine(target, 205, source), 25);
    });

    group('תורת הבית (Otzaria/otzaria#6775)', () {
      const ordinals = [
        'הראשון',
        'השני',
        'השלישי',
        'הרביעי',
        'החמישי',
        'השישי',
        'השביעי',
      ];

      // שורות הכותרות של הבתים והשערים כמו במסד v42.
      List<TocEntry> bayit(
        String title,
        List<(int, List<int>)> houses, {
        String? lastHouseName,
        int? lastHouseIntro,
        int? intro,
      }) {
        final root = TocEntry(text: title, index: 0);
        if (intro != null) {
          root.children.add(
            TocEntry(text: 'הקדמה', index: intro, level: 2, parent: root),
          );
        }
        for (final (i, (line, gates)) in houses.indexed) {
          var name = 'הבית ${ordinals[i]}';
          if (i == houses.length - 1 && lastHouseName != null) {
            name = '$name: $lastHouseName';
          }
          final house = TocEntry(
            text: name,
            index: line,
            level: 2,
            parent: root,
          );
          root.children.add(house);
          if (i == houses.length - 1 && lastHouseIntro != null) {
            house.children.add(
              TocEntry(
                text: 'הקדמה',
                index: lastHouseIntro,
                level: 3,
                parent: house,
              ),
            );
          }
          for (final (g, gate) in gates.indexed) {
            house.children.add(
              TocEntry(
                text: 'השער ${ordinals[g]}',
                index: gate,
                level: 3,
                parent: house,
              ),
            );
          }
        }
        return [root];
      }

      final aroch = bayit(
        'תורת הבית הארוך',
        [
          (52, [53, 57, 61, 63, 65]),
          (68, [69, 75, 77, 96, 99]),
          (103, [104, 108, 110, 119, 122, 124, 126]),
          (128, [129, 139, 144, 146]),
          (151, [152, 154, 160, 162, 167, 170]),
          (175, [176, 178, 181, 183, 185]),
          (187, [192, 194, 197, 202, 210, 213, 216]),
        ],
        intro: 2,
        lastHouseName: 'בית הנשים',
        lastHouseIntro: 188,
      );
      final katzar = bayit('תורת הבית הקצר', [
        (2, [3, 5, 7, 9, 11]),
        (13, [14, 20, 22, 45, 47]),
        (49, [50, 58, 60, 76, 79, 82, 84]),
        (86, [87, 98, 101, 103]),
        (107, [108, 111, 116, 118, 123, 126]),
        (129, [130, 132, 134, 136, 139]),
        (141, [142, 144, 147, 150, 155, 158, 162]),
      ]);

      List<int> gateLines(List<TocEntry> toc) => [
        for (final house in toc.single.children)
          for (final gate in house.children)
            if (gate.text.startsWith('השער ')) gate.index,
      ];

      int? houseAndGateLine(
        List<TocEntry> from,
        int line,
        List<TocEntry> to,
      ) => CompanionBookSync.sameSimanLine(from, line, to, houseAndGate: true);

      test('כל בית מסתנכרן לאותו בית בספר השני, בשני הכיוונים', () {
        final arochHouses = aroch.single.children.skip(1);
        final katzarHouses = katzar.single.children;
        expect(arochHouses, hasLength(7));
        expect(katzarHouses, hasLength(7));
        for (final (i, house) in arochHouses.indexed) {
          final shortHouse = katzarHouses[i];
          expect(
            houseAndGateLine(aroch, house.index, katzar),
            shortHouse.index,
          );
          expect(
            houseAndGateLine(katzar, shortHouse.index, aroch),
            house.index,
          );
        }
      });

      test('כל שער מסתנכרן לאותו שער בספר השני, בשני הכיוונים', () {
        final arochGates = gateLines(aroch);
        final katzarGates = gateLines(katzar);
        expect(arochGates, hasLength(39));
        expect(katzarGates, hasLength(39));
        for (var i = 0; i < 39; i++) {
          // השורה הראשונה של השער, אחרי הכותרת.
          expect(
            houseAndGateLine(aroch, arochGates[i] + 1, katzar),
            katzarGates[i],
          );
          expect(
            houseAndGateLine(katzar, katzarGates[i] + 1, aroch),
            arochGates[i],
          );
        }
      });

      test('בית הנשים של הארוך הוא הבית השביעי של הקצר', () {
        expect(houseAndGateLine(aroch, 187, katzar), 141);
        // ההקדמה לבית הנשים מגיעה לראש הבית בקצר.
        expect(houseAndGateLine(aroch, 190, katzar), 141);
        expect(houseAndGateLine(katzar, 141, aroch), 187);
      });

      test('הקדמת הארוך אינה מזיזה את הקצר', () {
        expect(houseAndGateLine(aroch, 30, katzar), isNull);
      });
    });
  });

  test('the companion follows the primary after the debounce', () {
    fakeAsync((async) {
      final mb = textTab('משנה ברורה');
      final bh = textTab('ביאור הלכה');
      final asked = <int>[];
      final sync = CompanionBookSync(
        primary: mb,
        companion: bh,
        debounce: const Duration(milliseconds: 300),
        resolveCompanionLine: (line) async {
          asked.add(line);
          return line == 40 ? 7 : null;
        },
      );
      async.elapse(const Duration(milliseconds: 400));

      mb.lines.jumpToLine(39);
      async.elapse(const Duration(milliseconds: 100));
      mb.lines.jumpToLine(40);
      async.elapse(const Duration(milliseconds: 400));

      // The intermediate line is skipped, and the companion lands on its line.
      expect(asked, [0, 40]);
      expect(bh.lines.position.value?.topLine, 7);

      sync.dispose();
    });
  });

  test('a change of roles does not move the new follower', () {
    fakeAsync((async) {
      final mb = textTab('משנה ברורה');
      final bh = textTab('ביאור הלכה');
      bh.lines.jumpToLine(12);
      final asked = <int>[];
      final sync = CompanionBookSync(
        primary: bh,
        companion: mb,
        alignNow: false,
        resolveCompanionLine: (line) async {
          asked.add(line);
          return 3;
        },
      );
      async.elapse(const Duration(milliseconds: 400));
      expect(asked, isEmpty);

      bh.lines.jumpToLine(20);
      async.elapse(const Duration(milliseconds: 400));
      expect(asked, [20]);
      expect(mb.lines.position.value?.topLine, 3);

      sync.dispose();
    });
  });

  group('opening a book', () {
    testWidgets('מעבר כרטיסייה בזמן איתור בן הזוג מבטל את הפתיחה', (
      tester,
    ) async {
      await setShowCompanionBookByDefault(false);
      final library = Completer<Library>();
      DataRepository.instance.library = library.future;
      final rig = ReaderRig.create(title: 'משנה ברורה');
      final other = textTab('ספר אחר');
      final bloc = _RecordingTabsBloc(
        TabsState(tabs: [rig.tab, other], currentTabIndex: 0),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
        await rig.dispose();
        other.dispose();
      });
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        rig.wrap(
          MaterialApp(
            home: BlocProvider<TabsBloc>.value(
              value: bloc,
              child: TextBookViewerBloc(
                tab: rig.tab,
                isInCombinedView: false,
                openBookCallback: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('הצג את ביאור הלכה לצד הספר'));
      await tester.pump();
      bloc.switchTo(1);
      await tester.pump();
      library.complete(
        Library(categories: [])..books.add(TextBook(title: 'ביאור הלכה')),
      );
      await tester.pump();

      expect(bloc.openRequests, isEmpty);
      expect(bloc.state.currentTabIndex, 1);
      expect(bloc.state.activePane, same(other));
      expect(showCompanionBookByDefault, isFalse);
    });

    Future<TabsBloc> openWith(
      OpenedTab tab,
      Future<OpenedTab> Function(OpenedTab) withCompanion,
    ) async {
      final bloc = TabsBloc(
        repository: _FakeTabsRepository(),
        disposeDelay: Duration.zero,
        withCompanion: withCompanion,
      );
      bloc.add(AddTab(tab));
      await bloc.stream.firstWhere((s) => s.tabs.isNotEmpty);
      return bloc;
    }

    test(
      'Mishnah Berurah opens beside Biur Halacha and stays active',
      () async {
        final mb = textTab('משנה ברורה');
        final bh = textTab('ביאור הלכה');
        final bloc = await openWith(
          mb,
          (tab) async => CombinedTab(rightTab: tab, leftTab: bh),
        );

        final combined = bloc.state.tabs.single as CombinedTab;
        expect(combined.rightTab, same(mb));
        expect(combined.leftTab, same(bh));
        expect(bloc.state.activePane, same(mb));

        await bloc.close();
      },
    );

    test('the toggle opens the companion on a third of the width', () async {
      final mb = textTab('משנה ברורה');
      final bh = textTab('ביאור הלכה');
      final bloc = await openWith(bh, (tab) async => tab);

      bloc.add(
        OpenTabInSidePane(mb, fromTab: bh, splitRatio: kPrimaryPaneShare),
      );
      await bloc.stream.firstWhere((s) => s.tabs.single is CombinedTab);

      expect((bloc.state.tabs.single as CombinedTab).splitRatio, 2 / 3);
      expect(bloc.state.activePane, same(bh));

      await bloc.close();
    });

    test('גרירת זוג נלווה משאירה את הספר שכבר נקרא בחלונית הפעילה', () async {
      final mb = textTab('משנה ברורה');
      final bh = textTab('ביאור הלכה');
      final bloc = TabsBloc(repository: _FakeTabsRepository());
      addTearDown(bloc.close);
      bloc.add(ReplaceAllTabs([mb, bh], 0));
      await bloc.stream.first;
      bloc.add(CreateCombinedTab(rightTab: bh, leftTab: mb));
      await bloc.stream.firstWhere((s) => s.tabs.singleOrNull is CombinedTab);

      expect(bloc.state.activePane, same(mb));
    });

    test('a book without a companion opens alone', () async {
      final other = textTab('שער הציון');
      final bloc = await openWith(other, withCompanionPane);

      expect(bloc.state.tabs.single, same(other));

      await bloc.close();
    });

    test(
      'Mishnah Berurah opens alone after the user hid the companion',
      () async {
        await setShowCompanionBookByDefault(false);
        final mb = textTab('משנה ברורה');
        final bloc = await openWith(mb, withCompanionPane);

        expect(bloc.state.tabs.single, same(mb));

        await bloc.close();
      },
    );
  });
}

class _FakeTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}
}

class _RecordingTabsBloc extends StubTabsBloc {
  _RecordingTabsBloc(super.initialState);

  final openRequests = <OpenTabInSidePane>[];

  void switchTo(int index) => emit(state.copyWith(currentTabIndex: index));

  @override
  void add(TabsEvent event) {
    if (event is OpenTabInSidePane) openRequests.add(event);
    super.add(event);
  }
}
