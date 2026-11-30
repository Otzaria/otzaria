import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:irondash_message_channel/irondash_message_channel.dart';
import 'package:super_native_extensions/src/native/context.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../../../support/golden_fonts.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

const _title = 'ספר בדיקת בחירה';
const _preferenceKey = 'key-selection-quick-actions';
const _content = [
  'ראשון <b>מילה חוזרת</b> בסיום הפסקה',
  'שני מילה חוזרת וגם טקסט נוסף',
  'שלישי מילים אחרות לסיום הבחירה',
];
final _nativeMessages = <String>[];

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  final TextBookRepository repository = _Repository();

  void replace(TextBookLoaded state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends StubTabsBloc {
  _TabsBloc(super.initialState);
  void replace(TabsState state) => emit(state);
}

class _NavigationBloc extends StubNavigationBloc {
  void show(Screen screen) => emit(state.copyWith(currentScreen: screen));
}

class _NotesBloc extends StubPersonalNotesBloc {
  final received = <PersonalNotesEvent>[];

  @override
  void add(PersonalNotesEvent event) {
    received.add(event);
    super.add(event);
  }
}

typedef _Fixture = ({
  _TextBookBloc book,
  _TabsBloc tabs,
  _NavigationBloc navigation,
  SettingsBloc settings,
  _NotesBloc notes,
  TextBookTab tab,
  TextBookTab otherTab,
  SelectionSyncController selectionSync,
});

Future<_Fixture> _pumpReader(
  WidgetTester tester, {
  required bool pageShape,
  bool enabled = true,
  bool excluded = false,
  List<String> content = _content,
}) async {
  await Settings.init(cacheProvider: MemoryCacheProvider());
  final repository = SettingsRepository();
  await repository.loadSettings();
  // The stored key also lets the regression run against the unmodified reader.
  await Settings.setValue(_preferenceKey, enabled);
  final settings = SettingsBloc(
    repository: repository,
    initialSettings: repository.readSettings(),
    ensureFontLoaded: (_) async {},
  );
  expect(settings.state.selectionQuickActions, enabled);
  final book = TextBook(title: _title);
  final state = TextBookLoaded(
    book: book,
    content: content,
    fontSize: 18,
    showLeftPane: false,
    showSplitView: false,
    showPageShapeView: pageShape,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0, 1, 2],
    selectedIndex: null,
    searchText: '',
  );
  final bloc = _TextBookBloc(state);
  final notes = _NotesBloc();
  final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
  final otherTab = TextBookTab(book: TextBook(title: 'ספר אחר'), index: 0);
  final tabs = _TabsBloc(TabsState(tabs: [tab, otherTab], currentTabIndex: 0));
  final navigation = _NavigationBloc();
  final selectionSync = SelectionSyncController();
  tester.view.physicalSize = const Size(1000, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    tab.dispose();
    otherTab.dispose();
    selectionSync.dispose();
    await bloc.close();
    await tabs.close();
    await navigation.close();
    await settings.close();
    await notes.close();
    tester.view.reset();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeData.light(
        AppThemeData.createColorScheme(
          AppSeedColors.defaultLight,
          Brightness.light,
        ),
        compactMenuMode: false,
      ),
      locale: const Locale('he', 'IL'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('he', 'IL')],
      home: MultiBlocProvider(
        providers: [
          RepositoryProvider<SettingsRepository>.value(value: repository),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<NavigationBloc>.value(value: navigation),
        ],
        child: Scaffold(
          body: pageShape
              ? SimpleTextViewer(
                  content: content,
                  fontSize: 18,
                  isMainText: !excluded,
                  bookTitle: excluded ? 'מפרש' : null,
                  tab: tab,
                  selectionSyncController: selectionSync,
                  isPersonalNotesTabActive: true,
                  openBookCallback: (_) {},
                )
              : CombinedView(
                  data: content,
                  openBookCallback: (_) {},
                  openLeftPaneTab: (_, {searchText}) {},
                  textSize: 18,
                  showCommentaryAsExpansionTiles: false,
                  isPreviewMode: excluded,
                  isPersonalNotesTabActive: () => true,
                  selectionSyncController: selectionSync,
                  tab: tab,
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (
    book: bloc,
    tabs: tabs,
    navigation: navigation,
    settings: settings,
    notes: notes,
    tab: tab,
    otherTab: otherTab,
    selectionSync: selectionSync,
  );
}

RenderParagraph _paragraph(WidgetTester tester, bool pageShape, int line) {
  final key = pageShape ? 'html_simple_text_$line' : 'html_${_title}_$line';
  return tester
      .renderObjectList<RenderParagraph>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.bySubtype<RichText>(),
        ),
      )
      .firstWhere((paragraph) => paragraph.text.toPlainText().contains('מילה'));
}

Future<TestGesture> _selectPhrase(
  WidgetTester tester,
  bool pageShape, {
  int line = 0,
  int? endLine,
  PointerDeviceKind kind = PointerDeviceKind.mouse,
}) async {
  final paragraph = _paragraph(tester, pageShape, line);
  final start = paragraph.text.toPlainText().indexOf('מילה חוזרת');
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + 10),
      )
      .map((box) => box.toRect())
      .reduce((a, b) => a.expandToInclude(b));
  final pointer = await tester.startGesture(
    paragraph.localToGlobal(Offset(box.right - 0.1, box.center.dy)),
    kind: kind,
  );
  final last = endLine == null
      ? paragraph
      : _paragraph(tester, pageShape, endLine);
  final lastStart = last.text.toPlainText().indexOf('מילה חוזרת');
  final lastBox = last
      .getBoxesForSelection(
        TextSelection(baseOffset: lastStart, extentOffset: lastStart + 10),
      )
      .map((box) => box.toRect())
      .reduce((a, b) => a.expandToInclude(b));
  await pointer.moveTo(
    last.localToGlobal(Offset(lastBox.left + 0.1, lastBox.center.dy)),
  );
  await tester.pump();
  return pointer;
}

String? _selectedText(WidgetTester tester) => tester
    .widget<SelectedTextDragRegion>(find.byType(SelectedTextDragRegion).first)
    .selectedText();

Future<void> _openQuickActions(
  WidgetTester tester,
  bool pageShape, {
  int line = 0,
  int? endLine,
}) async {
  final pointer = await _selectPhrase(
    tester,
    pageShape,
    line: line,
    endLine: endLine,
  );
  await pointer.up();
  await tester.pumpAndSettle();
  expect(find.text('העתקה'), findsOneWidget);
}

VoidCallback _captureTap(WidgetTester tester, String label) => tester
    .widget<InkWell>(
      find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first,
    )
    .onTap!;

Future<void> _finishAsyncAction(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  setUpAll(() {
    final native = superNativeExtensionsContext as MockMessageChannelContext;
    native.registerMockMethodCallHandler('DataProviderManager', (call) {
      _nativeMessages.add(call.method);
      return call.method == 'registerDataProvider' ? 1 : null;
    });
    native.registerMockMethodCallHandler('DragManager', (call) {
      _nativeMessages.add(call.method);
      if (call.method == 'needsCombinedDragImage') return false;
      if (call.method == 'startDrag') return 1;
      return null;
    });
  });
  setUp(() {
    _nativeMessages.clear();
    ShortcutHelper.isMacForTesting = false;
    BookProtectionRepository.instance.debugRepositoryFor = (_) async => null;
  });
  tearDown(() {
    ShortcutHelper.isMacForTesting = null;
    BookProtectionRepository.instance.debugReset();
    debugSelectedTextCopyHandler = null;
  });

  for (final pageShape in [false, true]) {
    testWidgets(
      '4451 double click offers actions for the selected word ($pageShape)',
      (tester) async {
        await _pumpReader(tester, pageShape: pageShape);
        final paragraph = _paragraph(tester, pageShape, 0);
        final offset = paragraph.text.toPlainText().indexOf('מילה');
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: offset, extentOffset: offset + 4),
            )
            .first
            .toRect();
        final position = paragraph.localToGlobal(box.center);
        await tester.tapAt(position, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(position, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(_selectedText(tester)?.trim(), 'מילה');
        expect(find.text('העתקה'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '4451 a drag on the selection still reaches the native copy path ($pageShape)',
      (tester) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('dev.irondash.engine_context'),
          (_) async => 1,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('dev.irondash.engine_context'),
            null,
          ),
        );
        await _pumpReader(tester, pageShape: pageShape);
        await _openQuickActions(tester, pageShape);
        await tester.pump(const Duration(milliseconds: 600));
        final paragraph = _paragraph(tester, pageShape, 0);
        final offset = paragraph.text.toPlainText().indexOf('מילה חוזרת');
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: offset, extentOffset: offset + 10),
            )
            .first
            .toRect();
        final pointer = await tester.startGesture(
          paragraph.localToGlobal(box.center),
          kind: PointerDeviceKind.mouse,
        );
        await pointer.moveBy(const Offset(30, 0));
        await tester.pump();
        expect(find.text('העתקה'), findsNothing);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        final started = _nativeMessages.contains('startDrag');
        if (started) {
          final native =
              superNativeExtensionsContext as MockMessageChannelContext;
          await native.invokeMethod('DragManager', 'dragSessionDidEnd', {
            'sessionId': 1,
            'dropOperation': 'userCancelled',
          });
          await native.invokeMethod('DragManager', 'releaseDataProvider', 1);
        }
        await pointer.up();
        await tester.pumpAndSettle();
        expect(
          started,
          isTrue,
          reason: 'the toolbar must not consume the press that starts the native drag',
        );
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '4451 opens quick actions only after mouse release ($pageShape)',
      (
        tester,
      ) async {
        await _pumpReader(tester, pageShape: pageShape);
        final pointer = await _selectPhrase(tester, pageShape);
        expect(_selectedText(tester), contains('מילה חוזרת'));
        expect(find.text('העתקה'), findsNothing);
        await pointer.up();
        await tester.pumpAndSettle();
        expect(_selectedText(tester), contains('מילה חוזרת'));
        expect(find.text('העתקה'), findsOneWidget);
        expect(find.text('חיפוש'), findsOneWidget);
        expect(find.text('הערה'), findsOneWidget);
        expect(find.text('העתק כ...'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('4451 disabled preference preserves selection ($pageShape)', (
      tester,
    ) async {
      await _pumpReader(tester, pageShape: pageShape, enabled: false);
      final pointer = await _selectPhrase(tester, pageShape);
      await pointer.up();
      await tester.pumpAndSettle();
      expect(_selectedText(tester), contains('מילה חוזרת'));
      expect(find.text('העתקה'), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets(
      '4451 copy keeps source formatting and note keeps its line ($pageShape)',
      (tester) async {
        final fixture = await _pumpReader(tester, pageShape: pageShape);
        final copied = <({String plainText, String htmlText})>[];
        debugSelectedTextCopyHandler = copied.add;
        await _openQuickActions(tester, pageShape);
        await tester.tap(find.text('העתקה'));
        await _finishAsyncAction(tester);
        expect(copied.single.plainText, 'מילה חוזרת');
        expect(copied.single.htmlText, contains('<b>מילה חוזרת</b>'));
        expect(find.text('העתקה'), findsNothing);

        await _openQuickActions(tester, pageShape, line: 1);
        await tester.tap(find.text('הערה'));
        await _finishAsyncAction(tester);
        final note = fixture.notes.received
            .whereType<StartCreatingPersonalNote>()
            .single;
        expect(note.bookId, _title);
        expect(note.lineNumber, 2);
        expect(note.selectedText, 'מילה חוזרת');
        expect(note.sourceSelectedText, 'מילה חוזרת');
        expect(note.sourceSelectionOffset, 'שני '.length);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '4451 one outside drag replaces the same text at another source ($pageShape)',
      (tester) async {
        final fixture = await _pumpReader(tester, pageShape: pageShape);
        await _openQuickActions(tester, pageShape);
        final oldNote = _captureTap(tester, 'הערה');
        final pointer = await _selectPhrase(tester, pageShape, line: 1);
        expect(find.text('העתקה'), findsNothing);
        expect(_selectedText(tester), 'מילה חוזרת');
        oldNote();
        await _finishAsyncAction(tester);
        expect(
          fixture.notes.received.whereType<StartCreatingPersonalNote>(),
          isEmpty,
        );
        await pointer.up();
        await tester.pumpAndSettle();
        await tester.tap(find.text('הערה'));
        await _finishAsyncAction(tester);
        expect(
          fixture.notes.received
              .whereType<StartCreatingPersonalNote>()
              .single
              .lineNumber,
          2,
        );
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '4451 cross-paragraph copy uses the completed range ($pageShape)',
      (tester) async {
        await _pumpReader(tester, pageShape: pageShape);
        final copied = <({String plainText, String htmlText})>[];
        debugSelectedTextCopyHandler = copied.add;
        await _openQuickActions(tester, pageShape, endLine: 1);
        final selected = _selectedText(tester)!;
        expect(selected, contains('בסיום הפסקה'));
        expect(selected, contains('שני מילה חוזרת'));
        await tester.tap(find.text('העתקה'));
        await _finishAsyncAction(tester);
        expect(copied.single.plainText, selected);
        expect(copied.single.htmlText, contains('<b>מילה חוזרת</b>'));
        expect(copied.single.htmlText, contains('שני מילה חוזרת'));
        expect(copied.single.htmlText, isNot(contains('שלישי')));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('4451 Escape preserves selection and Ctrl+C ($pageShape)', (
      tester,
    ) async {
      await _pumpReader(tester, pageShape: pageShape);
      final copied = <String>[];
      debugSelectedTextCopyHandler = (content) => copied.add(content.plainText);
      await _openQuickActions(tester, pageShape);
      final focus = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('העתקה'), findsNothing);
      expect(_selectedText(tester), 'מילה חוזרת');
      expect(FocusManager.instance.primaryFocus, same(focus));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _finishAsyncAction(tester);
      expect(copied, ['מילה חוזרת']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets(
      '4451 selection changed by keyboard after release does not reopen ($pageShape)',
      (tester) async {
        await _pumpReader(tester, pageShape: pageShape);
        final pointer = await _selectPhrase(tester, pageShape);
        final selected = _selectedText(tester);
        await pointer.up();
        // No frame between release and the keyboard change: the candidate menu
        // still belongs to the earlier mouse range.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(_selectedText(tester), isNot(selected));
        expect(find.text('העתקה'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '4451 cancel during selection does not open actions ($pageShape)',
      (tester) async {
        await _pumpReader(tester, pageShape: pageShape);
        final pointer = await _selectPhrase(tester, pageShape);
        await pointer.cancel();
        await tester.pumpAndSettle();
        expect(find.text('העתקה'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '4451 right click still opens the full context menu ($pageShape)',
      (tester) async {
        await _pumpReader(tester, pageShape: pageShape);
        await _openQuickActions(tester, pageShape);
        final paragraph = _paragraph(tester, pageShape, 0);
        await tester.tapAt(
          paragraph.localToGlobal(const Offset(1, 1)),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('העתקה'), findsOneWidget);
        expect(find.text('העתק כ...'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '4451 scroll dismisses actions and continues scrolling ($pageShape)',
      (tester) async {
        await _pumpReader(
          tester,
          pageShape: pageShape,
          content: [
            ..._content,
            for (var i = 0; i < 70; i++) 'פסקה $i מילים נוספות לגלילה',
          ],
        );
        await _openQuickActions(tester, pageShape);
        final scrollable = tester
            .stateList<ScrollableState>(find.byType(Scrollable))
            .firstWhere((s) => s.position.maxScrollExtent > 0);
        final before = scrollable.position.pixels;
        await tester.sendEventToBinding(
          const PointerScrollEvent(
            position: Offset(500, 400),
            scrollDelta: Offset(0, 120),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('העתקה'), findsNothing);
        expect(scrollable.position.pixels, greaterThan(before));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    for (final change in ['book', 'tab']) {
      testWidgets(
        '4451 $change changed before paint rejects an old action ($pageShape)',
        (tester) async {
          final fixture = await _pumpReader(tester, pageShape: pageShape);
          await _openQuickActions(tester, pageShape);
          if (change == 'book') {
            final loaded = fixture.book.state as TextBookLoaded;
            fixture.book.replace(
              loaded.copyWith(
                book: fixture.otherTab.book,
                contentVersion: loaded.contentVersion + 1,
              ),
            );
          } else {
            fixture.tabs.replace(
              fixture.tabs.state.copyWith(currentTabIndex: 1),
            );
          }
          // The previous menu is still painted; no pump precedes this real tap.
          await tester.tap(find.text('הערה'));
          await _finishAsyncAction(tester);
          expect(
            fixture.notes.received.whereType<StartCreatingPersonalNote>(),
            isEmpty,
          );
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }

    for (final change in ['tab', 'screen', 'book', 'settings', 'commentary']) {
      testWidgets('4451 $change invalidates visible actions ($pageShape)', (
        tester,
      ) async {
        final fixture = await _pumpReader(tester, pageShape: pageShape);
        await _openQuickActions(tester, pageShape);
        final oldNote = _captureTap(tester, 'הערה');
        switch (change) {
          case 'tab':
            fixture.tabs.replace(
              fixture.tabs.state.copyWith(currentTabIndex: 1),
            );
          case 'screen':
            fixture.navigation.show(Screen.library);
          case 'book':
            final loaded = fixture.book.state as TextBookLoaded;
            fixture.book.replace(
              loaded.copyWith(
                book: fixture.otherTab.book,
                contentVersion: loaded.contentVersion + 1,
              ),
            );
          case 'settings':
            fixture.settings.add(const UpdateSelectionQuickActions(false));
          case 'commentary':
            fixture.selectionSync.activate(
              Object(),
              selectionText: 'בחירה במפרש',
            );
        }
        await tester.pumpAndSettle();
        expect(find.text('העתקה'), findsNothing);
        oldNote();
        await _finishAsyncAction(tester);
        expect(
          fixture.notes.received.whereType<StartCreatingPersonalNote>(),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }

    testWidgets(
      '4451 changing tabs before the release frame cancels opening ($pageShape)',
      (tester) async {
        final fixture = await _pumpReader(tester, pageShape: pageShape);
        final pointer = await _selectPhrase(tester, pageShape);
        await pointer.up();
        fixture.tabs.replace(fixture.tabs.state.copyWith(currentTabIndex: 1));
        await tester.pumpAndSettle();
        expect(find.text('העתקה'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '4451 preview and commentary do not gain automatic actions ($pageShape)',
      (tester) async {
        await _pumpReader(tester, pageShape: pageShape, excluded: true);
        final pointer = await _selectPhrase(tester, pageShape);
        await pointer.up();
        await tester.pumpAndSettle();
        expect(_selectedText(tester), contains('מילה חוזרת'));
        expect(find.text('העתקה'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
