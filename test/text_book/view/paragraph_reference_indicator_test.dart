import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/text_book/view/reader_line/reader_paragraph_links.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _content = ['פסקה ראשונה', 'פסקה שנייה', 'פסקה אחרונה'];
final _book = TextBook(title: 'ספר הפניות');
final _lastReference = Link(
  heRef: 'ספר יעד א',
  index1: 3,
  path2: 'ספר יעד.txt',
  index2: 1,
  connectionType: 'reference',
);

class _RecordingBookBloc extends EmittingStubTextBookBloc {
  _RecordingBookBloc(super.initialState);

  final events = <TextBookEvent>[];

  @override
  void add(TextBookEvent event) {
    events.add(event);
    super.add(event);
  }
}

class _Fixture {
  _Fixture(this.bloc);

  final _RecordingBookBloc bloc;
  final openedTabs = <int>[];
}

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final simple in [false, true]) {
    for (final continuous in [false, true]) {
      testWidgets(
        '${simple ? "צורת הדף" : "עיון"}: הפניה בשורה האחרונה מוצגת, רציף=$continuous',
        (tester) async {
          final fixture = await _pump(
            tester,
            simple: simple,
            continuous: continuous,
          );
          expect(find.byTooltip('קישורים לפסקה'), findsOneWidget);
          final paragraph = find.ancestor(
            of: find.byTooltip('קישורים לפסקה'),
            matching: find.byType(ReaderParagraphLinks),
          );
          expect(
            tester.widget<ReaderParagraphLinks>(paragraph).sourceLines,
            continuous ? [0, 1, 2] : [2],
          );
          fixture.bloc.events.clear();
          await tester.tap(find.byTooltip('קישורים לפסקה'));
          await tester.pump();
          expect(fixture.openedTabs, [kLinksTabIndex]);
          final selections = fixture.bloc.events
              .whereType<UpdateSelectedIndex>();
          expect(selections, hasLength(1));
          expect(selections.single, isA<SelectParagraphLinks>());
          expect(
            (selections.single as SelectParagraphLinks).lines,
            continuous ? [0, 1, 2] : [2],
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'טעינת קישורים אינה משנה גאומטריה, צורת הדף=$simple רציף=$continuous',
        (tester) async {
          final commentary = Link(
            heRef: 'פירוש',
            index1: 3,
            path2: 'פירוש.txt',
            index2: 1,
            connectionType: LinkTypes.commentary,
          );
          final fixture = await _pump(
            tester,
            simple: simple,
            continuous: continuous,
            links: [commentary],
            width: 360,
          );
          final paragraphs = find.byType(ReaderParagraphLinks);
          final before = [
            for (final e in paragraphs.evaluate())
              tester.getRect(find.byWidget(e.widget)),
          ];
          expect(before, hasLength(continuous ? 1 : 3));
          expect(find.byTooltip('קישורים לפסקה'), findsNothing);
          final loaded = fixture.bloc.state as TextBookLoaded;
          fixture.bloc.emitState(
            loaded.copyWith(
              links: [_lastReference],
              linksByLine: buildLinksByLineMap([_lastReference]),
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(find.byTooltip('קישורים לפסקה'), findsOneWidget);
          expect(
            [
              for (final e in paragraphs.evaluate())
                tester.getRect(find.byWidget(e.widget)),
            ],
            before,
          );
          if (continuous) {
            final sourceMap = tester.widget<ReaderParagraphLines>(
              find.byType(ReaderParagraphLines),
            );
            expect(sourceMap.lines.map((line) => line.lineIndex), [0, 1, 2]);
            final rendered = tester.renderObject<RenderReaderParagraphLines>(
              find.byType(ReaderParagraphLines),
            );
            expect(rendered.paragraph, isNotNull);
            final text = rendered.paragraph!.text.toPlainText();
            expect([
              for (final line in sourceMap.lines)
                text.substring(line.range.start, line.range.end),
            ], _content);
            expect(text, isNot(contains('קישורים')));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('מפרשים וקישורים מוטבעים אינם מסומנים, צורת הדף=$simple', (
      tester,
    ) async {
      await _pump(
        tester,
        simple: simple,
        continuous: true,
        links: [
          for (final type in [
            LinkTypes.commentary,
            'targum',
            LinkTypes.midrash,
          ])
            Link(
              heRef: type,
              index1: 3,
              path2: '$type.txt',
              index2: 1,
              connectionType: type,
            ),
          Link(
            heRef: 'בתחילה',
            index1: 3,
            path2: 'בתחילה.txt',
            index2: 1,
            connectionType: LinkTypes.reference,
            start: 0,
          ),
          Link(
            heRef: 'בסיום',
            index1: 3,
            path2: 'בסיום.txt',
            index2: 1,
            connectionType: LinkTypes.reference,
            end: 4,
          ),
        ],
      );
      expect(find.byTooltip('קישורים לפסקה'), findsNothing);
    });

    testWidgets('חיווי אינו נוסף לתצוגה מקדימה או למפרש, צורת הדף=$simple', (
      tester,
    ) async {
      await _pump(tester, simple: simple, continuous: false, mainText: false);
      expect(find.byType(ReaderParagraphLinks), findsNothing);
    });

    testWidgets('callback ישן לא פותח הפניות של ספר שהוחלף, צורת הדף=$simple', (
      tester,
    ) async {
      final fixture = await _pump(tester, simple: simple, continuous: true);
      final action = tester
          .widget<AppIconButton>(
            find.descendant(
              of: find.byType(ReaderParagraphLinks),
              matching: find.byType(AppIconButton),
            ),
          )
          .onPressed!;
      fixture.bloc.emitState(
        (fixture.bloc.state as TextBookLoaded).copyWith(
          book: TextBook(title: 'ספר אחר'),
        ),
      );
      fixture.bloc.events.clear();
      action();
      expect(fixture.openedTabs, isEmpty);
      expect(fixture.bloc.events.whereType<UpdateSelectedIndex>(), isEmpty);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    for (final appearance in ['light', 'dark', 'white']) {
      for (final width in [360.0, 1200.0]) {
        testWidgets('כפתור נגיש ב־$appearance רוחב=$width צורת הדף=$simple', (
          tester,
        ) async {
          final fixture = await _pump(
            tester,
            simple: simple,
            continuous: true,
            width: width,
            appearance: appearance,
          );
          final button = find.byTooltip('קישורים לפסקה');
          expect(button.hitTestable(), findsOneWidget);
          final rect = tester.getRect(button);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(width));
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(800));
          final icon = find.descendant(
            of: button,
            matching: find.byType(Icon),
          );
          Focus.of(tester.element(icon)).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(fixture.openedTabs, [kLinksTabIndex]);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}

Future<_Fixture> _pump(
  WidgetTester tester, {
  required bool simple,
  required bool continuous,
  List<Link>? links,
  bool mainText = true,
  double width = 800,
  String appearance = 'light',
}) async {
  final references = links ?? [_lastReference];
  final bookBloc = _RecordingBookBloc(
    TextBookLoaded(
      book: _book,
      showLeftPane: false,
      content: _content,
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: simple,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: references,
      visibleLinks: const [],
      linksByLine: buildLinksByLineMap(references),
      tableOfContents: const [],
      removeNikud: false,
      visibleIndices: const [0, 1, 2],
      selectedIndex: null,
      searchText: '',
      continuousReadingMode: continuous,
    ),
  );
  final fixture = _Fixture(bookBloc);
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final settings = StubSettingsBloc(SettingsState.initial());
  final tab = TextBookTab(book: _book, index: 0);
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await Future.wait([bookBloc.close(), notes.close(), settings.close()]);
    tab.dispose();
  });
  final seed = appearance == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeData.light(
        AppThemeData.createColorScheme(
          seed,
          appearance == 'dark' ? Brightness.dark : Brightness.light,
        ),
        compactMenuMode: false,
        variant: AppThemeVariant.ofSeed(seed),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: child!,
      ),
      locale: const Locale('he', 'IL'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('he', 'IL')],
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<SettingsBloc>.value(value: settings),
        ],
        child: Scaffold(
          body: simple
              ? SimpleTextViewer(
                  content: _content,
                  fontSize: 18,
                  isMainText: mainText,
                  onOpenSidebarTab: fixture.openedTabs.add,
                  openBookCallback: (_) {},
                )
              : CombinedView(
                  data: _content,
                  tab: tab,
                  textSize: 18,
                  showCommentaryAsExpansionTiles: false,
                  isPreviewMode: !mainText,
                  openBookCallback: (_) {},
                  openLeftPaneTab: (_, {searchText}) {},
                  onOpenLinksPane: () => fixture.openedTabs.add(kLinksTabIndex),
                ),
        ),
      ),
    ),
  );
  await tester.pump();
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (SqliteDataProvider.instance.debugIsInitializing) {
    if (DateTime.now().isAfter(deadline)) fail('אתחול מסד הספרייה לא הסתיים');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(tester.takeException(), isNull);
  return fixture;
}
