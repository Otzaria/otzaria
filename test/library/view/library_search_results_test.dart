import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

LibraryState _results(
  List<Book> books, {
  Library? library,
  List<Category> categories = const [],
  List<String>? topics,
  String query = 'משנה',
}) => LibraryState(
  library: library ?? Library(categories: []),
  searchResults: books,
  searchCategoryResults: categories,
  selectedTopics: topics,
  searchQuery: query,
);

/// סדר הבלוק: תיקיות רשמיות ואישיות מעורבבות.
LibraryState _mishnaSearch() {
  final official = panelCategory('משנה', isOfficial: true);
  final personalRoot = panelCategory('ספרים אישיים', order: 2);
  final personal = panelCategory('משנה - סיכומים', parent: personalRoot);
  return _results(
    [
      TextBook(title: 'משנה ברורה', author: 'החפץ חיים'),
      TextBook(title: 'משניות', author: 'רבי יהודה הנשיא'),
    ],
    library: panelLibrary([official, personalRoot]),
    categories: [personal, official],
  );
}

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets('search shows installed and personal Bavli PDFs beside text', (
    tester,
  ) async {
    late final TextBook text;
    late final PdfBook installed;
    final personal = PdfBook(
      title: 'ברכות',
      path: '/personal/ברכות.PDF',
      source: BookSource.user,
    );
    final bavli = panelCategory(DatabaseConstants.talmudBavliFolderName);
    final seder = panelCategory(
      'סדר זרעים',
      parent: bavli,
      books: (self) => [text = TextBook(title: 'ברכות', category: self)],
    );
    expect(seder.books, hasLength(1));
    installed = PdfBook(
      title: 'ברכות',
      path: r'C:\books\תלמוד בבלי\ברכות.pdf',
      externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
        'ברכות',
      ),
      category: bavli,
    );
    bavli.books.addAll([installed, personal]);

    await LibraryPanelHarness.pump(
      tester,
      state: _results([
        text,
        installed,
        personal,
      ], library: panelLibrary([bavli])),
    );
    expect(
      tester
          .widgetList<LibraryBookRow>(find.byType(LibraryBookRow))
          .map((row) => row.book),
      unorderedEquals([same(text), same(installed), same(personal)]),
    );
  });

  testWidgets('תיקיות באותו שם מציגות את נתיב האב (issue #1718)', (
    tester,
  ) async {
    final shas = panelCategory('תלמוד בבלי');
    final halacha = panelCategory('הלכה', order: 2);
    final shulchanAruch = panelCategory('שולחן ערוך', parent: halacha);
    final folders = [
      for (final parent in [shas, shulchanAruch])
        panelCategory(
          'בית מאיר',
          parent: panelCategory('מפרשים', parent: parent),
        ),
    ];
    await LibraryPanelHarness.pump(
      tester,
      state: _results(
        const [],
        library: panelLibrary([shas, halacha]),
        categories: folders,
      ),
    );
    final rows = find.byType(LibraryCategoryRow);
    expect(rows, findsNWidgets(2));
    for (final (index, path) in [
      'תלמוד בבלי, מפרשים',
      'הלכה, שולחן ערוך, מפרשים',
    ].indexed) {
      expect(
        find.descendant(of: rows.at(index), matching: find.text(path)),
        findsOneWidget,
      );
    }
  });

  testWidgets(
    'מדפי הספרייה לפני הספרים, ותיקיות אישיות אחריהם (issue #2691)',
    (tester) async {
      final harness = await LibraryPanelHarness.pump(
        tester,
        state: _mishnaSearch(),
        options: const PanelOptions(query: 'משנה'),
      );
      expect(panelRowTitles(tester), [
        'משנה',
        'משנה ברורה',
        'משניות',
        'משנה - סיכומים',
      ]);
      // המדף הראשון מסומן, וחץ מטה עובר לספרים.
      await harness.press(tester, LogicalKeyboardKey.arrowDown);
      expect(panelMarkedRow(tester), 'משנה ברורה');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  // issue #8277: 'פלא' מצא 25 מדפים 'ספר הפלאה' (פלא רק בתוך מילה), והם
  // הוצגו לפני 'פלא יועץ'. מדף רשמי קודם לספרים רק כשהשאילתה פותחת מילה בשמו.
  testWidgets('מדף שבו השאילתה רק בתוך מילה בא אחרי הספרים (issue #8277)', (
    tester,
  ) async {
    final mishneTorah = panelCategory('משנה תורה', isOfficial: true);
    final hafalaa = panelCategory(
      'ספר הפלאה',
      parent: mishneTorah,
      isOfficial: true,
    );
    final peleiHaknesset = panelCategory('פלאי הכנסת', isOfficial: true);
    await LibraryPanelHarness.pump(
      tester,
      state: _results(
        [TextBook(title: 'פלא יועץ', author: 'רבי אליעזר פאפו')],
        library: panelLibrary([mishneTorah, peleiHaknesset]),
        categories: [hafalaa, peleiHaknesset],
        query: 'פלא',
      ),
      options: const PanelOptions(query: 'פלא'),
    );
    expect(panelRowTitles(tester), ['פלאי הכנסת', 'פלא יועץ', 'ספר הפלאה']);
  });

  // כתיב אחר של אותה מילה ('זוהר' ל'זהר') מוצא את המדף כמו את הספרים, והמדף
  // נשאר לפניהם: רק שאילתה שבאמצע מילה מורידה מדף אחרי הספרים.
  testWidgets('מדף שנמצא בכתיב אחר של מילה בשמו קודם לספרים (issue #8277)', (
    tester,
  ) async {
    final zohar = panelCategory('זהר', isOfficial: true);
    await LibraryPanelHarness.pump(
      tester,
      state: _results(
        [TextBook(title: 'תיקוני זהר', author: '')],
        library: panelLibrary([zohar]),
        categories: [zohar],
        query: 'זוהר',
      ),
      options: const PanelOptions(query: 'זוהר'),
    );
    expect(panelRowTitles(tester), ['זהר', 'תיקוני זהר']);
  });

  testWidgets('מדף שנמצא רק בהתאמת כתיב מקורבת נשאר אחרי הספרים', (
    tester,
  ) async {
    final shelf = panelCategory('משנתות', isOfficial: true);
    await LibraryPanelHarness.pump(
      tester,
      state: _results(
        [TextBook(title: 'משניות', author: '')],
        library: panelLibrary([shelf]),
        categories: [shelf],
        query: 'משניות',
      ),
      options: const PanelOptions(query: 'משניות'),
    );
    expect(panelRowTitles(tester), ['משניות', 'משנתות']);
  });

  // issue #6893: שם המדף לא נחתך בגלל הנתיב: הנתיב בשורה שנייה.
  for (final (width, scale) in [
    (320.0, 1.0),
    (360.0, 1.3),
    (411.0, 1.0),
    (1200.0, 1.0),
    (1200.0, 2.0),
  ]) {
    testWidgets('הנתיב מתחת לשם, בלי גלישה, ברוחב $width ובהגדלה $scale', (
      tester,
    ) async {
      const title = 'באר היטב';
      final root = panelCategory('ספרי מפרשים', isOfficial: true);
      final parent = panelCategory(
        'תלמוד ירושלמי, מפרשים, הגהות מהר״ם די לונזאנו על תלמוד ירושלמי',
        parent: root,
        isOfficial: true,
      );
      final shelf = panelCategory(title, parent: parent, isOfficial: true);
      await LibraryPanelHarness.pump(
        tester,
        state: _results(
          [TextBook(title: 'ספר', author: 'מחבר')],
          library: panelLibrary([root]),
          categories: [shelf],
        ),
        options: PanelOptions(size: Size(width, 900), textScale: scale),
      );
      expect(tester.takeException(), isNull);

      final row = panelRow(title);
      final titleText = find.descendant(of: row, matching: find.text(title));
      final pathText = find.descendant(
        of: row,
        matching: find.textContaining(parent.title),
      );
      expect(
        tester.renderObject<RenderParagraph>(titleText).didExceedMaxLines,
        isFalse,
      );
      expect(
        tester.getRect(pathText).top,
        greaterThanOrEqualTo(tester.getRect(titleText).bottom - 0.01),
      );
      expect(
        tester.getRect(pathText).bottom,
        lessThanOrEqualTo(tester.getRect(row).bottom),
      );
      // הנתיב נחתך לשורה אחת ומוצג במלואו בריחוף.
      expect(
        find.byTooltip('${root.title}, ${parent.title}'),
        findsOneWidget,
      );
    });
  }

  testWidgets('סינון לפי קטגוריה מסנן גם את התיקיות (issue #2070)', (
    tester,
  ) async {
    final late = panelCategory('אחרונים');
    final kabbalah = panelCategory('קבלה', order: 2);
    await LibraryPanelHarness.pump(
      tester,
      state: _results(
        [TextBook(title: 'דברי תורה', topics: 'קבלה, רמח"ל')],
        library: panelLibrary([late, kabbalah]),
        categories: [
          panelCategory(
            'דברי חיים',
            parent: panelCategory('שות', parent: late),
          ),
          panelCategory('דברי שלום', parent: kabbalah),
        ],
        topics: ['קבלה'],
      ),
    );
    expect(panelRowTitles(tester), ['דברי תורה', 'דברי שלום']);
  });

  testWidgets('הקלדה בשדה אינה בונה מחדש את שורות התוצאות (perf)', (
    tester,
  ) async {
    final results = [for (var i = 0; i < 5; i++) TextBook(title: 'ספר $i')];
    final state = _results(results);
    final harness = await LibraryPanelHarness.pump(tester, state: state);
    final row = tester.widget(find.byType(LibraryBookRow).first);

    await harness.show(
      tester,
      state.copyWith(
        searchQuery: 'ספר ',
        searchResults: results,
        searchCategoryResults: state.searchCategoryResults,
      ),
    );
    expect(tester.widget(find.byType(LibraryBookRow).first), same(row));
  });

  testWidgets('קישור לאוצריא שהודבק בשדה מוצע לפתיחה, ולא כספר חסר', (
    tester,
  ) async {
    final harness = await LibraryPanelHarness.pump(
      tester,
      state: _results(const []),
      options: const PanelOptions(query: 'ספר שאינו קיים'),
    );
    expect(find.text('לא נמצא ספר בשם הזה'), findsOneWidget);

    // המצב הריק עוקב אחרי השדה גם כשהתוצאות עצמן לא השתנו.
    harness.query.text = 'otzaria://open/book/5';
    await harness.settle(tester);
    expect(find.text('זהו קישור ישיר'), findsOneWidget);
    expect(find.text('פתיחת קישור'), findsOneWidget);
    expect(find.text('לא נמצא ספר בשם הזה'), findsNothing);

    // קישור שלא נפתח נשאר בשדה, והחלונית נשארת פתוחה.
    await tester.tap(find.text('פתיחת קישור'));
    await harness.settle(tester);
    expect(harness.query.text, 'otzaria://open/book/5');
    expect(harness.panels.isOpen, isTrue);
  });
}
