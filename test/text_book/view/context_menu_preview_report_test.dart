import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/view/commentator_links_preview.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_target_report.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';

/// issue #8494: ההצצות שבתתי-התפריטים "קישורים" ו"מפרשים" של התפריט הימני
/// מציעות "דווח על יעד הקישור", והדיווח לוכד את ספר המקור ושורת התפריט.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final reported = <LinkTargetReportContext>[];

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    reported.clear();
    ContextMenuUtils.debugShowLinkTargetReport = reported.add;
  });

  tearDown(() => ContextMenuUtils.debugShowLinkTargetReport = null);

  for (final pageShape in [false, true]) {
    group(pageShape ? 'צורת הדף' : 'מפרשים בצד', () {
      testWidgets('הצצת קישור בתת-התפריט "קישורים" מדווחת על הקישור', (
        tester,
      ) async {
        await _pump(tester, pageShape: pageShape);
        final entries = await _menu(tester, 1);
        final item = _entry(entries, 'מקור ראשון');
        final preview = item.hoverPreviewBuilder!(
          _menuContext(tester),
        ) as LinkHoverPreviewContent;

        expect(preview.onReportTarget, isNotNull);
        preview.onReportTarget!();
        await tester.pump();

        final report = reported.single;
        expect(report.sourceBook.title, _bookTitle);
        expect(report.sourceLineIndex, 1);
        expect(report.targetReference, 'מקור ראשון');
      });

      testWidgets('הצצת מפרש בתת-התפריט "מפרשים" מדווחת על הקטע', (
        tester,
      ) async {
        await _pump(tester, pageShape: pageShape);
        final entries = await _menu(tester, 1);
        final commentators = _entry(entries, kParagraphCommentatorsMenuLabel);
        final item = commentators.childrenBuilder!().singleWhere(
          (entry) => entry.label == 'ראשון',
        );
        final preview = item.hoverPreviewBuilder!(
          _menuContext(tester),
        ) as CommentatorLinksPreview;

        final action = preview.reportActionForLink?.call(preview.links.single);
        expect(action, isNotNull);
        action!();
        await tester.pump();

        final report = reported.single;
        expect(report.sourceBook.title, _bookTitle);
        expect(report.sourceLineIndex, 1);
        expect(report.targetReference, 'ראשון');
      });

      testWidgets('ספר אישי: בלי כפתור דיווח בהצצות', (tester) async {
        await _pump(tester, pageShape: pageShape, source: BookSource.user);
        final entries = await _menu(tester, 1);
        final link = _entry(entries, 'מקור ראשון').hoverPreviewBuilder!(
          _menuContext(tester),
        ) as LinkHoverPreviewContent;
        final commentator =
            _entry(entries, kParagraphCommentatorsMenuLabel).childrenBuilder!()
                    .singleWhere((entry) => entry.label == 'ראשון')
                    .hoverPreviewBuilder!(_menuContext(tester))
                as CommentatorLinksPreview;

        expect(link.onReportTarget, isNull);
        expect(
          commentator.reportActionForLink?.call(commentator.links.single),
          isNull,
        );
      });
    });
  }

  test('קישור שיוצא ממקור אחר מדווח עם ספר המקור, לא הספר הפתוח', () {
    final host = Link(
      heRef: 'ברכות ב א',
      index1: 3,
      path2: 'ברכות',
      index2: 12,
      connectionType: 'source',
      targetBookId: 77,
    );
    final sibling = Link(
      heRef: 'תוספות על ברכות ב א',
      index1: 12,
      path2: 'תוספות על ברכות',
      index2: 4,
      connectionType: 'commentary',
    );
    final children = buildParagraphLinksMenuChildren(
      links: [sibling],
      isLoading: false,
      onOpenLink: (_) {},
      reportActionForLink: (link) =>
          ContextMenuUtils.hostedLinkTargetReportAction(
            context: _NoContext(),
            host: host,
            link: link,
            fontSize: 16,
          ),
    );
    expect(children, hasLength(1));
    final action = ContextMenuUtils.hostedLinkTargetReportAction(
      context: _NoContext(),
      host: host,
      link: sibling,
      fontSize: 16,
    );
    action!();

    final report = reported.single;
    expect(report.sourceBook.title, 'ברכות');
    expect(report.sourceBook.id, 77);
    expect(report.sourceLineIndex, 11);
    expect(report.targetReference, 'תוספות על ברכות ב א');
  });
}

const _bookTitle = 'ספר בדיקת דיווח מהתפריט';

const _content = ['<h2>פרק ראשון</h2>', 'תחילת הפרק', 'המשך הפרק'];

class _NoContext extends Fake implements BuildContext {}

Future<void> _pump(
  WidgetTester tester, {
  required bool pageShape,
  BookSource source = BookSource.official,
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final book = TextBook(title: _bookTitle, source: source);
  final bloc = _QuietBloc(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: _content,
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: const [],
      commentatorGroups: const [
        CommentatorGroup(title: 'מפרשים', commentators: ['ראשון']),
      ],
      availableCommentators: const ['ראשון'],
      commentatorsLoaded: true,
      links: const [],
      visibleLinks: const [],
      linksByLine: {
        2: [
          Link(
            heRef: 'מקור ראשון',
            index1: 2,
            path2: 'מקור ראשון',
            index2: 1,
            connectionType: 'reference',
          ),
        ],
      },
      tableOfContents: [TocEntry(text: 'פרק ראשון', index: 0, level: 2)],
      removeNikud: false,
      visibleIndices: const [0],
      selectedIndex: null,
      searchText: '',
    ),
    _Repository(),
  );
  final settingsBloc = StubSettingsBloc(SettingsState.initial());
  final notesBloc = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final tab = TextBookTab(book: book, index: 0);

  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    tab.dispose();
    await bloc.close();
    await settingsBloc.close();
    await notesBloc.close();
  });

  final viewer = pageShape
      ? SimpleTextViewer(
          content: _content,
          fontSize: 18,
          openBookCallback: (opened) => opened.dispose(),
          isMainText: true,
          onOpenCommentatorsPane: () {},
          onOpenCommentatorsPaneWithFilter: () {},
          onOpenSidebarTab: (_) {},
        )
      : CombinedView(
          data: _content,
          openBookCallback: (opened) => opened.dispose(),
          openLeftPaneTab: (_, {searchText}) {},
          textSize: 18,
          showCommentaryAsExpansionTiles: false,
          onOpenCommentatorsPane: () {},
          onOpenCommentatorsPaneWithFilter: () {},
          onOpenLinksPane: () {},
          tab: tab,
        );

  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: Scaffold(body: viewer),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

BuildContext _menuContext(WidgetTester tester) =>
    tester.element(find.byType(AppContextMenuRegion).first);

Future<List<AppContextMenuEntry>> _menu(WidgetTester tester, int index) async {
  final finder = find.byType(AppContextMenuRegion).at(index);
  List<AppContextMenuEntry> build() {
    final region = tester.widget<AppContextMenuRegion>(finder);
    return region.menuBuilder(tester.element(finder), tester.getCenter(finder));
  }

  build();
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
  return build();
}

AppContextMenuEntry _entry(List<AppContextMenuEntry> entries, String label) {
  AppContextMenuEntry? find(List<AppContextMenuEntry> entries) {
    for (final entry in entries) {
      if (entry.label == label) return entry;
      final children = entry.children ?? entry.childrenBuilder?.call();
      if (children == null) continue;
      final found = find(children);
      if (found != null) return found;
    }
    return null;
  }

  return find(entries) ?? (throw StateError('לא נמצאה פעולה: $label'));
}

class _QuietBloc extends TextBookBloc {
  _QuietBloc(TextBookLoaded loaded, TextBookRepository repository)
    : super(
        initialState: TextBookInitial.named(loaded.book, 0, false, const []),
        repository: repository,
      ) {
    emit(loaded);
  }

  @override
  void add(TextBookEvent event) {}
}

class _Repository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => [
    if (startIndex <= 1 && endIndex >= 1)
      Link(
        heRef: 'ראשון',
        index1: 2,
        path2: 'ראשון',
        index2: 7,
        connectionType: 'commentary',
      ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
