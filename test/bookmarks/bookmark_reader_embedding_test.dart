import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';

import '../helpers/memory_settings_cache.dart';

class _MemoryBookmarkRepository implements BookmarkRepository {
  _MemoryBookmarkRepository(List<Bookmark> bookmarks)
    : rows = bookmarks.map((item) => item.toJson()).toList();

  List<Map<String, dynamic>> rows;

  @override
  Stream<void> get remoteChanges => const Stream<void>.empty();

  @override
  Stream<void> get groupsRemoteChanges => const Stream<void>.empty();

  @override
  Future<List<Bookmark>> loadBookmarks() async =>
      rows.map((row) => Bookmark.fromJson(Map<String, dynamic>.from(row))).toList();

  @override
  Future<List<Bookmark>> mutateBookmarks(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async {
    rows = apply(await loadBookmarks()).map((item) => item.toJson()).toList();
    return loadBookmarks();
  }

  @override
  Future<List<BookmarkGroup>> loadGroups() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CapturingTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _CapturingTabsBloc() : super(const TabsState(tabs: [], currentTabIndex: 0));

  final List<TabsEvent> events = [];

  @override
  void add(TabsEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NavigationBloc extends Cubit<NavigationState>
    implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading));

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Harness {
  _Harness(this.bookmarks, this.tabs, this.navigator, this.repository);

  final BookmarkBloc bookmarks;
  final _CapturingTabsBloc tabs;
  final GlobalKey<NavigatorState> navigator;
  final _MemoryBookmarkRepository repository;
}

ThemeData _theme(String appearance) {
  final seed = appearance == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final brightness = appearance == 'dark' ? Brightness.dark : Brightness.light;
  return AppThemeData.light(
    AppThemeData.createColorScheme(seed, brightness),
    compactMenuMode: false,
    variant: AppThemeVariant.ofSeed(seed),
  );
}

Future<_Harness> _mount(
  WidgetTester tester, {
  required List<Bookmark> bookmarks,
  required Widget child,
  double width = 1600,
  String appearance = 'light',
}) async {
  final repository = _MemoryBookmarkRepository(bookmarks);
  final bloc = BookmarkBloc(repository);
  final tabs = _CapturingTabsBloc();
  final navigation = _NavigationBloc();
  final navigator = GlobalKey<NavigatorState>();
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      for (final event in tabs.events.whereType<OpenOrFocusTab>()) {
        event.tab.dispose();
      }
      await bloc.close();
      await tabs.close();
      await navigation.close();
    }
  });
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<BookmarkBloc>.value(value: bloc),
        BlocProvider<TabsBloc>.value(value: tabs),
        BlocProvider<NavigationBloc>.value(value: navigation),
      ],
      child: MaterialApp(
        navigatorKey: navigator,
        theme: _theme(appearance),
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
            ),
            child: child!,
          ),
        ),
        home: const Scaffold(body: Text('מסך קודם')),
      ),
    ),
  );
  navigator.currentState!.push<void>(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        key: const ValueKey('reader-route'),
        body: child,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(bloc.state.bookmarks, hasLength(bookmarks.length));
  return _Harness(bloc, tabs, navigator, repository);
}

Finder _row(String label, {Finder? within}) => find.ancestor(
  of: within == null
      ? find.text(label)
      : find.descendant(of: within, matching: find.text(label)),
  matching: find.byType(InkWell),
);

Finder _searchField() => find.descendant(
  of: find.byType(ItemsListView),
  matching: find.byType(EditableText),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1600.0]) {
      testWidgets(
        'סימניות מוטמעות שומרות מסלול וזהות: $appearance, רוחב $width',
        (tester) async {
          final book = TextBook(title: 'אותו שם', id: 11);
          final first = Bookmark(
            book: book,
            ref: 'פרק א',
            index: 3,
            label: 'מקום ראשון',
          );
          final second = Bookmark(
            book: book,
            ref: 'פרק ב',
            index: 8,
            label: 'מקום שני',
          );
          final excluded = [
            TextBook(title: book.title, id: 12),
            TextBook(
              title: book.title,
              id: 11,
              source: BookSource.attached('fixture'),
            ),
            TextBook(title: book.title, id: 11, versionTitle: 'מהדורה אחרת'),
            PdfBook(title: book.title, id: 11, path: '/fixture/book.pdf'),
          ];
          var opened = 0;
          final harness = await _mount(
            tester,
            width: width,
            appearance: appearance,
            bookmarks: [
              first,
              second,
              for (var i = 0; i < excluded.length; i++)
                Bookmark(
                  book: excluded[i],
                  ref: 'אחר',
                  index: 3,
                  label: 'מוחרג $i',
                ),
            ],
            child: BookmarkView(
              bookFilter: book,
              closeOnOpen: false,
              onOpened: () => opened++,
              autofocusSearch: false,
            ),
          );
          expect(find.text('מקום ראשון'), findsOneWidget);
          expect(find.text('מקום שני'), findsOneWidget);
          for (var i = 0; i < excluded.length; i++) {
            expect(find.text('מוחרג $i'), findsNothing);
          }
          expect(
            tester.widget<EditableText>(_searchField()).focusNode.hasFocus,
            isFalse,
          );
          await tester.tap(_row('מקום שני'));
          await tester.pump();
          expect(find.byKey(const ValueKey('reader-route')), findsOneWidget);
          expect(harness.navigator.currentState!.canPop(), isTrue);
          final event = harness.tabs.events.single as OpenOrFocusTab;
          final tab = event.tab as TextBookTab;
          expect(bookIdentity(tab.book), bookIdentity(book));
          expect(tab.index, 8);
          expect(tab.highlightWhenVisibleLine, 8);
          expect(event.targetTitle, 'פרק ב');
          expect(event.navigateToPositionIfReused, isTrue);
          expect(opened, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('סימניית PDF מוטמעת שומרת מספר עמוד ומסלול', (tester) async {
    final book = PdfBook(title: 'PDF', path: '/fixture/book.pdf', id: 21);
    final harness = await _mount(
      tester,
      bookmarks: [
        Bookmark(book: book, ref: 'עמוד ז', index: 7, label: 'דף מסומן'),
      ],
      child: BookmarkView(
        bookFilter: book,
        closeOnOpen: false,
        autofocusSearch: false,
      ),
    );
    await tester.tap(_row('דף מסומן'));
    await tester.pump();
    final event = harness.tabs.events.single as OpenOrFocusTab;
    final tab = event.tab as PdfBookTab;
    expect(bookIdentity(tab.book), bookIdentity(book));
    expect(tab.pageNumber, 7);
    expect(event.navigateToPositionIfReused, isTrue);
    expect(harness.navigator.currentState!.canPop(), isTrue);
    expect(find.byKey(const ValueKey('reader-route')), findsOneWidget);
  });

  testWidgets('דיאלוג הסימניות הקיים נסגר בלי לסגור את הקורא', (tester) async {
    final book = TextBook(title: 'ספר', id: 31);
    final bookmark = Bookmark(
      book: book,
      ref: 'מקום',
      index: 4,
      label: 'לפתיחה',
    );
    final harness = await _mount(
      tester,
      bookmarks: [bookmark],
      child: BookmarkView(
        bookFilter: book,
        closeOnOpen: false,
        autofocusSearch: false,
      ),
    );
    showDialog<void>(
      context: tester.element(find.byType(BookmarkView)),
      builder: (_) => BookmarksDialog(bookFilter: book),
    );
    await tester.pumpAndSettle();
    final dialog = find.byType(BookmarksDialog);
    expect(dialog, findsOneWidget);
    final editable = find.descendant(
      of: dialog,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    await tester.tap(_row('לפתיחה', within: dialog));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(find.byKey(const ValueKey('reader-route')), findsOneWidget);
    expect(harness.navigator.currentState!.canPop(), isTrue);
    expect(harness.tabs.events, hasLength(1));
  });

  testWidgets('החלפת זהות ספר מנקה סינון ושומרת סימניות של הספר החדש', (
    tester,
  ) async {
    final first = TextBook(title: 'אותו שם', id: 41);
    final second = TextBook(title: 'אותו שם', id: 42);
    final filter = ValueNotifier<Book>(first);
    addTearDown(filter.dispose);
    await _mount(
      tester,
      bookmarks: [
        Bookmark(book: first, ref: 'א', index: 0, label: 'ראשון'),
        Bookmark(book: second, ref: 'ב', index: 1, label: 'שני'),
      ],
      child: ValueListenableBuilder<Book>(
        valueListenable: filter,
        builder: (_, book, child) => BookmarkView(
          bookFilter: book,
          closeOnOpen: false,
          autofocusSearch: false,
        ),
      ),
    );
    await tester.enterText(_searchField(), 'אינו קיים');
    await tester.pumpAndSettle();
    expect(find.text('לא נמצאו תוצאות'), findsOneWidget);
    filter.value = second;
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(_searchField()).controller.text, isEmpty);
    expect(find.text('שני'), findsOneWidget);
    expect(find.text('ראשון'), findsNothing);
  });

  testWidgets('עריכת תיאור בחלונית נשמרת דרך מאגר הסימניות הקיים', (
    tester,
  ) async {
    final book = TextBook(
      title: 'ספר מצורף',
      id: 51,
      source: BookSource.attached('notes'),
      versionTitle: 'מהדורה א',
    );
    final bookmark = Bookmark(
      book: book,
      ref: 'פרק א',
      index: 6,
      label: 'תיאור קודם',
    );
    final harness = await _mount(
      tester,
      bookmarks: [bookmark],
      child: BookmarkView(
        bookFilter: book,
        closeOnOpen: false,
        autofocusSearch: false,
      ),
    );
    final list = tester.widget<ItemsListView>(find.byType(ItemsListView));
    list.onEdit!(
      tester.element(find.byType(ItemsListView)),
      harness.bookmarks.state.bookmarks.single,
      0,
    );
    await tester.pumpAndSettle();
    final dialog = find.byType(InputDialog);
    expect(dialog, findsOneWidget);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(EditableText)),
      'תיאור אישי שנשמר',
    );
    await tester.tap(find.descendant(of: dialog, matching: find.text('שמור')));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(find.text('תיאור אישי שנשמר'), findsOneWidget);
    final reloaded = BookmarkBloc(harness.repository);
    addTearDown(reloaded.close);
    await tester.pump();
    await tester.pump();
    final restored = reloaded.state.bookmarks.single;
    expect(restored.label, 'תיאור אישי שנשמר');
    expect(restored.index, 6);
    expect(restored.ref, 'פרק א');
    expect(bookIdentity(restored.book), bookIdentity(book));
    expect(restored.bookmarkIdentity, bookmark.bookmarkIdentity);
    expect(harness.navigator.currentState!.canPop(), isTrue);
  });

  testWidgets('צומת חיפוש חיצוני ניתן להחלפה ונשאר בבעלות המארח', (
    tester,
  ) async {
    final first = FocusNode(debugLabel: 'first');
    final second = FocusNode(debugLabel: 'second');
    final current = ValueNotifier(first);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    addTearDown(current.dispose);
    final book = TextBook(title: 'ספר', id: 61);
    await _mount(
      tester,
      bookmarks: [Bookmark(book: book, ref: 'א', index: 0)],
      child: ValueListenableBuilder<FocusNode>(
        valueListenable: current,
        builder: (_, node, child) => BookmarkView(
          bookFilter: book,
          closeOnOpen: false,
          autofocusSearch: false,
          searchFocusNode: node,
        ),
      ),
    );
    expect(tester.widget<EditableText>(_searchField()).focusNode, same(first));
    expect(first.hasFocus, isFalse);
    current.value = second;
    await tester.pump();
    expect(tester.widget<EditableText>(_searchField()).focusNode, same(second));
    second.requestFocus();
    await tester.pump();
    expect(second.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    void listener() {}
    for (final node in [first, second]) {
      expect(() => node.addListener(listener), returnsNormally);
      node.removeListener(listener);
    }
  });
}
