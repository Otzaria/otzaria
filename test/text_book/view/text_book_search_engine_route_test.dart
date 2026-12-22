import 'dart:async';
import 'dart:collection';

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
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';

import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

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

  Future<_Harness> pumpSearchView(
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
          : TextBookInitial.named(
              TextBook(title: bookTitle),
              0,
              true,
              const [],
            ),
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

    final harness = await pumpSearchView(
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
      final harness = await pumpSearchView(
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
      final harness = await pumpSearchView(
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
    final harness = await pumpSearchView(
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
      final harness = await pumpSearchView(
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
    final harness = await pumpSearchView(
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
    testWidgets('גיבוי למנוע ריק שומר על גבול הפסקה: $scope', (
      tester,
    ) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await pumpSearchView(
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
    final harness = await pumpSearchView(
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
    final harness = await pumpSearchView(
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
      final harness = await pumpSearchView(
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
      expect(
        matches.map((span) => span.style?.fontStyle).toList(),
        [for (final _ in query.split(' ')) inNote ? FontStyle.italic : null],
      );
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
    final harness = await pumpSearchView(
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
          final harness = await pumpSearchView(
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

    final harness = await pumpSearchView(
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

    final harness = await pumpSearchView(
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

    final harness = await pumpSearchView(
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

  group('ברירת המחדל השמורה חלה על חיפוש חדש בספר (issue #1937)', () {
    tearDown(() {
      SearchDefaults.saveDistanceDefault(
        0,
        mode: SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      SearchDefaults.saveExactDefaults(
        const {},
        scope: SearchDefaultsScope.inBook,
      );
    });

    testWidgets('בלי ברירת מחדל שמורה ההקלדה נשארת חיפוש מקומי', (
      tester,
    ) async {
      final repository = _RecordingSearchRepository(results: const []);
      var simpleRunnerCalls = 0;
      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
        simpleSearchRunner: (content, query) async {
          simpleRunnerCalls++;
          return const [];
        },
      );

      await harness.type('תדע זרעך');
      await harness.settle();

      expect(simpleRunnerCalls, greaterThan(0));
      expect(repository.requests, isEmpty);
    });

    testWidgets('מרווח שנקבע כברירת מחדל חל על הקלדה בספר', (tester) async {
      SearchDefaults.saveDistanceDefault(
        3,
        mode: SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
      );

      await harness.type('תדע זרעך');
      await harness.settle();

      expect(repository.requests, isNotEmpty);
      expect(repository.requests.last.distance, 3);
    });

    testWidgets(
      'מרווח שמור אינו חוסם חלק ממילה בשאילתה של מילה אחת (issue #3501)',
      (tester) async {
        SearchDefaults.saveDistanceDefault(
          3,
          mode: SearchMode.exact,
          scope: SearchDefaultsScope.inBook,
        );
        final repository = _RecordingSearchRepository(results: const []);
        final simpleQueries = <String>[];
        final harness = await pumpSearchView(
          tester,
          searchRepository: repository,
          simpleSearchRunner: (content, query) async {
            simpleQueries.add(query);
            return const [];
          },
        );

        await harness.type('שמים');
        await harness.settle();

        expect(repository.requests, isEmpty);
        expect(simpleQueries, isNotEmpty);
        expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);
      },
      skip: !engineReady,
    );

    testWidgets(
      'מצב מתקדם שמור אינו חוסם חלק ממילה בשאילתה של מילה אחת (issue #4078)',
      (tester) async {
        SearchDefaults.saveModeDefault(
          SearchMode.advanced,
          scope: SearchDefaultsScope.inBook,
        );
        SearchDefaults.saveDistanceDefault(
          10,
          mode: SearchMode.advanced,
          scope: SearchDefaultsScope.inBook,
        );
        addTearDown(
          () => SearchDefaults.saveModeDefault(
            SearchMode.exact,
            scope: SearchDefaultsScope.inBook,
          ),
        );
        final repository = _RecordingSearchRepository(results: const []);
        final harness = await pumpSearchView(
          tester,
          searchRepository: repository,
          content: const ['ההכנה לשבת'],
        );

        await harness.type('הכנ');
        await harness.settle();

        expect(repository.requests, isEmpty);
        expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
        expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);
      },
      skip: !engineReady,
    );

    testWidgets(
      '"בכל סדר" שמור נשאר אחרי הד ה-bloc של מילה אחת (issue #3690)',
      (tester) async {
        SearchDefaults.saveDistanceDefault(
          3,
          mode: SearchMode.exact,
          scope: SearchDefaultsScope.inBook,
        );
        SearchDefaults.saveAnyOrderDefault(
          true,
          scope: SearchDefaultsScope.inBook,
        );
        addTearDown(
          () => SearchDefaults.saveAnyOrderDefault(
            false,
            scope: SearchDefaultsScope.inBook,
          ),
        );
        final repository = _RecordingSearchRepository(results: const []);
        final harness = await pumpSearchView(
          tester,
          searchRepository: repository,
          simpleSearchRunner: (content, query) async => const [],
        );

        await harness.type('שמים');
        // ה-bloc מקבל את המדיניות שחלה על מילה אחת, בלי "בכל סדר".
        await harness.rebuildFromBloc('שמים', 3, SearchMatchPolicy.standard);
        await harness.settle();
        // ההד אינו מחזיר את המילה האחת למנוע.
        expect(repository.requests, isEmpty);
        expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);

        await harness.type('שמים ארץ');
        await harness.settle();

        expect(repository.requests, isNotEmpty);
        expect(repository.requests.last.anyOrder, isTrue);
      },
      skip: !engineReady,
    );

    testWidgets('אפשרויות שנקבעו כברירת מחדל חלות על כל מילה בשאילתה שהוקלדה', (
      tester,
    ) async {
      SearchDefaults.saveExactDefaults(const {
        'קידומות דקדוקיות': true,
      }, scope: SearchDefaultsScope.inBook);
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
      );

      await harness.type('תדע זרעך');
      await harness.settle();

      expect(repository.requests, isNotEmpty);
      expect(repository.requests.last.searchOptions, {
        'תדע_0': {'קידומות דקדוקיות': true},
        'זרעך_1': {'קידומות דקדוקיות': true},
      });
    }, skip: !engineReady);
  });

  testWidgets('echo עם snapshot תבנית שווה אינו מפעיל חיפוש/אירוע נוסף', (
    tester,
  ) async {
    InBookSearchTemplate template() => InBookSearchTemplate(
      wordDefaults: const {'קידומות דקדוקיות': true},
      requestedPolicy: const SearchMatchPolicy(anyOrder: true),
    );
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'ממון',
      searchDistance: 3,
      searchTemplate: template(),
      initialSearchOptions: const {
        'ממון_0': {'קידומות דקדוקיות': true},
      },
    );
    await harness.settle();
    final requests = repository.requests.length;
    final events = harness.bloc.searchTextUpdates.length;
    await harness.rebuildFromBloc(
      'ממון',
      3,
      SearchMatchPolicy.standard,
      searchTemplate: template(),
      echo: true,
    );
    await harness.settle();
    expect(repository.requests, hasLength(requests));
    expect(harness.bloc.searchTextUpdates, hasLength(events));
    await harness.type('ממון תובעין');
    await harness.settle();
    expect(repository.requests.last.anyOrder, isTrue);
    expect(repository.requests.last.searchOptions, contains('תובעין_1'));
  });

  testWidgets('שינוי prop מתבנית ל-null מנקה כוונה לכל מילה ובכל סדר', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'ממון',
      searchDistance: 3,
      searchTemplate: InBookSearchTemplate(
        wordDefaults: const {'קידומות דקדוקיות': true},
        requestedPolicy: const SearchMatchPolicy(anyOrder: true),
      ),
      initialSearchOptions: const {
        'ממון_0': {'קידומות דקדוקיות': true},
      },
    );
    await harness.settle();
    await harness.rebuildFromBloc(
      'ממון',
      3,
      SearchMatchPolicy.standard,
      searchTemplate: null,
    );
    await harness.settle();
    expect(harness.bloc.searchTextUpdates.last.searchTemplate, isNull);
    await harness.type('ממון תובעין');
    await harness.settle();
    expect(repository.requests.last.anyOrder, isFalse);
    expect(repository.requests.last.searchOptions, isNot(contains('תובעין_1')));
  });

  testWidgets('תוצאה חדשה באותה שאילתה מחילה תצורה ומקור חדשים', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      searchDistance: 3,
    );
    await harness.settle();
    await harness.rebuildFromBloc(
      'תדע זרעך',
      4,
      SearchMatchPolicy.standard,
      searchOrigin: InBookSearchOrigin.globalResult,
    );
    await harness.settle();
    expect(repository.requests.last.distance, 4);
    expect(
      harness.bloc.searchTextUpdates.last.searchOrigin,
      InBookSearchOrigin.globalResult,
    );
    final requestsBeforeEdit = repository.requests.length;
    await harness.type('זרעך אחריך');
    await harness.settle();
    expect(repository.requests, hasLength(requestsBeforeEdit));
    expect(
      harness.bloc.searchTextUpdates.last.searchOrigin,
      InBookSearchOrigin.inBook,
    );
  });

  testWidgets('debounce ישן אינו מחזיר שאילתה אחרי תוצאה חיצונית', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      searchDistance: 3,
    );
    await harness.settle();
    await harness.type('שאילתה ישנה');
    await harness.rebuildFromBloc(
      'שאילתה חדשה',
      4,
      SearchMatchPolicy.standard,
      searchOrigin: InBookSearchOrigin.globalResult,
    );
    final updatesBeforeDebounce = harness.bloc.searchTextUpdates.length;
    await harness.settle();
    expect(
      harness.bloc.searchTextUpdates.skip(updatesBeforeDebounce),
      isNotEmpty,
    );
    expect(
      harness.bloc.searchTextUpdates
          .skip(updatesBeforeDebounce)
          .every(
            (event) =>
                event.text == 'שאילתה חדשה' &&
                event.searchOrigin == InBookSearchOrigin.globalResult,
          ),
      isTrue,
    );
    expect(repository.requests.last.query, 'שאילתה חדשה');
    expect(repository.requests.last.distance, 4);
  });

  testWidgets(
    'ניקוד ורווחים משמרים הורשה והד הבלוק אינו מחזיר אותה אחרי עריכה',
    (tester) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע זרעך',
        searchMode: SearchMode.fuzzy,
        searchDistance: kMaxFuzzyDistance,
        searchOrigin: InBookSearchOrigin.globalResult,
      );
      await harness.settle();
      await harness.type(' תֵדַע זרעך ');
      await harness.settle();
      expect(repository.requests.last.searchMode, SearchMode.fuzzy);
      expect(
        harness.bloc.searchTextUpdates.last.searchOrigin,
        InBookSearchOrigin.globalResult,
      );
      await harness.type('זרעך אחריך');
      await harness.settle();
      final updatesBeforeEcho = harness.bloc.searchTextUpdates.length;
      final requestsBeforeEcho = repository.requests.length;
      await harness.rebuildFromBloc(
        'זרעך אחריך',
        0,
        SearchMatchPolicy.standard,
        searchOrigin: InBookSearchOrigin.inBook,
        searchMode: SearchMode.exact,
        echo: true,
      );
      await harness.settle();
      expect(repository.requests, hasLength(requestsBeforeEcho));
      expect(harness.bloc.searchTextUpdates, hasLength(updatesBeforeEcho));
    },
  );

  testWidgets('עריכת חיפוש מתקדם משוחזר משמרת את ההגדרות', (tester) async {
    SearchDefaults.saveModeDefault(
      SearchMode.exact,
      scope: SearchDefaultsScope.inBook,
    );
    SearchDefaults.saveDistanceDefault(
      0,
      mode: SearchMode.exact,
      scope: SearchDefaultsScope.inBook,
    );
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      searchDistance: 3,
    );
    await harness.settle();
    expect(repository.requests.single.distance, 3);

    await harness.type('זרעך אחריך');
    await harness.settle();
    expect(repository.requests, hasLength(2));
    expect(repository.requests.last.query, 'זרעך אחריך');
    expect(repository.requests.last.distance, 3);
  });

  testWidgets(
    'מצב מקורב שהגיע מהחיפוש הכללי אינו חל על שאילתה שהוקלדה (issue #3595)',
    (tester) async {
      final repository = _RecordingSearchRepository(results: const []);
      final simpleQueries = <String>[];
      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'היא',
        searchMode: SearchMode.fuzzy,
        searchOrigin: InBookSearchOrigin.globalResult,
        searchDistance: kMaxFuzzyDistance,
        simpleSearchRunner: (content, query) async {
          simpleQueries.add(query);
          return const [];
        },
      );
      await harness.settle();
      final wholeWordToggle = find.byWidgetPredicate(
        (widget) =>
            widget is Icon &&
            (widget.icon == OtzariaIcons.alef_24_regular ||
                widget.icon == OtzariaIcons.alef_mix_24_regular),
      );

      expect(repository.requests.single.searchMode, SearchMode.fuzzy);
      expect(wholeWordToggle, findsNothing);

      await harness.type('שהיד');
      await harness.settle();

      expect(repository.requests, hasLength(1));
      expect(simpleQueries, contains('שהיד'));
      expect(wholeWordToggle, findsOneWidget);
    },
  );

  testWidgets('זיהוי הספר מהקורא מאפשר חיפוש כשהקטלוג עדיין נטען', (
    tester,
  ) async {
    // גישת המנוע לספר מזוהה אינה מחכה לטעינת הקטלוג לבניית facet.
    final libraryCompleter = Completer<Library>();
    DataRepository.instance.library = libraryCompleter.future;

    final repository = _RecordingSearchRepository(
      results: [_result(title: 'ספר בדיקה', reference: 'קטע ב', segment: 0)],
    );

    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      bookId: 1,
      initialQuery: 'תדע זרעך',
      searchDistance: 2,
    );

    await harness.settle();
    expect(repository.requests, hasLength(1));
    expect(repository.requests.single.facets, isEmpty);
    expect(repository.requests.single.lineRanges!.single.filePath, 'id:1');

    libraryCompleter.complete(Library(categories: const []));
    await harness.settle();

    expect(repository.requests, hasLength(1));
    expect(find.text('קטע ב'), findsOneWidget);
    expect(find.text('אין תוצאות'), findsNothing);
  }, skip: !engineReady);

  testWidgets('הקטע כולל התאמה שנמשכת לשורת הסיום ומוציא עוגן באותה שורה', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(
      results: [
        _result(
          title: 'ספר בדיקה',
          reference: 'עוגן בפנים',
          segment: 2,
          continuesToNextLine: true,
        ),
        _result(title: 'ספר בדיקה', reference: 'עוגן בחוץ', segment: 3),
      ],
    );
    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      bookId: 1,
      initialQuery: 'תדע זרעך',
      searchDistance: 2,
    );
    await harness.settle();
    final loaded = harness.bloc.state as TextBookLoaded;
    harness.bloc.emitLoaded(
      loaded.copyWith(
        visibleIndices: [1],
        tableOfContents: [
          TocEntry(text: 'ראשון', index: 1, level: 2),
          TocEntry(text: 'שני', index: 3, level: 2),
        ],
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('חפש רק בקטע הנוכחי'));
    await harness.settle();
    expect(repository.requests.last.lineRanges, const [
      BookLineRange(filePath: 'id:1', start: 1, end: 4),
    ]);
    expect(find.text('עוגן בפנים'), findsOneWidget);
    expect(find.text('עוגן בחוץ'), findsNothing);
  }, skip: !engineReady);

  testWidgets('חיפוש חדש וסגירת החלונית עוצרים במנוע את החיפוש הקודם', (
    tester,
  ) async {
    final repository = _HangingSearchRepository();
    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchDistance: 2,
    );
    await harness.settle();
    expect(repository.cancelIds, hasLength(1));
    final first = repository.cancelIds.single;
    expect(first, isNotNull);

    await tester.enterText(find.byType(TextField).first, 'תדע זרעך כי');
    await harness.settle();
    expect(repository.cancelIds, hasLength(2));
    expect(repository.cancelled, [first]);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(repository.cancelled, [first, repository.cancelIds.last]);
  });

  testWidgets('טווח "באותה פסקה" והתאמה חלקית עוברים אל בקשת המנוע', (
    tester,
  ) async {
    // בלי העברת מדיניות ההתאמה, חיפוש שנמצא "באותה פסקה" היה מתורגם בספר
    // לחיפוש מרווח-מילים ומחזיר תוצאות אחרות מאלה שהמשתמש ראה.
    final repository = _RecordingSearchRepository(
      results: [_result(title: 'ספר בדיקה', reference: 'קטע א', segment: 0)],
    );

    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      matchPolicy: const SearchMatchPolicy(
        proximityScope: SearchScope.sameParagraph,
        wordMatchMode: WordMatchMode.atLeast,
        wordMatchCount: 2,
      ),
    );

    await harness.settle();

    expect(repository.requests, hasLength(1));
    final request = repository.requests.single;
    expect(request.scope, SearchScope.sameParagraph);
    expect(request.wordMatchMode, WordMatchMode.atLeast);
    expect(request.wordMatchCount, 2);
    expect(find.text('קטע א'), findsOneWidget);
  }, skip: !engineReady);

  testWidgets('תוצאת מנוע מחוץ לחלון התוכן שנטען אינה נזרקת', (tester) async {
    // `state.content` הוא חלון חלקי סביב מקום הקריאה; תוצאה בשורה מאוחרת
    // ממנו נזרקה בעבר בהמרה והחלונית הציגה "אין תוצאות".
    final repository = _RecordingSearchRepository(
      results: [
        _result(title: 'ספר בדיקה', reference: 'קטע רחוק', segment: 500),
      ],
    );

    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchDistance: 2,
      content: const ['שורה א'],
    );

    await harness.settle();

    expect(find.text('קטע רחוק'), findsOneWidget);
    expect(find.text('אין תוצאות'), findsNothing);
  }, skip: !engineReady);

  testWidgets('החלונית משדרת ל-BLoC את שורות התוצאות (בסיס ההדגשה במדיניות)', (
    tester,
  ) async {
    // ההכרעה מי שורת תוצאה נשארת אצל המנוע: החלונית מדווחת את השורות,
    // והרינדור מדגיש מילה-מילה רק בהן.
    final repository = _RecordingSearchRepository(
      results: [
        _result(title: 'ספר בדיקה', reference: 'קטע א', segment: 3),
        _result(title: 'ספר בדיקה', reference: 'קטע ב', segment: 17),
      ],
    );

    final harness = await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      matchPolicy: const SearchMatchPolicy(
        proximityScope: SearchScope.sameSection,
      ),
    );

    await harness.settle();

    final reported = harness.bloc.reportedResultLines;
    expect(reported, isNotEmpty);
    expect(reported.last, {3, 17});
  }, skip: !engineReady);

  testWidgets(
    'חיפוש בלי תוצאות משדר קבוצה ריקה, ולא משאיר שורות מאושרות ישנות',
    (tester) async {
      final repository = _RecordingSearchRepository(results: const []);

      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע זרעך',
        searchDistance: 2,
      );

      await harness.settle();

      expect(harness.bloc.reportedResultLines.last, isEmpty);
    },
    skip: !engineReady,
  );

  for (final status in [
    TextStatus.ok,
    TextStatus.unavailable,
    TextStatus.stale,
  ]) {
    for (final initiallyHidden in [false, true]) {
      testWidgets(
        'שינוי ניקוד וטעמים מעדכן תוצאה $status בלי חיפוש נוסף (מוסתר בתחילה: $initiallyHidden)',
        (tester) async {
          const original = 'יָדֹ֨עַ תֵּדַ֜ע כִּי־גֵ֣ר';
          final repository = _RecordingSearchRepository(
            results: [
              _result(
                title: 'בראשית',
                reference: 'פרק טו',
                segment: 0,
                text: status == TextStatus.ok
                    ? 'יָדֹ֨עַ <font color=red>תֵּדַ֜ע</font> כִּי־גֵ֣ר'
                    : '',
                textStatus: status,
              ),
            ],
          );
          final harness = await pumpSearchView(
            tester,
            searchRepository: repository,
            initialQuery: 'תדע כי',
            searchDistance: 1,
            bookTitle: 'בראשית',
            content: const [original],
            removeNikud: initiallyHidden,
          );
          await harness.settle();

          String shownText() => tester
              .widgetList<RichText>(find.byType(RichText))
              .map((widget) => widget.text.toPlainText())
              .singleWhere(
                (text) => text.contains('כִּי') || text.contains('כי'),
              );
          expect(shownText(), initiallyHidden ? 'ידע תדע כי גר' : original);

          final loaded = harness.bloc.state as TextBookLoaded;
          for (final mode in [
            (
              nikud: MarkVisibility.hide,
              teamim: TeamimVisibility.followNikud,
              text: 'ידע תדע כי גר',
            ),
            (
              nikud: MarkVisibility.show,
              teamim: TeamimVisibility.hide,
              text: 'יָדֹעַ תֵּדַע כִּי גֵר',
            ),
            (
              nikud: MarkVisibility.hide,
              teamim: TeamimVisibility.show,
              text: 'יד֨ע תד֜ע כי־ג֣ר',
            ),
            (
              nikud: MarkVisibility.show,
              teamim: TeamimVisibility.followNikud,
              text: original,
            ),
          ]) {
            harness.bloc.emitLoaded(
              loaded.copyWith(
                displayOverrides: loaded.displayOverrides.withSlot(
                  TextDisplaySlot.root,
                  TextDisplayPatch(nikud: mode.nikud, teamim: mode.teamim),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(shownText(), mode.text);
          }
          expect(repository.requests, hasLength(1));
          expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
          expect(harness.bloc.reportedResultLines, [
            {0},
          ]);
        },
        skip: !engineReady,
      );
    }
  }

  testWidgets(
    'תוצאת מנוע שנמשכת לשורה הבאה נספרת פעם אחת ומסמנת את שתי השורות',
    (tester) async {
      final repository = _RecordingSearchRepository(
        results: [
          _result(
            title: 'בראשית',
            reference: 'פרק טו',
            segment: 0,
            text: 'ידע <font color=red>תדע</font><br>כי־גר יהיה',
            continuesToNextLine: true,
          ),
        ],
      );

      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע כי',
        searchDistance: 1,
        bookTitle: 'בראשית',
        content: const ['ויאמר לאברם ידע תדע', 'כי־גר יהיה זרעך'],
      );

      await harness.settle();

      expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
      expect(harness.bloc.reportedResultLines.last, {0, 1});
    },
    skip: !engineReady,
  );

  testWidgets('חיפוש מקומי מוצא ביטוי שנמשך לשורה הבאה ומסמן את שתי השורות', (
    tester,
  ) async {
    final harness = await pumpSearchView(
      tester,
      searchRepository: _RecordingSearchRepository(results: const []),
      initialQuery: 'ובין המים ויאמר',
      content: const [
        'ויבדל בין המים אשר מתחת לרקיע ובין המים',
        '(ג) ויאמר אלהים יקוו המים',
      ],
    );

    await harness.settle();

    expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
    expect(harness.bloc.reportedResultLines.last, {0, 1});
  }, skip: !engineReady);

  testWidgets(
    'כשל בזיהוי הספר מציג שגיאה, ואינו משאיר את החלונית במצב "מחפש"',
    (tester) async {
      // הספר עדיין נטען (ה-state אינו TextBookLoaded) ולכן אין ממה לבנות את
      // זיהוי הספר. לפני התיקון החלונית הציגה "אין תוצאות".
      final repository = _RecordingSearchRepository(
        results: [_result(title: 'ספר בדיקה', reference: 'קטע א', segment: 0)],
      );

      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע זרעך',
        searchDistance: 2,
        bookLoaded: false,
      );

      await harness.settle();

      expect(repository.requests, isEmpty);
      expect(find.text(LibraryMessages.searchError), findsWidgets);
      expect(find.text('אין תוצאות'), findsNothing);
      expect(
        find.byType(LinearProgressIndicator),
        findsNothing,
        reason: 'החלונית לא אמורה להישאר במצב "מחפש"',
      );

      // הספר נטען — חיפוש נוסף מנסה שוב ומצליח.
      harness.bloc.emitLoaded(_loadedState());
      await tester.pump();
      await harness.type('תדע זרעך ');
      await harness.settle();

      expect(repository.requests, hasLength(1));
      expect(find.text('קטע א'), findsOneWidget);
      expect(find.text(LibraryMessages.searchError), findsNothing);
    },
    skip: !engineReady,
  );

  testWidgets('`/…/` רץ במתאם של המנוע על שורות הספר, גם כשיש תוספות', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    var simpleRunnerCalls = 0;

    await pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: '/מו?שה/',
      searchDistance: 3,
      content: const ['ויאמר משה אל מושה', 'ומשהו אחר'],
      simpleSearchRunner: (content, query) async {
        simpleRunnerCalls++;
        return const [];
      },
    ).then((harness) => harness.settle());

    expect(simpleRunnerCalls, 0);
    expect(repository.requests, isEmpty);
    // שתי ההופעות באותו קטע מוצגות בשורה אחת (issue #3083).
    expect(find.text('נמצאו 2 הופעות במקום אחד'), findsOneWidget);
  }, skip: !engineReady);

  group('מצב החיפוש המשותף לחלוניות (issue #1692)', () {
    setUp(() => InBookSearchPreferences.saveWholeWord(false));
    tearDown(() => InBookSearchPreferences.saveWholeWord(false));

    Future<List<TextSearchResult>> noResults(List<String> _, String _) async =>
        const [];

    testWidgets('מתג מילים שלמות נשמר ומבטל את ההורשה מתוצאה גלובלית', (
      tester,
    ) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'שמים',
        searchOrigin: InBookSearchOrigin.globalResult,
        simpleSearchRunner: noResults,
      );
      await harness.settle();

      await tester.tap(find.byIcon(OtzariaIcons.alef_mix_24_regular));
      await harness.settle();

      expect(find.byIcon(OtzariaIcons.alef_24_regular), findsOneWidget);
      expect(InBookSearchPreferences.loadWholeWord(), isTrue);
      final update = harness.bloc.searchTextUpdates.last;
      expect(update.searchOrigin, InBookSearchOrigin.inBook);
      expect(update.searchWholeWord, isTrue);
      expect(repository.requests, isEmpty);
    });

    testWidgets('השאילתה מתוצאה גלובלית נושאת את מקורה רק עד שנערכת', (
      tester,
    ) async {
      SearchDefaults.saveModeDefault(SearchMode.advanced);
      SearchDefaults.saveDistanceDefault(9, mode: SearchMode.advanced);
      SearchDefaults.saveModeDefault(
        SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      SearchDefaults.saveDistanceDefault(
        3,
        mode: SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      final harness = await pumpSearchView(
        tester,
        searchRepository: _RecordingSearchRepository(results: const []),
        initialQuery: 'שמים',
        searchDistance: 5,
        searchOrigin: InBookSearchOrigin.globalResult,
        simpleSearchRunner: noResults,
      );
      await harness.settle();
      // ניקוד ורווחים בקצוות אינם עריכה של השאילתה.
      await harness.type(' שָׁמַיִם ');
      await harness.settle();
      expect(
        harness.bloc.searchTextUpdates.last.searchOrigin,
        InBookSearchOrigin.globalResult,
      );
      expect(harness.bloc.searchTextUpdates.last.searchDistance, 5);

      await harness.type('ארץ');
      await harness.settle();
      expect(
        harness.bloc.searchTextUpdates.last.searchOrigin,
        InBookSearchOrigin.inBook,
      );
      expect(harness.bloc.searchTextUpdates.last.searchMode, SearchMode.exact);
      expect(harness.bloc.searchTextUpdates.last.searchDistance, 3);
      expect(SearchDefaults.loadModeDefault(), SearchMode.advanced);
    });

    testWidgets('איפוס מבטל את ההורשה ומשאיר את מתג מילים שלמות', (
      tester,
    ) async {
      await InBookSearchPreferences.saveWholeWord(true);
      final harness = await pumpSearchView(
        tester,
        searchRepository: _RecordingSearchRepository(results: const []),
        initialQuery: 'שמים',
        searchOrigin: InBookSearchOrigin.globalResult,
        simpleSearchRunner: noResults,
      );
      await harness.settle();

      await tester.tap(find.byIcon(FluentIcons.dismiss_24_regular));
      await harness.settle();

      final update = harness.bloc.searchTextUpdates.last;
      expect(update.text, isEmpty);
      expect(update.searchOrigin, InBookSearchOrigin.inBook);
      expect(update.searchWholeWord, isTrue);
      expect(InBookSearchPreferences.loadWholeWord(), isTrue);
    });

    testWidgets('שאילתה חיצונית קוראת מחדש את ההעדפה שהשתנתה בטאב אחר', (
      tester,
    ) async {
      final harness = await pumpSearchView(
        tester,
        searchRepository: _RecordingSearchRepository(results: const []),
        initialQuery: 'שמים',
        simpleSearchRunner: noResults,
      );
      await harness.settle();
      expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);

      await InBookSearchPreferences.saveWholeWord(true);
      await harness.rebuildFromBloc('ארץ', 0, SearchMatchPolicy.standard);
      await harness.settle();

      expect(find.byIcon(OtzariaIcons.alef_24_regular), findsOneWidget);
      expect(harness.bloc.searchTextUpdates.last.searchWholeWord, isTrue);
    });

    testWidgets('חיפוש במנוע מדגיש מילים שלמות גם כשהמתג כבוי', (
      tester,
    ) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע זרעך',
        searchMode: SearchMode.advanced,
        searchDistance: 3,
        simpleSearchRunner: noResults,
      );
      await harness.settle();

      expect(repository.requests, isNotEmpty);
      expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsNothing);
      expect(harness.bloc.searchTextUpdates.last.searchWholeWord, isTrue);
      expect(InBookSearchPreferences.loadWholeWord(), isFalse);
    });
  });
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
