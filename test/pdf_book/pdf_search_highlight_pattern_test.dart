import 'dart:async';
import 'package:otzaria/search/models/search_engine_types.dart';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/utils/proximity_highlight_pattern.dart';
import 'package:otzaria/pdf_book/view/pdf_search_screen.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/tabs/models/reading_tab_search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:pdfrx/pdfrx.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockPdfBookBloc extends MockBloc<PdfBookEvent, PdfBookState>
    implements PdfBookBloc {}

class _FakeDocument extends Fake implements PdfDocument {
  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();
}

/// קונטרולר "מוכן" בלי PdfViewer אמיתי — [PdfTextSearchSession] דורש מסמך חי
/// בבנייה, ו-useDocument מוחזר null כדי שהחיפוש לא יגע ב-pdfium.
class _FakeReadyController extends PdfViewerController {
  _FakeReadyController({this.viewerPage, this.canReveal = false});

  /// העמוד שהצפיין מציג; null — כמו קונטרולר שאינו מחובר לצפיין.
  int? viewerPage;
  final bool canReveal;
  Completer<void>? revealGate;
  int reveals = 0;
  int? _plannedPage;

  @override
  bool get isReady => true;

  // קונטרולר אמיתי מוכן תמיד מחזיר עמוד; זה אינו מחובר לצפיין.
  @override
  int? get pageNumber => viewerPage;

  @override
  PdfDocument get document => _FakeDocument();

  @override
  void invalidate({bool relayout = true}) {}

  @override
  PdfPageLayout get layout => PdfPageLayout(
    pageLayouts: canReveal
        ? [for (var i = 0; i < 12; i++) Rect.fromLTWH(0, i * 100, 100, 100)]
        : const [],
    documentSize: const Size(100, 1200),
  );

  @override
  Size get viewSize => const Size(100, 100);
  @override
  Matrix4 get value => Matrix4.identity();
  @override
  Matrix4 calcMatrixFor(Offset position, {double? zoom, Size? viewSize}) {
    _plannedPage = (position.dy / 100).floor() + 1;
    return Matrix4.identity();
  }

  @override
  Future<void> goTo(
    Matrix4? destination, {
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    reveals++;
    viewerPage = _plannedPage;
    await revealGate?.future;
  }

  // the search view puts the opened page back on top after centering a
  // match (pdf_search_screen.dart _goToMatchOnPage); a real controller needs
  // a mounted viewer for it; here it is counted, the page left as it is
  int pageResets = 0;

  @override
  Future<void> goToPage({
    required int pageNumber,
    PdfPageAnchor? anchor,
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    pageResets++;
  }

  @override
  FutureOr<T?> useDocument<T>(
    FutureOr<T> Function(PdfDocument document) task, {
    bool ensureLoaded = true,
    Completer<dynamic>? cancelLoading,
  }) => null;
}

/// מתעד את התבניות שנשלחו לסריקה ומחזיר התאמות שהטסט קובע, במקום לסרוק
/// מסמך אמיתי.
class _RecordingTextSearcher extends PdfTextSearchSession {
  _RecordingTextSearcher(super.controller, this.pageFullText);

  final String pageFullText;
  final List<Pattern> searches = [];
  final calls = <({bool searchImmediately, bool goToFirstMatch})>[];
  List<PdfTextSearchResult> fakeMatches = const [];
  double? progress = 1;
  Object? failure;
  final requestedPages = <int>[];
  Completer<PdfPageText?>? textGate;

  @override
  List<PdfTextSearchResult> get matches => fakeMatches;

  @override
  bool get isSearching => scanning;

  @override
  double? get searchProgress => progress;

  @override
  Object? get searchError => failure;

  /// הסריקה עדיין רצה; הטסט מסיים אותה ב-[finishPageScan].
  bool scanning = false;

  void finishPageScan(List<(int, int)> ranges) {
    setPageMatches(ranges);
    scanning = false;
    notifyListeners();
  }

  @override
  void startTextSearch(
    Pattern pattern, {
    bool caseInsensitive = true,
    bool goToFirstMatch = true,
    bool searchImmediately = false,
    int? startPageNumber,
    int? maxResults,
  }) {
    searches.add(pattern);
    calls.add((
      searchImmediately: searchImmediately,
      goToFirstMatch: goToFirstMatch,
    ));
    if (startPageNumber != null) startPages.add(startPageNumber);
  }

  /// העמודים שהסריקה הוקדמה אליהם.
  final startPages = <int>[];

  @override
  Pattern? get pattern => searches.lastOrNull;

  @override
  Future<PdfPageText?> loadText({required int pageNumber}) async {
    requestedPages.add(pageNumber);
    if (textGate != null) return textGate!.future;
    return PdfPageText(
      pageNumber: pageNumber,
      fullText: pageFullText,
      charRects: const [],
      fragments: const [],
    );
  }

  @override
  void stopTextSearch() {
    scanning = false;
    notifyListeners();
  }

  /// התאמה אחת בעמוד, כדי לדמות סריקה שהצליחה.
  void setSingleMatch() => setPageMatches(const [(0, 1)]);

  /// ההתאמות שהסריקה מצאה, כטווחים ב-[pageFullText] של כל עמוד.
  void setPageMatches(List<(int, int)> ranges) {
    final pageText = PdfPageText(
      pageNumber: 1,
      fullText: pageFullText,
      charRects: List.filled(pageFullText.length, const PdfRect(0, 1, 1, 0)),
      fragments: const [],
    );
    fakeMatches = [
      for (final (start, end) in ranges)
        PdfTextSearchResult.fromRange(
          PdfPageTextRange(pageText: pageText, start: start, end: end),
        ),
    ];
    pageScanned = true;
  }

  /// false — העמוד טרם נסרק.
  bool pageScanned = false;
  final navigatedTo = <int>[];
  final navigationGates = <Completer<void>>[];

  @override
  ({int start, int end})? getMatchesRangeForPage(int pageNumber) =>
      pageScanned ? (start: 0, end: fakeMatches.length) : null;

  @override
  Future<int> goToMatchOfIndex(int index) async {
    final call = navigatedTo.length;
    navigatedTo.add(index);
    if (call < navigationGates.length) await navigationGates[call].future;
    return index;
  }

  @override
  Future<int> goToNextMatch() =>
      goToMatchOfIndex(navigatedTo.isEmpty ? 0 : navigatedTo.last + 1);

  /// התבניות שנשלחו לסריקה, בלי איפוסי השדה הריק.
  List<RegExp> get searchedPatterns => [
    for (final pattern in searches)
      if (pattern is RegExp) pattern,
  ];

  /// תבניות ההדגשה של מסלול המנוע, בלי איפוסי השדה הריק.
  List<Pattern> get highlightPatterns => [
    for (final pattern in searches)
      if (pattern is! String) pattern,
  ];
}

bool _hasMatch(Pattern pattern, String text) =>
    pattern.allMatches(text).isNotEmpty;

/// התאמה שסופרת כמה פעמים חושבה שורת ההקשר שלה.
class _CountingMatch extends Fake implements PdfTextSearchResult {
  _CountingMatch(this.pageNumber, this.line);

  @override
  final int pageNumber;
  final String line;
  int contextReads = 0;

  @override
  String get contextText {
    contextReads++;
    return line;
  }

  @override
  int get contextStart => 0;
  @override
  int get start => 0;
  @override
  int get end => 4;
  @override
  int get pageTextLength => line.length;
}

class _CountingSpanMatch extends Fake implements PdfTextSearchResult {
  _CountingSpanMatch(this._text);

  final String _text;
  int reads = 0;

  @override
  String get text {
    reads++;
    return _text;
  }
}

/// שכבת טקסט של PDF סרוק בלי אף אות עברית — פיסוק וספרות בלבד.
final String _scannedOnlyPageText = List.generate(
  120,
  (i) => '.,;:${i % 10}"\'()[]-',
).join(' ');

PdfBookLoaded _loadedState() => PdfBookLoaded(
  book: PdfBook(title: 'ספר בדיקה', path: '/nonexistent/test.pdf'),
  currentPageNumber: 3,
  totalPages: 12,
  isLoading: false,
);

Future<_RecordingTextSearcher> _pumpSearchView(
  WidgetTester tester, {
  required String pageFullText,
  String initialQuery = '',
  SearchMode initialSearchMode = SearchMode.exact,
  InBookSearchOrigin initialSearchOrigin = InBookSearchOrigin.inBook,
  SearchRepository searchRepository = const SearchRepository(),
  int? viewerPage,
  _FakeReadyController? controller,
  int statePage = 3,
  ValueNotifier<ReadingTabSearchState?>? incoming,
  VoidCallback? onSearchResultNavigated,
  int? Function()? takeCenterMatchPage,
  ValueChanged<int>? onNavigationStarted,
  List<(int, int)>? pageMatches,
}) async {
  final settingsBloc = _MockSettingsBloc();
  whenListen(
    settingsBloc,
    const Stream<SettingsState>.empty(),
    initialState: SettingsState.initial(),
  );
  final pdfBookBloc = _MockPdfBookBloc();
  whenListen(
    pdfBookBloc,
    const Stream<PdfBookState>.empty(),
    initialState: _loadedState().copyWith(currentPageNumber: statePage),
  );
  final searchController = TextEditingController(text: initialQuery);
  final focusNode = FocusNode();
  final textSearcher = _RecordingTextSearcher(
    controller ?? _FakeReadyController(viewerPage: viewerPage),
    pageFullText,
  );
  if (pageMatches != null) textSearcher.setPageMatches(pageMatches);
  addTearDown(settingsBloc.close);
  addTearDown(pdfBookBloc.close);
  addTearDown(searchController.dispose);
  addTearDown(focusNode.dispose);
  addTearDown(textSearcher.dispose);

  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<PdfBookBloc>.value(value: pdfBookBloc),
        ],
        child: Scaffold(
          body: PdfBookSearchView(
            textSearcher: textSearcher,
            searchController: searchController,
            focusNode: focusNode,
            pdfFilePath: '/nonexistent/test.pdf',
            bookTitle: 'ספר בדיקה',
            bookTopics: 'תנך',
            initialSearchMode: initialSearchMode,
            initialSearchOrigin: initialSearchOrigin,
            initialSearchDistance: 2,
            searchRepository: searchRepository,
            takeCenterMatchPage: takeCenterMatchPage,
            onNavigationStarted: onNavigationStarted,
            onSearchResultNavigated: onSearchResultNavigated,
            incomingSearchConfiguration: incoming,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return textSearcher;
}

/// מקלידה שאילתה ומריצה את החיפוש הראשון (מעבר ל-debounce של השדה).
Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(EditableText).first, query);
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump();
}

/// מדמה סיום סריקה: ה-listener של pdfrx מודיע עם התוצאות שנצברו.
Future<void> _finishScan(WidgetTester tester, _RecordingTextSearcher s) async {
  s.notifyListeners();
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

/// מנוע שמחזיר תוצאה אחת בעמוד 5, עם ההדגשות שהמנוע מסמן.
class _OneResultRepository extends _PageResultsRepository {
  _OneResultRepository()
    : super(const [
        '<font>ממון</font> שאין <font>לו</font> <font>תובעין</font>',
      ]);
}

/// מנוע שמחזיר את [snippets] כתוצאות בעמוד 5, בסדר הזה.
class _PageResultsRepository extends SearchRepository {
  const _PageResultsRepository(this.snippets);

  final List<String> snippets;

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async => [
    for (var i = 0; i < snippets.length; i++)
      SearchResult(
        id: BigInt.from(i),
        title: 'ספר בדיקה',
        reference: 'עמוד 5 $i',
        text: snippets[i],
        segment: BigInt.from(4),
        isPdf: true,
        filePath: '/nonexistent/test.pdf',
        mergedCount: 1,
        merged: const [],
        textStatus: TextStatus.ok,
        continuesToNextLine: false,
      ),
  ];
}

/// מריצה את העבודה האסינכרונית בלי לקדם את השעון המדומה.
Future<void> _settleWithoutTime(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

/// מייצר מונחים עבריים ייחודיים (ללא אותיות סופיות, למניעת נרמול-שקילות).
String _term(int i) {
  const letters = 'אבגדהוזחטיכלמנסעפצקרשת';
  return 'קדם${letters[i % 22]}${letters[i ~/ 22]}';
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engineReady = await tryInitSearchEngine();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final query in ['שלום', '/שלום/']) {
    testWidgets(
      'replacing the PDF searcher restarts $query with the same semantics',
      (tester) async {
        final first = await _pumpSearchView(
          tester,
          pageFullText: 'שלום',
          initialQuery: query,
        );
        expect(first.searches, hasLength(1));
        final view = tester.state(find.byType(PdfBookSearchView));
        for (var i = 0; i < 2; i++) {
          final next = await _pumpSearchView(
            tester,
            pageFullText: 'שלום',
            initialQuery: query,
          );
          await tester.pump();
          expect(tester.state(find.byType(PdfBookSearchView)), same(view));
          expect(next.searches, hasLength(1));
          expect(next.searches.single, isA<RegExp>());
          expect(next.searches.single.allMatches('שָׁלוֹם'), isNotEmpty);
          expect(next.calls.single.searchImmediately, isTrue);
          expect(next.calls.single.goToFirstMatch, isFalse);
          expect(next.navigatedTo, isEmpty);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  group('buildAdvancedHighlightPattern - תבנית הדגשה על דפי PDF', () {
    test('תוצאות בלי תגי הדגשה מחזירות null', () {
      expect(
        PdfBookSearchView.buildAdvancedHighlightPattern([
          'טקסט בלי הדגשות',
          '<b>כותרת</b> עוד טקסט',
        ]),
        isNull,
      );
    });

    test('רשימת תוצאות ריקה מחזירה null', () {
      expect(
        PdfBookSearchView.buildAdvancedHighlightPattern(const []),
        isNull,
      );
    });

    group('עם המנוע', () {
      test('התבנית מתאימה למונח שהמנוע סימן, לא לשאילתה', () {
        // חיפוש fuzzy של "שבת" שמצא "שבתות" — על העמוד מודגש "שבתות".
        final pattern = PdfBookSearchView.buildAdvancedHighlightPattern([
          'ושמרו <font color="red">שבתות</font> הרבה',
        ])!;

        expect(_hasMatch(pattern, 'בזכות שבתות שנשמרו'), isTrue);
        expect(_hasMatch(pattern, 'טקסט אחר לגמרי'), isFalse);
      });

      test('מונחים מכמה תוצאות מאוחדים לתבנית אחת', () {
        final pattern = PdfBookSearchView.buildAdvancedHighlightPattern([
          'א <font>שבת</font> ב',
          'ג <mark>שבתות</mark> ד',
        ])!;

        expect(_hasMatch(pattern, 'שבת קודש'), isTrue);
        expect(_hasMatch(pattern, 'שתי שבתות'), isTrue);
      });

      test('התבנית סובלנית לניקוד בשכבת הטקסט של ה-PDF', () {
        final pattern = PdfBookSearchView.buildAdvancedHighlightPattern([
          '<font>פרעה</font>',
        ])!;

        expect(_hasMatch(pattern, 'וַיֹּאמֶר פַּרְעֹה'), isTrue);
      });

      test('מכבדת גבולות מילה — לא מדגישה חלק ממילה אחרת', () {
        final pattern = PdfBookSearchView.buildAdvancedHighlightPattern([
          '<font>אמר</font>',
        ])!;

        expect(_hasMatch(pattern, 'נאמרו דברים'), isFalse);
        expect(_hasMatch(pattern, 'אמר רבא'), isTrue);
      });

      test('מונח שחוזר בכמה תוצאות נכלל פעם אחת', () {
        final single = PdfBookSearchView.buildAdvancedHighlightPattern([
          '<font>ברא</font>',
        ])!;
        final duplicated = PdfBookSearchView.buildAdvancedHighlightPattern([
          '<font>ברא</font>',
          'שוב <font>ברא</font> עולם',
        ])!;

        expect(
          (duplicated as RegExp).pattern,
          (single as RegExp).pattern,
        );
      });

      test('נאכפת תקרת מונחים — מונחים מעבר לתקרה לא נכללים', () {
        final htmls = List.generate(
          60,
          (i) => 'לפני <font>${_term(i)}</font> אחרי',
        );
        final pattern = PdfBookSearchView.buildAdvancedHighlightPattern(htmls)!;

        expect(_hasMatch(pattern, _term(0)), isTrue);
        expect(_hasMatch(pattern, _term(49)), isTrue);
        expect(_hasMatch(pattern, _term(59)), isFalse);
      });

      group('חיפוש במרווח מדגיש את רצף ההתאמה בלבד (#3690)', () {
        const query = 'ממון לו תובעין';
        const html =
            '<font>ממון</font> שאין <font>לו</font> <font>תובעין</font>';
        const page = 'לו כאן ממון שאין לו תובעין ושוב תובעין';

        Pattern build({bool anyOrder = false, String snippet = html}) =>
            PdfBookSearchView.buildAdvancedHighlightPattern(
              [snippet],
              query: query,
              settings: InBookSearchSettings(
                searchMode: SearchMode.advanced,
                distance: 2,
                matchPolicy: SearchMatchPolicy(anyOrder: anyOrder),
              ).forQuery(query),
            )!;

        test('כל התוצאות מודגשות, גם מעבר ל-50', () {
          final fillers = List.generate(60, _term);
          final pattern = PdfBookSearchView.buildAdvancedHighlightPattern(
            [
              for (final filler in fillers)
                '<font>ממון</font> $filler <font>לו</font> <font>תובעין</font>',
            ],
            query: query,
            settings: const InBookSearchSettings(
              searchMode: SearchMode.advanced,
              distance: 2,
            ).forQuery(query),
          )!;
          final pageText = [
            for (final filler in fillers) 'ממון $filler לו תובעין',
          ].join(' ועוד ');

          expect(pattern.allMatches(pageText), hasLength(60));
        });

        test('אותה שאילתה ואותן הגדרות — אותה תבנית בעיני pdfrx', () {
          final first = build();
          final second = build();

          expect(first, isA<ProximityHighlightPattern>());
          expect(identical(first, second), isFalse);
          expect(first == second, isTrue);
          expect(first.hashCode, second.hashCode);
          expect(first == build(anyOrder: true), isFalse);
        });

        test('התאמה אחת שמכסה את הרצף, בלי המילים הבודדות', () {
          final pattern = build();
          final matches = pattern.allMatches(page).toList();

          expect(matches, hasLength(1));
          expect(matches.single.group(0), 'ממון שאין לו תובעין');
          expect(_hasMatch(pattern, 'לו'), isFalse);
          expect(_hasMatch(pattern, 'תובעין'), isFalse);
        });

        test('הרצף נמצא גם כשבשכבת הטקסט יש ירידת שורה בין המילים', () {
          final pattern = build();

          expect(_hasMatch(pattern, 'ממון שאין\nלו  תובעין'), isTrue);
        });

        test('סדר הפוך מודגש כרצף רק כשבחרו "בכל סדר"', () {
          const reversedHtml =
              '<font>תובעין</font> <font>לו</font> שאין <font>ממון</font>';
          const reversedPage = 'כאן תובעין לו שאין ממון כאן';
          bool coversSpan(Pattern pattern) => pattern
              .allMatches(reversedPage)
              .any((m) => m.group(0) == 'תובעין לו שאין ממון');

          expect(
            coversSpan(build(anyOrder: true, snippet: reversedHtml)),
            isTrue,
          );
          expect(coversSpan(build(snippet: reversedHtml)), isFalse);
        });

        test('קטע בלי התאמה לשאילתה נשאר במונחים שהמנוע סימן', () {
          final pattern = build(snippet: 'א <font>שבתות</font> ב');

          expect(_hasMatch(pattern, 'שתי שבתות'), isTrue);
        });
      });
    }, skip: engineReady ? false : searchEngineSkipReason);
  });

  group('מירכוז ההתאמה בפתיחה מתוצאת חיפוש כללי', () {
    Future<_RecordingTextSearcher> open(
      WidgetTester tester, {
      int? viewerPage,
      int? Function()? takeCenterMatchPage,
    }) async {
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'ממון שאין לו תובעין',
        initialQuery: 'ממון לו תובעין',
        initialSearchMode: SearchMode.advanced,
        searchRepository: _OneResultRepository(),
        viewerPage: viewerPage,
        takeCenterMatchPage: takeCenterMatchPage,
        initialSearchOrigin: takeCenterMatchPage == null
            ? InBookSearchOrigin.inBook
            : InBookSearchOrigin.globalResult,
        pageMatches: const [(0, 4)],
      );
      await _settleWithoutTime(tester);
      return searcher;
    }

    testWidgets('הקורא בעמוד הפתיחה — ההתאמה שם ממורכזת', (tester) async {
      final searcher = await open(tester, takeCenterMatchPage: () => 3);

      expect(searcher.navigatedTo, [0]);
    });

    testWidgets(
      'חלונית שנבנתה אחרי טעינה בעמוד אחר אינה מחליפה את יעד התוצאה',
      (
        tester,
      ) async {
        final searcher = await _pumpSearchView(
          tester,
          pageFullText: 'ממון שאין לו תובעין',
          initialQuery: 'ממון לו תובעין',
          initialSearchMode: SearchMode.advanced,
          initialSearchOrigin: InBookSearchOrigin.globalResult,
          searchRepository: _OneResultRepository(),
          viewerPage: 7,
          statePage: 7,
          takeCenterMatchPage: () => 3,
          pageMatches: const [(0, 4)],
        );
        await _settleWithoutTime(tester);
        expect(searcher.navigatedTo, isEmpty);
      },
    );

    testWidgets('תוצאה נכנסת לחלונית קיימת צורכת את עמוד המירכוז החדש', (
      tester,
    ) async {
      int? target;
      final incoming = ValueNotifier<ReadingTabSearchState?>(null);
      addTearDown(incoming.dispose);
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'ממון שאין לו תובעין',
        initialQuery: 'שאילתה קודמת',
        initialSearchMode: SearchMode.advanced,
        searchRepository: _OneResultRepository(),
        pageMatches: const [(0, 4)],
        incoming: incoming,
        takeCenterMatchPage: () {
          final page = target;
          target = null;
          return page;
        },
      );
      await _settleWithoutTime(tester);
      expect(searcher.navigatedTo, isEmpty);
      target = 3;
      incoming.value = const ReadingTabSearchState(
        searchText: 'ממון לו תובעין',
        searchMode: SearchMode.advanced,
        searchOrigin: InBookSearchOrigin.globalResult,
        searchDistance: 2,
      );
      await _settleWithoutTime(tester);
      expect(searcher.navigatedTo, [0]);
      expect(target, isNull);
    });

    testWidgets('הקורא גלל מעמוד הפתיחה — לא נחטף בחזרה', (tester) async {
      final searcher = await open(
        tester,
        viewerPage: 7,
        takeCenterMatchPage: () => 3,
      );

      expect(searcher.navigatedTo, isEmpty);
    });

    testWidgets('טאב ששוחזר עם שאילתה — נשאר במיקום ששוחזר', (tester) async {
      final searcher = await open(tester);

      expect(searcher.navigatedTo, isEmpty);
    });
  }, skip: engineReady ? false : searchEngineSkipReason);

  group('הדגשת מסלול המנוע על העמוד', () {
    testWidgets('ההדגשה נשלחת מיד', (tester) async {
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'ממון שאין לו תובעין',
        initialQuery: 'ממון לו תובעין',
        initialSearchMode: SearchMode.advanced,
        searchRepository: _OneResultRepository(),
      );
      await _settleWithoutTime(tester);

      expect(searcher.highlightPatterns, hasLength(1));
      expect(searcher.calls.last.searchImmediately, isTrue);
    });

    testWidgets('לחיצה על תוצאה עוברת להתאמה שהטקסט שלה הוא הרצף שלה', (
      tester,
    ) async {
      const page = 'ממון שאין לו תובעין והיה ממון לו תובעין';
      const near = 'ממון לו תובעין';
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: page,
        initialQuery: near,
        initialSearchMode: SearchMode.advanced,
        // התוצאה הראשונה היא הרצף שמופיע שני בעמוד.
        searchRepository: const _PageResultsRepository([
          'והיה <font>ממון</font> <font>לו</font> <font>תובעין</font>',
          '<font>ממון</font> שאין <font>לו</font> <font>תובעין</font>',
        ]),
        pageMatches: [
          (0, 'ממון שאין לו תובעין'.length),
          (page.lastIndexOf(near), page.length),
        ],
      );
      await _settleWithoutTime(tester);

      await tester.tap(find.byType(SearchResultTile).first);
      await _settleWithoutTime(tester);
      expect(searcher.navigatedTo, [1]);

      await tester.tap(find.byType(SearchResultTile).last);
      await _settleWithoutTime(tester);
      expect(searcher.navigatedTo, [1, 0]);
    });

    testWidgets('בחירות חוזרות שומרות על סדר רצפים זהים בעמוד', (tester) async {
      const query = 'ממון לו תובעין';
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'ממון שאין לו תובעין $query $query',
        initialQuery: query,
        initialSearchMode: SearchMode.advanced,
        searchRepository: const _PageResultsRepository([
          'תחילה <font>ממון</font> <font>לו</font> <font>תובעין</font>',
          'שנית <font>ממון</font> <font>לו</font> <font>תובעין</font>',
        ]),
      );
      final matches = [
        _CountingSpanMatch('ממון שאין לו תובעין'),
        _CountingSpanMatch('מָמוֹן לו תובעין'),
        _CountingSpanMatch('ממון לו תובעין'),
      ];
      searcher.fakeMatches = matches;
      searcher.pageScanned = true;
      await _settleWithoutTime(tester);

      final tiles = find.byType(SearchResultTile);
      for (final tile in [tiles.last, tiles.first, tiles.last]) {
        await tester.tap(tile);
        await _settleWithoutTime(tester);
      }

      expect(searcher.navigatedTo, [2, 1, 2]);
      expect(matches.map((match) => match.reads), [1, 1, 1]);
    });

    group('לחיצה שממתינה לסריקת העמוד', () {
      const page = 'ממון שאין לו תובעין והיה ממון לו תובעין';
      const near = 'ממון לו תובעין';
      final ranges = [
        (0, 'ממון שאין לו תובעין'.length),
        (page.lastIndexOf(near), page.length),
      ];

      Future<_RecordingTextSearcher> pump(
        WidgetTester tester, {
        ValueChanged<int>? onNavigationStarted,
      }) async {
        final searcher = await _pumpSearchView(
          tester,
          pageFullText: page,
          initialQuery: near,
          initialSearchMode: SearchMode.advanced,
          searchRepository: const _PageResultsRepository([
            'והיה <font>ממון</font> <font>לו</font> <font>תובעין</font>',
            '<font>ממון</font> שאין <font>לו</font> <font>תובעין</font>',
          ]),
          onNavigationStarted: onNavigationStarted,
        );
        searcher.scanning = true;
        await _settleWithoutTime(tester);
        return searcher;
      }

      for (final empty in [false, true]) {
        testWidgets(
          'קפיצה לעמוד לפני הסריקה ומירכוז בלי היסטוריה כפולה (empty=$empty)',
          (tester) async {
            final controller = _FakeReadyController(
              viewerPage: 3,
              canReveal: true,
            );
            final jumps = <int>[];
            final searcher = await _pumpSearchView(
              tester,
              pageFullText: page,
              initialQuery: near,
              initialSearchMode: SearchMode.advanced,
              searchRepository: _OneResultRepository(),
              controller: controller,
              onNavigationStarted: jumps.add,
            );
            searcher.scanning = true;
            await _settleWithoutTime(tester);
            await tester.tap(find.byType(SearchResultTile).first);
            await _settleWithoutTime(tester);
            expect(controller.reveals, 1);
            expect(controller.viewerPage, 5);
            expect(searcher.navigatedTo, isEmpty);
            searcher.finishPageScan(empty ? const [] : ranges);
            await _settleWithoutTime(tester);
            expect(controller.reveals, 1);
            expect(jumps, [5]);
            expect(searcher.navigatedTo, empty ? isEmpty : [0]);
          },
        );
      }

      testWidgets('קפיצה לעמוד שטרם נסרק מקדימה את הסריקה אליו', (
        tester,
      ) async {
        final controller = _FakeReadyController(viewerPage: 3, canReveal: true);
        final searcher = await _pumpSearchView(
          tester,
          pageFullText: page,
          initialQuery: near,
          initialSearchMode: SearchMode.advanced,
          searchRepository: _OneResultRepository(),
          controller: controller,
        );
        searcher.scanning = true;
        await _settleWithoutTime(tester);
        final highlight = searcher.searches.last;
        await tester.tap(find.byType(SearchResultTile).first);
        await _settleWithoutTime(tester);
        expect(searcher.startPages, [5]);
        expect(searcher.searches.last, same(highlight));
        searcher.finishPageScan(ranges);
        await _settleWithoutTime(tester);
        expect(searcher.navigatedTo, [0]);
      });

      testWidgets('סריקה שמסתיימת בזמן אנימציית הקפיצה אינה משאירה המתנה', (
        tester,
      ) async {
        final controller = _FakeReadyController(viewerPage: 3, canReveal: true)
          ..revealGate = Completer<void>();
        final searcher = await _pumpSearchView(
          tester,
          pageFullText: page,
          initialQuery: near,
          initialSearchMode: SearchMode.advanced,
          searchRepository: _OneResultRepository(),
          controller: controller,
        );
        searcher.scanning = true;
        await _settleWithoutTime(tester);
        await tester.tap(find.byType(SearchResultTile).first);
        await _settleWithoutTime(tester);
        searcher.finishPageScan(ranges);
        await _settleWithoutTime(tester);
        controller.revealGate!.complete();
        await _settleWithoutTime(tester);
        expect(searcher.navigatedTo, [0]);
        expect(controller.reveals, 1);
      });

      testWidgets('גלילה אחרי הקפיצה אינה מחזירה קורא כשהסריקה מסתיימת', (
        tester,
      ) async {
        final controller = _FakeReadyController(viewerPage: 3, canReveal: true);
        var callbacks = 0;
        final searcher = await _pumpSearchView(
          tester,
          pageFullText: page,
          initialQuery: near,
          initialSearchMode: SearchMode.advanced,
          searchRepository: _OneResultRepository(),
          controller: controller,
          onSearchResultNavigated: () => callbacks++,
        );
        searcher.scanning = true;
        await _settleWithoutTime(tester);
        await tester.tap(find.byType(SearchResultTile).first);
        await _settleWithoutTime(tester);
        controller.viewerPage = 7;
        searcher.finishPageScan(ranges);
        await _settleWithoutTime(tester);
        expect(searcher.navigatedTo, isEmpty);
        expect(controller.reveals, 1);
        expect(callbacks, 0);
      });

      testWidgets('שתי לחיצות מהירות — רק האחרונה מנווטת', (tester) async {
        final jumps = <int>[];
        final searcher = await pump(tester, onNavigationStarted: jumps.add);

        await tester.tap(find.byType(SearchResultTile).first);
        await _settleWithoutTime(tester);
        await tester.tap(find.byType(SearchResultTile).last);
        await _settleWithoutTime(tester);
        searcher.finishPageScan(ranges);
        await _settleWithoutTime(tester);

        expect(searcher.navigatedTo, [0]);
        // רק מעבר שקרה נרשם כמיקום לחזרה אליו.
        expect(jumps, [5]);
      });

      testWidgets('שאילתה חדשה בזמן ההמתנה — הלחיצה הישנה לא מנווטת', (
        tester,
      ) async {
        final searcher = await pump(tester);

        await tester.tap(find.byType(SearchResultTile).first);
        await _settleWithoutTime(tester);
        await _search(tester, 'ממון תובעין');
        await _settleWithoutTime(tester);
        searcher.finishPageScan(ranges);
        await _settleWithoutTime(tester);

        expect(searcher.navigatedTo, isEmpty);
      });
    });
  }, skip: engineReady ? false : searchEngineSkipReason);

  for (final mode in [SearchMode.exact, SearchMode.advanced]) {
    testWidgets('query חדשה בזמן ניווט אינה מפעילה callback ישן ($mode)', (
      tester,
    ) async {
      var callbacks = 0;
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'ממון שאין לו תובעין',
        initialQuery: mode == SearchMode.exact ? 'ממון' : 'ממון לו תובעין',
        initialSearchMode: mode,
        searchRepository: _OneResultRepository(),
        pageMatches: const [(0, 4)],
        onSearchResultNavigated: () => callbacks++,
      );
      await _finishScan(tester, searcher);
      final gate = Completer<void>();
      searcher.navigationGates.add(gate);
      await tester.tap(find.byType(SearchResultTile).first);
      await _settleWithoutTime(tester);
      await _search(tester, 'שאילתה');
      gate.complete();
      await _settleWithoutTime(tester);
      expect(callbacks, 0);
    });
  }

  for (final navigation in ['click', 'toolbar', 'external']) {
    testWidgets(
      'פעולות ניווט שהסתיימו הפוך מפעילות רק callback אחרון (via=$navigation)',
      (
        tester,
      ) async {
        var callbacks = 0;
        final searcher = await _pumpSearchView(
          tester,
          pageFullText: 'שלום שלום',
          initialQuery: 'שלום',
          onSearchResultNavigated: () => callbacks++,
        );
        searcher.fakeMatches = [
          _CountingMatch(1, 'שלום ראשון'),
          _CountingMatch(1, 'שלום שני'),
        ];
        searcher.pageScanned = true;
        await _finishScan(tester, searcher);
        final first = Completer<void>();
        final second = Completer<void>();
        searcher.navigationGates.addAll([first, second]);
        await tester.tap(find.byType(SearchResultTile).first);
        await _settleWithoutTime(tester);
        if (navigation == 'external') {
          tester
              .state<PdfBookSearchViewState>(find.byType(PdfBookSearchView))
              .navigateSearchMatch(forward: true);
        } else {
          await tester.tap(
            navigation == 'toolbar'
                ? find.byTooltip('התוצאה הבאה')
                : find.byType(SearchResultTile).last,
          );
        }
        await _settleWithoutTime(tester);
        second.complete();
        await _settleWithoutTime(tester);
        expect(callbacks, navigation == 'click' ? 1 : 0);
        first.complete();
        await _settleWithoutTime(tester);
        expect(callbacks, navigation == 'click' ? 1 : 0);
      },
    );
  }

  testWidgets('קיצור חיצוני בלי התאמות אינו מנווט לאינדקס מחוץ לטווח', (
    tester,
  ) async {
    final searcher = await _pumpSearchView(
      tester,
      pageFullText: 'שלום',
      initialQuery: 'שלום',
    );
    await _finishScan(tester, searcher);
    final state = tester.state<PdfBookSearchViewState>(
      find.byType(PdfBookSearchView),
    );
    state.navigateSearchMatch(forward: true);
    state.navigateSearchMatch(forward: false);
    await _settleWithoutTime(tester);
    expect(searcher.navigatedTo, isEmpty);
  });

  group('buildSimpleSearchPattern - סדר השאילתה מול מסלול הנסיגה ההפוך', () {
    test('שאילתה ריקה מחזירה null בשני הסדרים', () {
      expect(PdfBookSearchView.buildSimpleSearchPattern('   '), isNull);
      expect(
        PdfBookSearchView.buildSimpleSearchPattern('   ', reversed: true),
        isNull,
      );
    });

    group('עם המנוע', () {
      test('סדר השאילתה זהה לתבנית הליטרלית הרגילה', () {
        expect(
          PdfBookSearchView.buildSimpleSearchPattern('תנו רבנן')!.source,
          buildLiteralPattern('תנו רבנן')!.source,
        );
      });

      test('תבנית סדר השאילתה אינה מתאימה לסדר ההפוך', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          'תנו רבנן',
        )!.regExp;

        expect(pattern.hasMatch('תנו רבנן שלושה'), isTrue);
        // הרעש שהוסר: איחוד גורף היה מחזיר כאן התאמה.
        expect(pattern.hasMatch('שלושה רבנן תנו'), isFalse);
      });

      test('תבנית הנסיגה מתאימה לסדר ההפוך בלבד', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          'תנו רבנן',
          reversed: true,
        )!.regExp;

        expect(pattern.hasMatch('שלושה רבנן תנו'), isTrue);
        expect(pattern.hasMatch('תנו רבנן שלושה'), isFalse);
        expect(pattern.hasMatch('רבנן לו תנו'), isFalse);
      });

      test('שלוש מילים — רק הסדר המלא ההפוך, לא תמורות אחרות', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          'אמר רבא אביי',
          reversed: true,
        )!.regExp;

        expect(pattern.hasMatch('אביי רבא אמר'), isTrue);
        expect(pattern.hasMatch('רבא אמר אביי'), isFalse);
        expect(pattern.hasMatch('אמר אביי רבא'), isFalse);
      });

      test('מילה אחת — אין מה להפוך', () {
        expect(
          PdfBookSearchView.buildSimpleSearchPattern('רבנן')!.source,
          buildLiteralPattern('רבנן')!.source,
        );
        expect(
          PdfBookSearchView.buildSimpleSearchPattern('רבנן', reversed: true),
          isNull,
        );
      });

      test('שאילתה סימטרית — אין נסיגה', () {
        expect(
          PdfBookSearchView.buildSimpleSearchPattern(
            'אמר רבא אמר',
            reversed: true,
          ),
          isNull,
        );
      });

      test('מילה כפולה בשאילתה — ההיפוך נשאר נכון', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          'אמר אמר רבא',
          reversed: true,
        )!.regExp;

        expect(pattern.hasMatch('רבא אמר אמר'), isTrue);
        expect(pattern.hasMatch('אמר אמר רבא'), isFalse);
      });

      test('בסדר ההפוך רווח בקצה אינו משנה — הקצוות שלו פנימיים', () {
        expect(
          PdfBookSearchView.buildSimpleSearchPattern(
            ' תנו רבנן ',
            wholeWord: false,
            reversed: true,
          )!.source,
          PdfBookSearchView.buildSimpleSearchPattern(
            'תנו רבנן',
            wholeWord: false,
            reversed: true,
          )!.source,
        );
      });

      test('נשמרת הסובלנות לניקוד גם בסדר ההפוך', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          'תנו רבנן',
          reversed: true,
        )!.regExp;

        expect(pattern.hasMatch('רַבָּנַן תָּנוּ'), isTrue);
      });

      test('רווחים מובילים/כפולים אינם שוברים את פיצול המילים', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          '  תנו   רבנן  ',
          reversed: true,
        )!.regExp;

        expect(pattern.hasMatch('שלושה רבנן תנו'), isTrue);
      });

      test('תו regex מיוחד במילה — מוברח גם בסדר ההפוך', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          'אמר (רבא',
          reversed: true,
        )!.regExp;

        expect(pattern.hasMatch('(רבא אמר'), isTrue);
      });

      test('גרשיים במילה שנעשית ראשונה בסדר ההפוך', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          'תנו רבנן"',
          reversed: true,
        )!.regExp;

        expect(pattern.hasMatch('שלושה רבנן" תנו'), isTrue);
      });

      test('דגלי הרגקס זהים לתבנית הליטרלית הרגילה', () {
        final pattern = PdfBookSearchView.buildSimpleSearchPattern(
          'תנו רבנן',
          reversed: true,
        )!.regExp;
        final forward = buildLiteralPattern('תנו רבנן')!.regExp;

        expect(pattern.isCaseSensitive, forward.isCaseSensitive);
        expect(pattern.isUnicode, forward.isUnicode);
      });
    }, skip: engineReady ? false : searchEngineSkipReason);
  });

  group('תוצאות החיפוש הפשוט בסריקה סדרתית', () {
    testWidgets('התאמות שמצטרפות בסוף אינן מחשבות מחדש שורות הקשר קודמות', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'שלום עולם',
      );
      await _search(tester, 'שלום');
      final later = [
        _CountingMatch(5, 'שלום עולם חמש'),
        _CountingMatch(6, 'שלום עולם שש'),
      ];
      searcher
        ..fakeMatches = later
        ..scanning = true;
      await _finishScan(tester, searcher);

      final next = _CountingMatch(7, 'שלום עולם שבע');
      searcher
        ..fakeMatches = [...later, next]
        ..scanning = false;
      await _finishScan(tester, searcher);

      expect([for (final m in later) m.contextReads], [1, 1]);
      expect(next.contextReads, 1);
      expect(find.text('שלום עולם שש'), findsOneWidget);

      // האינדקסים הקיימים נשמרים כשנוספות תוצאות מאוחרות.
      await tester.tap(find.text('שלום עולם שש'));
      await tester.pump();
      expect(searcher.navigatedTo, [1]);
    });
  });

  group('מסלול הנסיגה בזרימת החיפוש הפשוט', () {
    testWidgets('עצירה לפני התאמה ראשונה אינה טוענת עמודים או מחדשת חיפוש', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(tester, pageFullText: 'טקסט עברי');
      await _search(tester, 'תנו רבנן');
      searcher
        ..scanning = true
        ..progress = 0.25;
      await _finishScan(tester, searcher);
      await tester.tap(find.byTooltip('עצור את החיפוש'));
      await tester.pump();
      await tester.pump();

      expect(searcher.requestedPages, isEmpty);
      expect(searcher.searches, hasLength(1));
      expect(find.text(PdfMessages.searchIncomplete), findsOneWidget);
      expect(find.byTooltip('עצור את החיפוש'), findsNothing);
    });

    testWidgets('השהיה עם תוצאות ריקות אינה מתזמנת סריקה נוספת', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(tester, pageFullText: 'טקסט עברי');
      await _search(tester, 'תנו רבנן');
      searcher
        ..progress = 0.5
        ..isActive = false;
      await tester.pump();
      await tester.pump();

      expect(searcher.requestedPages, isEmpty);
      expect(searcher.searches, hasLength(1));
      searcher.isActive = true;
      await tester.pump();
      expect(searcher.searches, hasLength(1));
    });

    testWidgets('כשל בסריקה מוצג כשגיאה ואינו מתחיל נסיגה', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(tester, pageFullText: 'טקסט עברי');
      await _search(tester, 'תנו רבנן');
      searcher
        ..progress = null
        ..failure = StateError('failed text extraction');
      await _finishScan(tester, searcher);

      expect(searcher.requestedPages, isEmpty);
      expect(searcher.searches, hasLength(1));
      expect(find.text(LibraryMessages.searchError), findsOneWidget);
      expect(find.text('אין תוצאות'), findsNothing);
    });

    testWidgets('סריקה חוזרת שהצליחה מסירה שגיאת מנוע ישנה', (tester) async {
      final searcher = await _pumpSearchView(tester, pageFullText: 'טקסט עברי');
      await _search(tester, 'תנו רבנן');
      searcher
        ..progress = null
        ..failure = StateError('failed text extraction');
      await _finishScan(tester, searcher);
      expect(find.text(LibraryMessages.searchError), findsOneWidget);

      searcher
        ..progress = 1
        ..failure = null;
      await _finishScan(tester, searcher);
      expect(find.text(LibraryMessages.searchError), findsNothing);
      expect(searcher.requestedPages, isNotEmpty);
      expect(searcher.searches, hasLength(2));
    });

    testWidgets('סיום שאילתה ישנה בזמן debounce אינו מתחיל נסיגה חדשה', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(tester, pageFullText: 'טקסט עברי');
      await _search(tester, 'תנו רבנן');
      await tester.enterText(find.byType(EditableText).first, 'שאילתה חדשה');
      await tester.pump(const Duration(milliseconds: 100));
      await _finishScan(tester, searcher);

      expect(searcher.requestedPages, isEmpty);
      expect(searcher.searches, hasLength(1));
      await tester.pump(const Duration(milliseconds: 600));
      expect(searcher.searches, hasLength(2));
      expect(searcher.searchedPatterns.last.hasMatch('שאילתה חדשה'), isTrue);
    });

    for (final pause in [false, true]) {
      testWidgets('דגימה שהתיישנה נעצרת אחרי העמוד הממתין (pause=$pause)', (
        tester,
      ) async {
        final searcher = await _pumpSearchView(
          tester,
          pageFullText: 'טקסט עברי',
        );
        await _search(tester, 'תנו רבנן');
        final gate = searcher.textGate = Completer<PdfPageText?>();
        await _finishScan(tester, searcher);
        expect(searcher.requestedPages, hasLength(1));

        if (pause) {
          searcher.isActive = false;
        } else {
          await tester.enterText(
            find.byType(EditableText).first,
            'שאילתה חדשה',
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        gate.complete(
          PdfPageText(
            pageNumber: 1,
            fullText: pause ? 'טקסט עברי' : '',
            charRects: const [],
            fragments: const [],
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(searcher.requestedPages, hasLength(1));
        expect(searcher.searches, hasLength(1));
        expect(find.text(PdfMessages.noTextLayer), findsNothing);
        if (pause) {
          searcher.isActive = true;
          await tester.pump();
          await tester.pump();
          expect(searcher.requestedPages, hasLength(2));
          expect(searcher.searches, hasLength(2));
          expect(searcher.searchedPatterns.last.hasMatch('רבנן תנו'), isTrue);
          await _finishScan(tester, searcher);
          expect(searcher.searches, hasLength(2));
        } else {
          await tester.pump(const Duration(milliseconds: 600));
        }
      });
    }

    testWidgets('חזרה לטאב לפני סיום הדגימה מחדשת אותה פעם אחת', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(tester, pageFullText: 'טקסט עברי');
      await _search(tester, 'תנו רבנן');
      final gate = searcher.textGate = Completer<PdfPageText?>();
      await _finishScan(tester, searcher);
      expect(searcher.requestedPages, hasLength(1));
      searcher
        ..isActive = false
        ..isActive = true;
      await tester.pump();
      expect(searcher.requestedPages, hasLength(1));
      gate.complete(
        const PdfPageText(
          pageNumber: 1,
          fullText: 'טקסט עברי',
          charRects: [],
          fragments: [],
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(searcher.requestedPages, hasLength(2));
      expect(searcher.searches, hasLength(2));
      expect(searcher.searchedPatterns.last.hasMatch('רבנן תנו'), isTrue);
      await _finishScan(tester, searcher);
      expect(searcher.searches, hasLength(2));
    });

    for (final paused in [false, true]) {
      testWidgets('כשל בטעינת עמוד דגימה (paused=$paused)', (tester) async {
        final searcher = await _pumpSearchView(
          tester,
          pageFullText: 'טקסט עברי',
        );
        await _search(tester, 'תנו רבנן');
        final gate = searcher.textGate = Completer<PdfPageText?>();
        await _finishScan(tester, searcher);
        expect(searcher.requestedPages, hasLength(1));

        if (paused) {
          searcher
            ..isActive = false
            ..isActive = true;
        }
        searcher.textGate = null;
        gate.completeError(StateError('failed text probe'));
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull);
        if (paused) {
          expect(find.text(LibraryMessages.searchError), findsNothing);
          expect(searcher.requestedPages, hasLength(2));
          expect(searcher.searches, hasLength(2));
          expect(searcher.searchedPatterns.last.hasMatch('רבנן תנו'), isTrue);
        } else {
          expect(find.text(LibraryMessages.searchError), findsOneWidget);
          expect(searcher.requestedPages, hasLength(1));
          expect(searcher.searches, hasLength(1));
        }
      });
    }

    testWidgets('אפס תוצאות בספר עם עברית — מורץ חיפוש שני בסדר ההפוך', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'בראשית ברא אלהים את השמים ואת הארץ',
      );

      await _search(tester, 'תנו רבנן');
      expect(searcher.searchedPatterns.length, 1);
      expect(
        searcher.searchedPatterns.first.hasMatch('תנו רבנן שלושה'),
        isTrue,
      );

      await _finishScan(tester, searcher);

      expect(searcher.searchedPatterns.length, 2);
      final fallback = searcher.searchedPatterns.last;
      expect(fallback.hasMatch('שלושה רבנן תנו'), isTrue);
      expect(fallback.hasMatch('תנו רבנן שלושה'), isFalse);

      // הנסיגה עצמה אינה מפעילה נסיגה נוספת.
      await _finishScan(tester, searcher);
      expect(searcher.searchedPatterns.length, 2);
    });

    testWidgets('ספר בלי אות עברית — הודעת סריקה בלבד, בלי חיפוש שני', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: _scannedOnlyPageText,
      );

      await _search(tester, 'תנו רבנן');
      await _finishScan(tester, searcher);

      expect(find.text(PdfMessages.noTextLayer), findsOneWidget);
      expect(searcher.searchedPatterns.length, 1);
    });

    testWidgets('סריקה שמצאה התאמות — אין חיפוש שני', (tester) async {
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'בראשית ברא אלהים את השמים ואת הארץ',
      );

      await _search(tester, 'תנו רבנן');
      searcher.setSingleMatch();
      await _finishScan(tester, searcher);

      expect(searcher.searchedPatterns.length, 1);
    });

    testWidgets('מילה אחת בלי תוצאות — אין מה להפוך, אין חיפוש שני', (
      tester,
    ) async {
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'בראשית ברא אלהים את השמים ואת הארץ',
      );

      await _search(tester, 'רבנן');
      await _finishScan(tester, searcher);

      expect(searcher.searchedPatterns.length, 1);
    });

    testWidgets('רווח בקצה בחלק ממילה — הסריקה מעוגנת לגבול המילה (#2679)', (
      tester,
    ) async {
      await InBookSearchPreferences.saveWholeWord(false);
      final searcher = await _pumpSearchView(
        tester,
        pageFullText: 'לכם כמה הכמות עליכם',
      );

      for (final query in ['כם ', ' כמ', 'כם']) {
        await _search(tester, query);
        final pattern = searcher.searchedPatterns.last;
        expect(
          pattern.pattern,
          buildLiteralPattern(query, wholeWord: false)!.source,
          reason: '"$query"',
        );
      }
      expect(
        searcher.searchedPatterns.last.pattern,
        isNot(buildLiteralPattern('כם ', wholeWord: false)!.source),
      );
    });
  }, skip: engineReady ? false : searchEngineSkipReason);
}
