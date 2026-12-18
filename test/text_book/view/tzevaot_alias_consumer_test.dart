import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart'
    show kReadingAnchorAlignment;
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/search_pane_base.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _alias = 'צבקות';
const _sourceWord = '\u05E6\u05D1\u05D0\u05D5\u05EA';
const _content = ['כה אמר $_sourceWord שובו אלי $_sourceWord', _alias];

typedef AliasPaneCapture = Future<void> Function(
  WidgetTester tester,
  GlobalKey boundary,
  String theme,
  int width,
  Map<String, Object?> observations,
);

Future<void> main() => registerAliasPaneTests();

/// Uses the actual pane, search worker, result spans and tap handler. The
/// receiving book bloc and scroll controller record the requested navigation.
Future<void> registerAliasPaneTests({
  bool expectSourceMatches = true,
  AliasPaneCapture? capture,
}) async {
  final engineReady = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadGoldenFonts();
    final readingFont = FontLoader('FrankRuhlCLM')
      ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'))
      ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Bold.ttf'));
    await readingFont.load();
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final themeName in ['light', 'dark', 'white']) {
    for (final width in [360, 1200]) {
      testWidgets('tzevaot actual search pane $themeName width$width RTL1.3', (
        tester,
      ) async {
        final previousPlatform = debugDefaultTargetPlatformOverride;
        final previousShadows = debugDisableShadows;
        final previousWholeWord = InBookSearchPreferences.loadWholeWord();
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        debugDisableShadows = false;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width.toDouble(), 720);
        final bloc = _RecordingBloc(_loadedState());
        final settings = StubSettingsBloc(SettingsState.initial());
        final lines = _RecordingLines();
        final focus = FocusNode();
        final viewKey = GlobalKey<TextBookSearchViewState>();
        final boundary = GlobalKey();
        var closed = 0;
        try {
          await InBookSearchPreferences.saveWholeWord(true);
          DataRepository.instance.library = Future.value(
            Library(categories: const []),
          );
          final brightness = themeName == 'dark'
              ? Brightness.dark
              : Brightness.light;
          final seed = themeName == 'white'
              ? AppSeedColors.white
              : themeName == 'dark'
              ? AppSeedColors.defaultDark
              : AppSeedColors.defaultLight;
          final scheme = AppThemeData.createColorScheme(seed, brightness);
          final theme = brightness == Brightness.dark
              ? AppThemeData.dark(
                  scheme,
                  compactMenuMode: false,
                  variant: AppThemeVariant.ofSeed(seed),
                )
              : AppThemeData.light(
                  scheme,
                  compactMenuMode: false,
                  variant: AppThemeVariant.ofSeed(seed),
                );
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width.toDouble(), 720),
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: MultiBlocProvider(
                    providers: [
                      BlocProvider<TextBookBloc>.value(value: bloc),
                      BlocProvider<SettingsBloc>.value(value: settings),
                    ],
                    child: RepaintBoundary(
                      key: boundary,
                      child: Scaffold(
                        body: TextBookSearchView(
                          key: viewKey,
                          contentLoader: () async => _content,
                          lines: lines,
                          focusNode: focus,
                          closeLeftPaneCallback: () => closed++,
                          initialQuery: '',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.enterText(find.byType(TextField).first, _alias);
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(
              kSearchFieldDebounce + const Duration(milliseconds: 50),
            );
          }
          await tester.pumpAndSettle();
          final results = viewKey.currentState!.searchResults;
          expect(
            results.map((r) => (r.index, r.matchOffset)),
            expectSourceMatches ? [(0, 7), (0, 22), (1, 0)] : [(1, 0)],
            reason: 'The actual pane must preserve source occurrence positions for the typed alias.',
          );
          expect(
            find.text(
              expectSourceMatches
                  ? 'נמצאו 3 הופעות ב־2 מקומות'
                  : 'נמצאו 1 תוצאות',
            ),
            findsOneWidget,
          );
          final rows = find.byType(NavTreeContentRow);
          expect(rows, findsNWidgets(expectSourceMatches ? 2 : 1));
          final highlighted = <String>[];
          for (final text in tester.widgetList<RichText>(
            find.descendant(of: rows, matching: find.byType(RichText)),
          )) {
            text.text.visitChildren((span) {
              if (span is TextSpan &&
                  span.style?.color == scheme.error &&
                  span.style?.fontWeight == FontWeight.bold) {
                highlighted.add(span.text ?? '');
              }
              return true;
            });
          }
          expect(
            highlighted,
            expectSourceMatches ? [_sourceWord, _sourceWord, _alias] : [_alias],
          );
          if (expectSourceMatches) {
            viewKey.currentState!.moveBetweenResults(1);
            await tester.pumpAndSettle();
            expect(lines.requests.last.$1, 0);
            expect(lines.requests.last.$2, closeTo(22 / 27, 0.000001));
          }
          await tester.tap(rows.last);
          await tester.pumpAndSettle();
          expect(bloc.selected.last, 1);
          expect(lines.requests.last, (1, 0.0));
          expect(closed, 1);
          expect(tester.takeException(), isNull);
          final inputRect = tester.getRect(find.byType(TextField).first);
          expect(inputRect.left, greaterThanOrEqualTo(0));
          expect(inputRect.right, lessThanOrEqualTo(width));
          final labels = <Map<String, Object?>>[];
          for (final element
              in find
                  .descendant(of: rows, matching: find.byType(RichText))
                  .evaluate()) {
            final paragraph = element.renderObject! as RenderParagraph;
            final rect = paragraph.localToGlobal(Offset.zero) & paragraph.size;
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(width));
            labels.add({
              'text': (element.widget as RichText).text.toPlainText(),
              'left': rect.left,
              'top': rect.top,
              'width': rect.width,
              'height': rect.height,
              'didExceedMaxLines': paragraph.didExceedMaxLines,
            });
          }
          if (capture != null) {
            await capture(tester, boundary, themeName, width, {
              'query': _alias,
              'sourceMatchesExpected': expectSourceMatches,
              'results': [
                for (final r in results)
                  {
                    'line': r.index,
                    'offset': r.matchOffset,
                    'lineLength': r.lineLength,
                  },
              ],
              'highlightedWords': highlighted,
              'selectedLine': bloc.selected.last,
              'lastScrollFraction': lines.requests.last.$2,
              'closeRequests': closed,
              'labels': labels,
            });
          }
        } finally {
          try {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            final cleaned = await tester.runAsync(() async {
              await bloc.close();
              await settings.close();
              await resetSectionSearchWorkerForTesting();
              await InBookSearchPreferences.saveWholeWord(previousWholeWord);
              return true;
            });
            expect(cleaned, isTrue);
            focus.dispose();
            lines.dispose();
          } finally {
            debugDefaultTargetPlatformOverride = previousPlatform;
            debugDisableShadows = previousShadows;
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          }
        }
      }, skip: !engineReady);
    }
  }
}

class _RecordingBloc extends StubTextBookBloc {
  _RecordingBloc(super.initialState);
  final selected = <int>[];
  @override
  void add(TextBookEvent event) {
    if (event is SelectSearchResult) {
      selected.add(event.index!);
    }
    super.add(event);
  }
}

class _RecordingLines extends LineScrollController {
  final requests = <(int, double)>[];
  @override
  Future<void> scrollToLine(
    int line, {
    double alignment = kReadingAnchorAlignment,
    double intraLineFraction = 0,
    double? Function(int line)? resolveFraction,
    Duration duration = const Duration(milliseconds: 250),
    Curve curve = Curves.ease,
    bool rememberPosition = true,
    String? viewHint,
  }) async {
    requests.add((line, intraLineFraction));
  }
}

TextBookLoaded _loadedState() => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  content: _content,
  showLeftPane: true,
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0, 1],
  selectedIndex: 0,
  searchText: '',
);
