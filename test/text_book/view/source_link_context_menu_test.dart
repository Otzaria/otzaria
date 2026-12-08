import 'dart:async';

import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';

Link _source({
  String title = 'בראשית',
  int first = 11,
  int? last,
  BookSource origin = BookSource.official,
  int provenance = 2,
  String type = LinkTypes.source,
}) => Link(
  heRef: '$title כט יא',
  index1: 1,
  path2: title,
  index2: first,
  index2End: last,
  connectionType: type,
  targetSource: origin,
  baseProvenance: provenance,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));
  setUp(
    () => CommentaryService.seedEraCache({
      'בראשית': CommentaryEra.torahShebichtav,
      'שמות': CommentaryEra.torahShebichtav,
      'ציטוט': CommentaryEra.other,
      'd:attached\u0000בראשית': CommentaryEra.torahShebichtav,
    }),
  );
  tearDown(() {
    TargetLineLinksService.resetInstanceForTesting();
    CommentaryService.clearEraCache();
  });

  Future<List<AppContextMenuEntry> Function()> pumpReader(
    WidgetTester tester, {
    required bool combined,
    List<Link> links = const [],
    Future<List<Link>> Function()? loadLinks,
    VoidCallback? onOpenLinksPane,
  }) async {
    const source = 'פירוש על בראשית כט יא';
    final book = TextBook(title: 'ספורנו על בראשית');
    final bloc = _TextBookBloc(
      _loaded(book, source, combined, links: links),
      loadLinks: loadLinks,
    );
    final settings = StubSettingsBloc(SettingsState.initial());
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabs = _TabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final navigation = _NavigationBloc();
    addTearDown(() async {
      await tabs.close();
      await navigation.close();
      await settings.close();
      await notes.close();
      tab.dispose();
    });
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final viewer = combined
        ? CombinedView(
            data: const [source],
            tab: tab,
            textSize: 18,
            showCommentaryAsExpansionTiles: true,
            openBookCallback: (_) {},
            openLeftPaneTab: (_, {searchText}) {},
            onOpenLinksPane: onOpenLinksPane,
          )
        : SimpleTextViewer(
            content: const [source],
            fontSize: 18,
            isMainText: true,
            tab: tab,
            openBookCallback: (_) {},
            onOpenSearch: (_) {},
            onOpenSidebarTab: onOpenLinksPane == null
                ? null
                : (_) => onOpenLinksPane(),
          );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<NavigationBloc>.value(value: navigation),
          ],
          child: Scaffold(body: viewer),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final menuFinder = find
        .descendant(
          of: find.byType(combined ? CombinedView : SimpleTextViewer),
          matching: find.byType(AppContextMenuRegion),
        )
        .first;
    return () => tester
        .widget<AppContextMenuRegion>(menuFinder)
        .menuBuilder(tester.element(menuFinder), tester.getCenter(menuFinder));
  }

  List<AppContextMenuEntry> linkedEntries(List<AppContextMenuEntry> menu) =>
      menu
          .singleWhere((e) => e.label == 'קישורים')
          .childrenBuilder!()
          .where((e) => e.hoverPreviewBuilder != null)
          .toList();
  List<AppContextMenuEntry> directEntries(List<AppContextMenuEntry> menu) =>
      menu.where((e) => e.label?.startsWith('מעבר למקור: ') == true).toList();

  for (final combined in [true, false]) {
    final mode = combined ? 'קריאה רציפה' : 'צורת הדף';
    testWidgets(
      '$mode: מקור יחיד מוצג פעם אחת וחלונית הקישורים ניתנת לפתיחה (6076)',
      (tester) async {
        final source = _source();
        final raw = [source];
        var openedPane = false;
        final entries = await pumpReader(
          tester,
          combined: combined,
          links: raw,
          onOpenLinksPane: () => openedPane = true,
        );
        final menu = entries();
        expect(directEntries(menu), hasLength(1));
        expect(linkedEntries(menu), isEmpty);
        expect(raw, [source]);

        final region = find.byType(AppContextMenuRegion).first;
        await tester.state<AppContextMenuRegionState>(region).showMenu();
        await tester.pumpAndSettle();
        await tester.tap(find.text('קישורים'));
        await tester.pumpAndSettle();
        expect(openedPane, isTrue);
        expect(find.text('פתח קישורים בחלונית צד'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      '$mode: מקור יחיד שנפתר כשהתפריט פתוח פותח חלונית בלחיצה אחת (6076)',
      (tester) async {
        final pending = Completer<List<Link>>();
        var openedPane = false;
        final entries = await pumpReader(
          tester,
          combined: combined,
          loadLinks: () => pending.future,
          onOpenLinksPane: () => openedPane = true,
        );
        entries();
        final region = find.byType(AppContextMenuRegion).first;
        await tester.state<AppContextMenuRegionState>(region).showMenu();
        await tester.pumpAndSettle();
        pending.complete([_source()]);
        await tester.pumpAndSettle();
        await tester.tap(find.text('קישורים'));
        await tester.pumpAndSettle();
        expect(openedPane, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('$mode: רק המקור שנבחר מוסתר; מקור נוסף נשאר (6076)', (
      tester,
    ) async {
      final entries = await pumpReader(
        tester,
        combined: combined,
        links: [
          _source(),
          _source(title: 'שמות', provenance: 0),
        ],
      );
      final menu = entries();
      expect(directEntries(menu).single.label, contains('בראשית'));
      expect(linkedEntries(menu).single.label, contains('שמות'));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$mode: שם זהה ממסד מצורף וטווח אחר נשארים (6076)', (
      tester,
    ) async {
      final entries = await pumpReader(
        tester,
        combined: combined,
        links: [
          _source(),
          _source(origin: BookSource.attached('attached')),
          _source(last: 12),
        ],
      );
      final menu = entries();
      expect(directEntries(menu), hasLength(1));
      expect(linkedEntries(menu), hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$mode: מקור שנטען מאוחר מוסר גם מתפריט שכבר נבנה (6076)', (
      tester,
    ) async {
      final pending = Completer<List<Link>>();
      final entries = await pumpReader(
        tester,
        combined: combined,
        loadLinks: () => pending.future,
      );
      final menu = entries();
      expect(directEntries(menu), isEmpty);
      final deferred = menu
          .singleWhere((e) => e.deferredEntry != null)
          .deferredEntry!;
      pending.complete([_source(), _source(title: 'שמות', provenance: 0)]);
      await tester.pumpAndSettle();
      expect((await deferred)!.label, contains('מעבר למקור: בראשית'));
      expect(linkedEntries(menu).single.label, contains('שמות'));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      '$mode: טעינה מאוחרת אינה מחליפה את זהות המקור שכבר מוצג (6076)',
      (tester) async {
        final pending = Completer<List<Link>>();
        final first = _source(provenance: 0);
        final entries = await pumpReader(
          tester,
          combined: combined,
          links: [first],
          loadLinks: () => pending.future,
        );
        final menu = entries();
        pending.complete([_source(provenance: 0), _source(title: 'שמות')]);
        await tester.pumpAndSettle();
        expect(directEntries(menu).single.label, contains('בראשית'));
        expect(linkedEntries(menu).single.label, contains('שמות'));
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('$mode: ללא פעולה ישירה הקישור נשאר זמין (6076)', (
      tester,
    ) async {
      final entries = await pumpReader(
        tester,
        combined: combined,
        links: [_source(type: 'reference')],
      );
      final menu = entries();
      expect(directEntries(menu), isEmpty);
      expect(linkedEntries(menu).single.label, contains('בראשית'));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

TextBookLoaded _loaded(
  TextBook book,
  String source,
  bool combined, {
  List<Link> links = const [],
}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: [source],
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: !combined,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: {1: links},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0],
  selectedIndex: null,
  searchText: '',
);

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState, {Future<List<Link>> Function()? loadLinks})
    : repository = _TextBookRepository(loadLinks) {
    on<TextBookEvent>((event, emit) {});
  }
  @override
  final TextBookRepository repository;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TextBookRepository implements TextBookRepository {
  _TextBookRepository(this.loadLinks);
  final Future<List<Link>> Function()? loadLinks;
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => await loadLinks?.call() ?? [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  _TabsBloc(super.initialState) {
    on<TabsEvent>((event, emit) {});
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NavigationBloc extends Bloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading)) {
    on<NavigationEvent>((event, emit) {});
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
