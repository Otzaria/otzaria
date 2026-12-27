import 'dart:async';
import 'dart:collection';

import 'package:otzaria/search/models/search_engine_types.dart';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/navigation/search_pane_base.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/result_text_status.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria_icons/otzaria_icons.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';

import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

part 'text_book_search_saved_defaults_cases.dart';
part 'text_book_search_shared_mode_cases.dart';

Future<_Harness> _pumpSearchView(
  WidgetTester tester, {
  required SearchRepository searchRepository,
  String initialQuery = '',
  SearchMode searchMode = SearchMode.exact,
  InBookSearchOrigin searchOrigin = InBookSearchOrigin.inBook,
  InBookSearchTemplate? searchTemplate,
  Map<String, Map<String, bool>> initialSearchOptions = const {},
  Map<int, List<String>> initialAlternativeWords = const {},
  int searchDistance = 0,
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  List<String> content = const ['שורה א'],
  Future<List<String>> Function()? contentLoader,
  bool bookLoaded = true,
  Future<List<TextSearchResult>> Function(List<String>, String)?
  simpleSearchRunner,
  String bookTitle = 'ספר בדיקה',
  int? bookId,
  bool removeNikud = false,
}) async {
  final textBookBloc = _TestTextBookBloc(
    bookLoaded
        ? _loadedState(
            content: content,
            bookTitle: bookTitle,
            bookId: bookId,
            removeNikud: removeNikud,
          )
        : TextBookInitial.named(TextBook(title: bookTitle), 0, true, const []),
  );
  final settingsBloc = _TestSettingsBloc(SettingsState.initial());
  final focusNode = FocusNode();

  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await textBookBloc.close();
    await settingsBloc.close();
    focusNode.dispose();
    await resetSectionSearchWorkerForTesting();
  });

  final lines = LineScrollController();
  Widget build(
    String query,
    int distance,
    SearchMatchPolicy policy,
    InBookSearchOrigin origin,
    SearchMode mode,
    InBookSearchTemplate? template,
    Object? querySource,
  ) => MaterialApp(
    home: MultiBlocProvider(
      providers: [
        BlocProvider<TextBookBloc>.value(value: textBookBloc),
        BlocProvider<SettingsBloc>.value(value: settingsBloc),
      ],
      child: Scaffold(
        body: TextBookSearchView(
          contentLoader: contentLoader ?? () async => content,
          lines: lines,
          focusNode: focusNode,
          closeLeftPaneCallback: () {},
          initialQuery: query,
          initialQuerySource: querySource,
          initialSearchMode: mode,
          initialSearchOrigin: origin,
          initialSearchTemplate: template,
          initialSearchOptions: initialSearchOptions,
          initialAlternativeWords: initialAlternativeWords,
          initialSearchDistance: distance,
          initialMatchPolicy: policy,
          simpleSearchRunner: simpleSearchRunner,
          searchRepository: searchRepository,
        ),
      ),
    ),
  );

  await tester.pumpWidget(
    build(
      initialQuery,
      searchDistance,
      matchPolicy,
      searchOrigin,
      searchMode,
      searchTemplate,
      null,
    ),
  );
  await tester.pump();

  return _Harness(
    tester,
    textBookBloc,
    build,
    searchOrigin,
    searchMode,
    searchTemplate,
  );
}

/// חלונית החיפוש בספר כשהשאילתה נושאת תוספות (מרווח בין מילים וכו'):
/// היא חייבת לרוץ במסלול המנוע ולא בחיפוש המחרוזת המקומי.
///
/// הצגת תוצאות מאצילה את ההדגשה למנוע הנייטיבי, ולכן טסטים שמציגים תוצאות
/// מדולגים כשאין build זמין.
Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
  });

  testWidgets('שאילתה עם מרווח בין מילים רצה במסלול המנוע ומציגה את התוצאות', (
    tester,
  ) async {
    // הרגרסיה: תוצאה שנפתחה מחיפוש "תדע זרעך" במרווח מילים הגיעה לספר
    // כשאילתה מדויקת במרווח 0, החיפוש המקומי חיפש מחרוזת רצופה, והחלונית
    // הציגה "אין תוצאות".
    final repository = _RecordingSearchRepository(
      results: [
        _result(title: 'בראשית', reference: 'בראשית, פרק טו', segment: 0),
      ],
    );
    var simpleRunnerCalls = 0;

    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      bookId: 1,
      initialQuery: 'תדע זרעך',
      searchDistance: 3,
      bookTitle: 'בראשית',
      content: const ['ויאמר לאברם ידע תדע כי־גר יהיה זרעך בארץ לא להם'],
      simpleSearchRunner: (content, query) async {
        simpleRunnerCalls++;
        return const [];
      },
    );

    await harness.settle();

    expect(simpleRunnerCalls, 0, reason: 'אסור ליפול למסלול המחרוזת המקומי');
    expect(repository.requests, hasLength(1));
    expect(repository.requests.single.query, 'תדע זרעך');
    expect(repository.requests.single.distance, 3);
    expect(repository.requests.single.limit, 1001);
    expect(repository.requests.single.lineRanges, const [
      BookLineRange(filePath: 'id:1', start: 0),
    ]);
    expect(find.text('אין תוצאות'), findsNothing);
    expect(find.text('בראשית, פרק טו'), findsOneWidget);
    expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
  }, skip: !engineReady);

  testWidgets(
    'המנוע לא מצא דבר בספר: הסריקה המקומית מציגה את ההתאמות המודגשות',
    (tester) async {
      // #4135: אינדקס חסר או ישן לספר — המנוע מחזיר 0, אך הספר מדגיש את
      // ההתאמות מהתוכן הטעון, והרשימה נשארה ריקה.
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'דרך ביאה',
        searchMode: SearchMode.advanced,
        searchDistance: 3,
        bookTitle: 'קובץ שיטות קמאי בכורות',
        content: const [
          'פתיחה',
          'וזהו דרך ביאה שאמרו',
          'שורה אחרת',
          'ועוד דרך ביאה כאן',
        ],
      );
      await harness.settle();

      expect(repository.requests, hasLength(1));
      expect(find.text('אין תוצאות'), findsNothing);
      expect(find.text('נמצאו 2 תוצאות'), findsOneWidget);
    },
    skip: !engineReady,
  );

  testWidgets(
    'המנוע לא מצא דבר ויש אפשרויות מילה: הגיבוי מוצא את ההתאמות המודגשות',
    (tester) async {
      // #7977: "עירוי" עם קידומות, סיומות וכתיב מלא/חסר. הספר מדגיש את
      // "ועירוי" ו"בעירוי", אבל הגיבוי חיפש רק את המחרוזת "עירוי" כמילה
      // שלמה, והחלונית הציגה "אין תוצאות".
      const options = {
        'עירוי_0': {
          'כתיב מלא/חסר': true,
          'קידומות דקדוקיות': true,
          'סיומות דקדוקיות': true,
        },
      };
      // הקורא מדגיש את שתי ההתאמות באותן אפשרויות.
      expect(
        utils.computeHighlightRanges(
          'ומשום הכי בעירוי בלבד',
          'עירוי',
          searchOptions: options,
        ),
        isNotEmpty,
      );
      final repository = _RecordingSearchRepository(results: const []);
      final content = _RecordingContent(const [
        'פתיחה',
        'הא דעירוי ככלי ראשון',
        'שורה אחרת',
        'ומשום הכי בעירוי בלבד',
      ]);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'עירוי',
        initialSearchOptions: options,
        bookTitle: 'תורת הבית הארוך',
        contentLoader: () async => content,
      );
      await harness.settle();

      expect(repository.requests, hasLength(1));
      expect(find.text('אין תוצאות'), findsNothing);
      expect(find.text('נמצאו 2 תוצאות'), findsOneWidget);
      // כל שורה נקראת לסריקה ולניקוי, ללא קריאות נוספות לשורה הבאה.
      expect(content.readCount, lessThanOrEqualTo(2 * content.length));
    },
    skip: !engineReady,
  );

  testWidgets('תבנית הדגשה שמגיעה באמצע הסריקה חלה רק על החיפוש הבא', (
    tester,
  ) async {
    const query = 'משה';
    const options = {
      'משה_0': {'שגיאות כתיב': true},
    };
    final content = List.filled(130, 'שורה אחרת');
    content[0] = 'ויקח מסה גדולה';
    content[128] = content[0];
    content[129] = 'ויקח משה';
    final pattern = Completer<HighlightPattern>();
    final primed = utils.primeHighlightPattern(
      searchQuery: query,
      searchOptions: options,
      alternativeWords: const {},
      spacingValues: const {},
      searchDistance: 0,
      isFuzzy: false,
      fetch: () => pattern.future,
    );
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: query,
      initialSearchOptions: options,
      content: content,
      contentLoader: () async {
        // ההכנה מסתיימת כשהסריקה מוותרת לראשונה על ה-isolate.
        unawaited(
          Future<void>.delayed(Duration.zero, () {
            pattern.complete(
              const HighlightPattern(
                combinedPattern: '(?:משה|מסה)',
                wordPatterns: ['(?:משה|מסה)'],
                wordBoundaryEligible: [true],
              ),
            );
          }),
        );
        return content;
      },
    );
    await harness.settle();

    expect(pattern.isCompleted, isTrue);
    expect(await primed, isTrue);
    expect(harness.bloc.reportedResultLines.last, {129});

    await harness.type('');
    await harness.settle();
    await harness.type(query);
    await harness.settle();
    expect(harness.bloc.reportedResultLines.last, {0, 128, 129});
  }, skip: !engineReady);

  // הגיבוי באפשרויות מילה אינו מרחיב את מדיניות ההתאמה (טווח סעיף, רוב
  // המילים) לשורה עם מילה אחת, ומוצא ביטוי שעובר משורה לשורה (issue #7977).
  for (final policy in [
    const SearchMatchPolicy(proximityScope: SearchScope.sameSection),
    const SearchMatchPolicy(wordMatchMode: WordMatchMode.mostWords),
  ]) {
    testWidgets('המנוע ריק, אפשרויות מילה ומדיניות ${policy.toJson()}: '
        'רק השורה עם הביטוי', (tester) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'אבג דהו זחט',
        initialSearchOptions: const {
          'אבג_0': {'קידומות דקדוקיות': true},
        },
        matchPolicy: policy,
        content: const ['אבג לבד', 'אבג דהו זחט כאן', 'דהו לבד'],
      );
      await harness.settle();

      expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
    }, skip: !engineReady);
  }

  testWidgets('המנוע ריק ויש אפשרויות מילה: ביטוי שעובר לשורה הבאה נמצא', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'דרך ביאה',
      initialSearchOptions: const {
        'דרך_0': {'קידומות דקדוקיות': true},
      },
      content: const ['וזהו בדרך', 'ביאה שאמרו'],
    );
    await harness.settle();

    expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
    expect(harness.bloc.reportedResultLines.last, {0, 1});
  }, skip: !engineReady);

  for (final scope in [SearchScope.sameParagraph, SearchScope.wordDistance]) {
    testWidgets('גיבוי למנוע ריק שומר על גבול הפסקה: $scope', (tester) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'דרך ביאה',
        searchMode: SearchMode.advanced,
        searchDistance: 3,
        matchPolicy: SearchMatchPolicy(proximityScope: scope),
        content: const ['וזהו דרך', 'ביאה שאמרו'],
      );
      await harness.settle();

      expect(repository.requests, hasLength(1));
      if (scope == SearchScope.sameParagraph) {
        expect(find.text('אין תוצאות'), findsOneWidget);
      } else {
        expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
      }
    }, skip: !engineReady);
  }

  testWidgets('המנוע לא מצא דבר ויש מילים חלופיות: אין סריקה מקומית', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    var simpleCalls = 0;
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'דרך ביאה',
      searchMode: SearchMode.advanced,
      searchDistance: 3,
      initialAlternativeWords: const {
        0: ['אורח'],
      },
      content: const ['וזהו דרך ביאה שאמרו'],
      simpleSearchRunner: (_, _) async {
        simpleCalls++;
        return const [];
      },
    );
    await harness.settle();

    expect(repository.requests, hasLength(1));
    expect(simpleCalls, 0);
    expect(find.text('אין תוצאות'), findsOneWidget);
  });

  testWidgets('המנוע לא מצא דבר וטעינת התוכן נכשלה: "אין תוצאות" ולא שגיאה', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'דרך ביאה',
      searchMode: SearchMode.advanced,
      searchDistance: 3,
      contentLoader: () async => throw StateError('טעינה נכשלה'),
    );
    await harness.settle();

    expect(repository.requests, hasLength(1));
    expect(find.text('אין תוצאות'), findsOneWidget);
  });

  for (final inNote in [false, true]) {
    testWidgets('תוצאת מנוע שומרת גבול הערה אחרי חישוב טווחים: inNote=$inNote', (
      tester,
    ) async {
      const note = 'ורבותינו זל';
      const body = 'ואיתא בזוהר';
      final query = inNote ? note : body;
      // קטע סינתטי עם מבנה ההערה שבדיווח #3292, ללא מסד הספרים האמיתי.
      final html =
          'ראשית <otzaria-note-marker>12</otzaria-note-marker> '
          '<otzaria-note>${inNote ? '<font>$note</font>' : note}</otzaria-note> '
          '${inNote ? body : '<font>$body</font>'}';
      final repository = _RecordingSearchRepository(
        results: [
          _result(
            title: 'ספר בדיקה',
            reference: 'פרק בדיקה',
            segment: 0,
            text: html,
          ),
        ],
      );
      var simpleCalls = 0;
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: query,
        searchDistance: 1,
        content: const ['ראשית 12 ורבותינו זל ואיתא בזוהר'],
        simpleSearchRunner: (_, _) async {
          simpleCalls++;
          return [];
        },
      );
      await harness.settle();
      expect(simpleCalls, 0);
      expect(repository.requests, hasLength(1));
      expect(repository.requests.single.query, query);
      final finder = find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('ראשית 12'),
      );
      expect(finder, findsOneWidget);
      final text = tester.widget<RichText>(finder).text as TextSpan;
      expect(
        text.toPlainText(),
        'ראשית 12 [הערה: ורבותינו זל] ואיתא בזוהר',
        reason: 'הערת המקור נשארת מובחנת אחרי חישוב ההדגשות מחדש',
      );
      final spans = text.children!.cast<TextSpan>();
      final matches = spans
          .where((span) => span.style?.fontWeight == FontWeight.bold)
          .toList();
      expect(matches.map((span) => span.text).toList(), query.split(' '));
      expect(matches.map((span) => span.style?.fontStyle).toList(), [
        for (final _ in query.split(' ')) inNote ? FontStyle.italic : null,
      ]);
      final marker = spans.singleWhere((span) => span.text == '12');
      expect(marker.style!.fontSize, 12);
    }, skip: !engineReady);
  }

  testWidgets('שאילתה חיצונית מעדכנת ניתוב בשני הכיוונים בלי שינוי בהגדרות', (
    tester,
  ) async {
    // תוצאה מהמנוע, כדי שהמסלול המקומי לא ירוץ כגיבוי למנוע ריק (#4135).
    final repository = _RecordingSearchRepository(
      results: [_result(title: 'ספר בדיקה', reference: 'פרק', segment: 0)],
    );
    final simpleQueries = <String>[];
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע',
      searchDistance: 3,
      simpleSearchRunner: (content, query) async {
        simpleQueries.add(query);
        return const [];
      },
    );
    await harness.settle();
    expect(simpleQueries, ['תדע']);
    expect(repository.requests, isEmpty);

    await harness.rebuildFromBloc('תדע זרעך', 3, SearchMatchPolicy.standard);
    await harness.settle();
    expect(repository.requests, hasLength(1));
    expect(repository.requests.single.query, 'תדע זרעך');
    expect(repository.requests.single.distance, 3);
    expect(simpleQueries, ['תדע']);

    await harness.rebuildFromBloc('זרעך', 3, SearchMatchPolicy.standard);
    await harness.settle();
    expect(simpleQueries, ['תדע', 'זרעך']);
    expect(repository.requests, hasLength(1));
    expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);

    await harness.type(' זַרְעֲךָ ');
    await harness.settle();
    final callsBeforeEcho = simpleQueries.length;
    await harness.rebuildFromBloc(
      ' זרעך ',
      3,
      SearchMatchPolicy.standard,
      echo: true,
    );
    await harness.settle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      ' זַרְעֲךָ ',
    );
    expect(simpleQueries, hasLength(callsBeforeEcho));
    expect(repository.requests, hasLength(1));
  }, skip: !engineReady);

  for (final mode in [SearchMode.exact, SearchMode.advanced]) {
    for (final distance in [0, 3]) {
      testWidgets(
        'ביטוי רגולרי שומר על הדגשת ההתאמה בתוצאה: ${mode.name}, מרווח $distance',
        (tester) async {
          final repository = _RecordingSearchRepository(results: const []);
          final harness = await _pumpSearchView(
            tester,
            searchRepository: repository,
            initialQuery: '/שמים/',
            searchMode: mode,
            searchDistance: distance,
            content: const ['בראשית שמים וארץ'],
          );
          await harness.settle();
          expect(repository.requests, isEmpty);
          final result = tester
              .widgetList<RichText>(find.byType(RichText))
              .singleWhere(
                (widget) => widget.text.toPlainText() == 'בראשית שמים וארץ',
              );
          final highlighted = <String>[];
          result.text.visitChildren((span) {
            if (span is TextSpan && span.style?.fontWeight == FontWeight.bold) {
              highlighted.add(span.toPlainText());
            }
            return true;
          });
          expect(highlighted, ['שמים']);
        },
        skip: !engineReady,
      );
    }
  }

  testWidgets('שורה שהמנוע לא קרא מוצגת מתוכן הספר הטעון', (tester) async {
    final repository = _RecordingSearchRepository(
      results: [
        _result(
          title: 'בראשית',
          reference: 'פרק טו',
          segment: 0,
          text: '',
          textStatus: TextStatus.unavailable,
        ),
        _result(
          title: 'בראשית',
          reference: 'פרק טז',
          segment: 1,
          text: '',
          textStatus: TextStatus.stale,
        ),
      ],
    );

    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchDistance: 3,
      bookTitle: 'בראשית',
      content: const [
        'ויאמר לאברם ידע תדע כי־גר יהיה זרעך',
        'שורה <b>שנייה</b> תדע את זרעך',
      ],
    );

    await harness.settle();

    expect(find.text(unavailableResultText), findsNothing);
    String resultText(String needle) => tester
        .widgetList<RichText>(find.byType(RichText))
        .map((widget) => widget.text.toPlainText())
        .singleWhere((text) => text.contains(needle));
    expect(resultText('לאברם'), 'ויאמר לאברם ידע תדע כי־גר יהיה זרעך');
    expect(resultText('שנייה'), 'שורה שנייה תדע את זרעך');
  }, skip: !engineReady);

  testWidgets('קטע משורה ארוכה שהמנוע לא קרא נחתך סביב התאמה עם מרווח', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(
      results: [
        _result(
          title: 'בראשית',
          reference: 'פרק טו',
          segment: 0,
          text: '',
          textStatus: TextStatus.unavailable,
        ),
      ],
    );
    final filler = List.filled(16, 'מילה אחרת בלי קשר').join(' ');

    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchDistance: 3,
      bookTitle: 'בראשית',
      content: ['$filler ידע תדע כי גר יהיה זרעך בארץ'],
    );

    await harness.settle();

    final shown = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((widget) => widget.text.toPlainText())
        .singleWhere((text) => text.contains('מילה אחרת'));
    expect(shown, contains('תדע כי גר יהיה זרעך'));
    expect(shown, startsWith('... '));
  }, skip: !engineReady);

  testWidgets('שאילתה בלי תוספות אינה פונה למנוע', (tester) async {
    final repository = _RecordingSearchRepository(results: const []);
    var simpleRunnerCalls = 0;

    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע',
      simpleSearchRunner: (content, query) async {
        simpleRunnerCalls++;
        return const [];
      },
    );

    await harness.settle();

    expect(simpleRunnerCalls, greaterThan(0));
    expect(repository.requests, isEmpty);
  });

  _savedDefaultsTests(engineReady);

  _sharedModeTests(engineReady);
}

class _Harness {
  _Harness(
    this.tester,
    this.bloc,
    this._build,
    this._origin,
    this._mode,
    this._template,
  );

  final WidgetTester tester;
  final _TestTextBookBloc bloc;
  final Widget Function(
    String,
    int,
    SearchMatchPolicy,
    InBookSearchOrigin,
    SearchMode,
    InBookSearchTemplate?,
    Object?,
  )
  _build;
  InBookSearchOrigin _origin;
  SearchMode _mode;
  InBookSearchTemplate? _template;

  /// בונה מחדש בעקבות שאילתה חיצונית או הד של בקשה ששלחה החלונית.
  Future<void> rebuildFromBloc(
    String query,
    int distance,
    SearchMatchPolicy policy, {
    InBookSearchOrigin? searchOrigin,
    SearchMode? searchMode,
    Object? searchTemplate = preserveInBookSearchTemplate,
    bool echo = false,
  }) async {
    _origin = searchOrigin ?? _origin;
    _mode = searchMode ?? _mode;
    final returnedTemplate =
        identical(searchTemplate, preserveInBookSearchTemplate) &&
            bloc.searchTextUpdates.isNotEmpty
        ? bloc.searchTextUpdates.last.searchTemplate
        : searchTemplate;
    if (!identical(returnedTemplate, preserveInBookSearchTemplate)) {
      _template = returnedTemplate as InBookSearchTemplate?;
    }
    final source = echo ? bloc.searchTextUpdates.last.textSource : Object();
    final state = bloc.state;
    if (state is TextBookLoaded) {
      bloc.emitLoaded(
        state.copyWith(searchText: query, searchTextSource: source),
      );
      await tester.pump();
    }
    await tester.pumpWidget(
      _build(query, distance, policy, _origin, _mode, _template, source),
    );
    await tester.pump();
  }

  /// מקליד שאילתה בשדה החיפוש.
  Future<void> type(String query) async {
    await tester.enterText(find.byType(TextField).first, query);
    await tester.pump();
  }

  /// ממתין ל-debounce של שדה החיפוש, לזיהוי הספר ולסיום החיפוש. זיהוי הספר
  /// עובר דרך עבודה אסינכרונית אמיתית, ולכן נדרש [WidgetTester.runAsync].
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
    }
  }
}

SearchResult _result({
  required String title,
  required String reference,
  required int segment,
  String text =
      'ידע <font color=red>תדע</font> כי־גר יהיה <font color=red>זרעך</font>',
  TextStatus textStatus = TextStatus.ok,
  bool continuesToNextLine = false,
}) {
  return SearchResult(
    id: BigInt.from(segment + 1),
    title: title,
    reference: reference,
    text: text,
    segment: BigInt.from(segment),
    isPdf: false,
    filePath: 'id:1',
    mergedCount: 1,
    merged: const [],
    textStatus: textStatus,
    continuesToNextLine: continuesToNextLine,
  );
}

class _RecordingSearchRepository extends SearchRepository {
  _RecordingSearchRepository({required this.results});

  final List<SearchResult> results;
  final List<SearchEngineRequest> requests = [];

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async {
    requests.add(request);
    return results;
  }
}

class _RecordingContent extends UnmodifiableListView<String> {
  _RecordingContent(super.source);

  var readCount = 0;

  @override
  String operator [](int index) {
    readCount++;
    return super[index];
  }
}

TextBookLoaded _loadedState({
  List<String> content = const ['שורה א'],
  String bookTitle = 'ספר בדיקה',
  int? bookId,
  bool removeNikud = false,
}) {
  return TextBookLoaded(
    book: TextBook(id: bookId, title: bookTitle),
    showLeftPane: true,
    content: content,
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: removeNikud,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {
      if (event is UpdateSearchText) searchTextUpdates.add(event);
      if (event is UpdateSearchResultLines) {
        reportedResultLines.add(event.lines);
      }
    });
  }

  /// מעבר לספר טעון, כמו סיום טעינת התוכן באפליקציה.
  void emitLoaded(TextBookLoaded state) => emit(state);

  final List<Set<int>> reportedResultLines = [];
  final List<UpdateSearchText> searchTextUpdates = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _TestSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// מאגר שחיפושיו אינם מסתיימים, ורושם את מזהי הביטול שנשלחו ושבוטלו.
class _HangingSearchRepository extends SearchRepository {
  final List<int?> cancelIds = [];
  final List<int> cancelled = [];

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) {
    cancelIds.add(request.cancelRequestId);
    return Completer<List<SearchResult>>().future;
  }

  @override
  Future<void> cancelLexicalSearch(int requestId) async {
    cancelled.add(requestId);
  }
}
