import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_match_filter.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/lists/filter_chips_widget.dart';

import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

/// סופר קריאות של [topics] — כך נמדדת עבודת חישוב הצ'יפים בלי תלות בזמן.
class _CountingBook extends TextBook {
  static int topicsReads = 0;

  _CountingBook({required super.title, required super.topics});

  @override
  String get topics {
    topicsReads++;
    return super.topics;
  }
}

final _kindChips = find.byType(FilterChipsSelector<LibraryMatchFilter>);
final _topicChips = find.byType(FilterChipsSelector<String>);
final _toggle = find.byTooltip('סינון תוצאות');

/// חלונית עם תוצאות, אחרי שאזור הסינון נפתח.
Future<LibraryPanelHarness> _pump(
  WidgetTester tester,
  LibraryState state, {
  PanelOptions options = const PanelOptions(query: 'ספר'),
}) async {
  final harness = await LibraryPanelHarness.pump(
    tester,
    state: state,
    options: options,
  );
  expect(_topicChips, findsNothing);
  await tester.tap(_toggle);
  await harness.settle(tester);
  return harness;
}

List<String> _topics(WidgetTester tester) =>
    tester.widget<FilterChipsSelector<String>>(_topicChips).items;

List<LibraryMatchFilter> _kinds(WidgetTester tester) =>
    tester.widget<FilterChipsSelector<LibraryMatchFilter>>(_kindChips).items;

LibraryState _results(List<Book> books, {String query = 'ספר'}) => LibraryState(
  library: Library(categories: []),
  searchResults: books,
  searchQuery: query,
);

/// תוצאות 'טור' כמו בדיווח #4232: שם, מחבר, תיקיית הספר ותיקייה.
LibraryState _turResults({
  Set<LibraryMatchFilter> filters = const {},
  List<String>? topics,
}) {
  final folder = panelCategory('טורי זהב');
  final library = panelLibrary([folder]);
  final tur = TextBook(title: 'טור', topics: 'הלכה, ראשונים');
  final einYitzchak = TextBook(title: 'עין יצחק', topics: 'שות, אחרונים');
  final prisha = TextBook(title: 'פרישה', topics: 'הלכה, אחרונים');
  return LibraryState(
    library: library,
    searchResults: [tur, einYitzchak, prisha],
    searchCategoryResults: [folder],
    searchMatchKinds: Map.identity()
      ..[tur] = BookMatchKind.title.bit | BookMatchKind.author.bit
      ..[einYitzchak] = BookMatchKind.author.bit
      ..[prisha] = BookMatchKind.folder.bit,
    selectedMatchFilters: filters,
    selectedTopics: topics,
    searchQuery: 'טור',
  );
}

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'הקלדה שאינה משנה את התוצאות אינה סורקת שוב את נושאי כל התוצאות (perf)',
    (tester) async {
      const resultCount = 1000;
      final results = [
        for (var i = 0; i < resultCount; i++)
          _CountingBook(title: 'ספר $i', topics: 'הלכה, אחרונים, מחבר $i'),
      ];
      final state = _results(results);
      final harness = await _pump(tester, state);
      expect(_topics(tester), ['הלכה', 'אחרונים']);

      _CountingBook.topicsReads = 0;
      for (final query in ['ספר א', 'ספר אב', 'ספר אבג']) {
        await harness.show(
          tester,
          state.copyWith(searchResults: results, searchQuery: query),
        );
      }
      // השורות הגלויות קוראות את הנושאים שלהן; סריקה של כל התוצאות בכל
      // בנייה הייתה מגיעה לפחות ל-3 × resultCount.
      expect(_CountingBook.topicsReads, lessThan(resultCount));
    },
  );

  testWidgets("צ'יפי הנושאים מתעדכנים כשמגיעות תוצאות חדשות", (tester) async {
    final harness = await _pump(
      tester,
      _results([
        TextBook(title: 'משנה ברורה', topics: 'הלכה, אחרונים'),
        TextBook(title: 'רמב"ן', topics: 'תנך, ראשונים'),
      ]),
    );
    expect(_topics(tester), ['תנך', 'הלכה', 'ראשונים', 'אחרונים']);

    await harness.show(
      tester,
      _results([
        TextBook(title: 'תניא', topics: 'חסידות, קבלה'),
      ], query: 'תניא'),
    );
    expect(_topics(tester), ['חסידות', 'קבלה']);
  });

  testWidgets('גאונים מופיעים לפני ראשונים ומסננים לפי שיוך הספר', (
    tester,
  ) async {
    final state = _results([
      TextBook(title: 'האמונות והדעות', topics: 'מחשבת ישראל, גאונים'),
      TextBook(title: 'רמב"ם', topics: 'ראשונים'),
      TextBook(title: 'דברי גאונים', topics: 'אחרונים'),
    ]);
    final harness = await _pump(tester, state);
    expect(_topics(tester), ['גאונים', 'ראשונים', 'אחרונים']);

    await tester.tap(
      find.descendant(of: _topicChips, matching: find.text('גאונים')),
    );
    await harness.settle(tester);
    expect(harness.stub.events.whereType<SelectTopics>(), [
      isA<SelectTopics>().having((e) => e.topics, 'topics', ['גאונים']),
    ]);

    await harness.show(
      tester,
      state.copyWith(
        searchResults: state.searchResults,
        selectedTopics: ['גאונים'],
      ),
    );
    expect(_topics(tester), ['גאונים', 'ראשונים', 'אחרונים']);
    expect(panelRowTitles(tester), ['האמונות והדעות']);
  });

  testWidgets('בלי נושאים שונים בתוצאות אין מה לסנן', (tester) async {
    await LibraryPanelHarness.pump(
      tester,
      state: _results([TextBook(title: 'ספר', topics: 'הלכה')]),
    );
    expect(_toggle, findsNothing);
    expect(find.text('תוצאה אחת'), findsOneWidget);
  });

  testWidgets("צ'יפי סוג ההתאמה מציגים רק סוגים שיש בתוצאות (#4232)", (
    tester,
  ) async {
    await _pump(tester, _turResults());
    expect(_kinds(tester), [
      LibraryMatchFilter.title,
      LibraryMatchFilter.author,
      LibraryMatchFilter.folder,
      LibraryMatchFilter.folders,
    ]);
    expect(find.text('מחבר (2)'), findsOneWidget);
    expect(_topicChips, findsOneWidget);
    expect(find.text('4 תוצאות'), findsOneWidget);
  });

  testWidgets('בחירת מחבר מסתירה ספרים אחרים ואת התיקיות', (tester) async {
    await _pump(tester, _turResults(filters: {LibraryMatchFilter.author}));
    expect(panelRowTitles(tester), ['טור', 'עין יצחק']);
  });

  testWidgets('בחירת תיקיות מציגה רק תיקיות', (tester) async {
    await _pump(tester, _turResults(filters: {LibraryMatchFilter.folders}));
    expect(panelRowTitles(tester), ['טורי זהב']);
  });

  testWidgets("הספירות לפי הנושא שנבחר, וצ'יפ שנבחר נשאר גם בלי תוצאות", (
    tester,
  ) async {
    await _pump(
      tester,
      _turResults(filters: {LibraryMatchFilter.folders}, topics: ['ראשונים']),
    );
    expect(find.text('מחבר (1)'), findsOneWidget);
    expect(find.text('תיקיות (0)'), findsOneWidget);
    expect(find.text('הסינון מסתיר את כל התוצאות'), findsOneWidget);
    // מספר הסינונים הפעילים נראה גם כשאזור הסינון סגור.
    expect(
      find.ancestor(of: _toggle, matching: find.byType(Badge)),
      findsOneWidget,
    );
    expect(find.text('2'), findsOneWidget);
  });

  for (final (name, seed, brightness) in [
    ('בהיר', AppSeedColors.blue, Brightness.light),
    ('כהה', AppSeedColors.blue, Brightness.dark),
    ('לבן', AppSeedColors.white, Brightness.light),
  ]) {
    testWidgets(
      'ברוחב 360 וטקסט מוגדל כל הצ\'יפים שלמים ונגישים, $name (#6893)',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _pump(
          tester,
          _turResults(),
          options: PanelOptions(
            query: 'טור',
            size: const Size(360, 760),
            textScale: 1.3,
            theme: panelTheme(seed: seed, brightness: brightness),
          ),
        );
        for (final group in [_kindChips, _topicChips]) {
          final rect = tester.getRect(group);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(360));
        }
        for (final label in ['שם הספר (1)', 'מחבר (2)', 'ראשונים', 'אחרונים']) {
          final text = find.text(label);
          expect(text, findsOneWidget, reason: label);
          expect(
            tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
            isFalse,
            reason: label,
          );
          final data = tester.getSemantics(text).getSemanticsData();
          expect(data.flagsCollection.isButton, isTrue, reason: label);
          expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
        }
        semantics.dispose();
      },
    );
  }
}
