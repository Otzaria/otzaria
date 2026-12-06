import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/reading_toc.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

const _target = 'סימון';
const _content = [
  '<h2>פרק בדיקה</h2>',
  'זו שורת המקור הראשונה',
  'כאן נמצא סימון קצר לבחירה',
  'שורת המקור הבאה נשארת לקריאה',
];

enum _Reader { side, below, page }

class _RecordingBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _RecordingBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {
      if (event is UpdateSelectedIndex) {
        paragraphTaps.add(event.index);
        emit(
          (state as TextBookLoaded).copyWith(
            selectedIndex: event.index,
            clearSelectedIndex: event.index == null,
            selectedIndices: event.index == null ? {} : {event.index!},
          ),
        );
      }
    });
  }

  final paragraphTaps = <int?>[];

  @override
  final TextBookRepository repository = _EmptyLinksRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyLinksRepository implements TextBookRepository {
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

Future<_RecordingBloc> _mount(
  WidgetTester tester,
  _Reader reader, {
  required bool continuous,
}) async {
  tester.view.physicalSize = const Size(900, 650);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final book = TextBook(title: 'בחירת עכבר קצרה');
  final loaded = TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: _content,
    fontSize: 18,
    showSplitView: false,
    showPageShapeView: reader == _Reader.page,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: headerToc(_content),
    visibleIndices: const [0, 1, 2, 3],
    searchText: '',
    supportsContinuousReadingMode: true,
    continuousReadingMode: continuous,
  );
  final bloc = _RecordingBloc(loaded);
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final settings = StubSettingsBloc(SettingsState.initial());
  final tab = TextBookTab(book: book, index: 0);
  final navigation = StubNavigationBloc();
  final tabs = StubTabsBloc(
    const TabsState(tabs: [], currentTabIndex: 0).copyWith(tabs: [tab]),
  );
  addTearDown(bloc.close);
  addTearDown(notes.close);
  addTearDown(settings.close);
  addTearDown(navigation.close);
  addTearDown(tabs.close);
  addTearDown(tab.dispose);

  final Widget view = reader == _Reader.page
      ? SimpleTextViewer(
          content: _content,
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
          tab: tab,
          lines: tab.lines,
        )
      : CombinedView(
          data: _content,
          openBookCallback: (_) {},
          openLeftPaneTab: (_, {searchText}) {},
          textSize: 18,
          showCommentaryAsExpansionTiles: reader == _Reader.below,
          tab: tab,
        );
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('he', 'IL'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('he', 'IL')],
      home: MultiBlocProvider(
        providers: [
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<SettingsBloc>.value(value: settings),
        ],
        child: Scaffold(body: view),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(
    find.byType(ContinuousReadingParagraph),
    continuous ? findsWidgets : findsNothing,
  );
  return bloc;
}

Finder _targetParagraph() => find.byWidgetPredicate(
  (widget) => widget is RichText && widget.text.toPlainText().contains(_target),
);

({Offset start, Offset end}) _shortDragPoints(
  WidgetTester tester, {
  double halfDistance = 2,
}) {
  final paragraph = tester.renderObject<RenderParagraph>(_targetParagraph());
  final offset = paragraph.text.toPlainText().indexOf(_target);
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + 1),
      )
      .single
      .toRect();
  final start = box.center + Offset(halfDistance, 0);
  final end = box.center - Offset(halfDistance, 0);
  expect(paragraph.getPositionForOffset(start).offset, offset);
  expect(paragraph.getPositionForOffset(end).offset, offset + 1);
  return (
    start: paragraph.localToGlobal(start),
    end: paragraph.localToGlobal(end),
  );
}

String _selectedText(WidgetTester tester) {
  final registrar =
      SelectionContainer.maybeOf(
            tester.element(find.byType(SuperSliverList).first),
          )!
          as MultiSelectableSelectionContainerDelegate;
  return registrar.selectables
      .map((selectable) => selectable.getSelectedContent()?.plainText ?? '')
      .join();
}

String? _savedSelectedText(WidgetTester tester) => tester
    .widget<SelectedTextDragRegion>(find.byType(SelectedTextDragRegion).first)
    .selectedText();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  testWidgets(
    'short mouse selection survives a reversal within the pan slop',
    (tester) async {
      final bloc = await _mount(tester, _Reader.side, continuous: false);
      final points = _shortDragPoints(tester, halfDistance: 0.875);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);

      await mouse.down(points.start);
      await tester.pump();
      await mouse.moveTo(points.start + const Offset(1.5, 0));
      await tester.pump();
      await mouse.moveTo(points.start - const Offset(1.5, 0));
      await tester.pump();
      await mouse.moveTo(points.end);
      await tester.pump();
      expect(_selectedText(tester), 'ס');
      expect(_savedSelectedText(tester), 'ס');

      await mouse.up();
      await tester.pump(const Duration(milliseconds: 350));

      expect(_selectedText(tester), 'ס');
      expect(_savedSelectedText(tester), 'ס');
      expect(bloc.paragraphTaps, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final reader in _Reader.values) {
    for (final continuous in [false, true]) {
      testWidgets(
        'short mouse selection survives release: ${reader.name}, '
        'continuous=$continuous (issue #2835)',
        (tester) async {
          final bloc = await _mount(tester, reader, continuous: continuous);
          final points = _shortDragPoints(tester);
          expect((points.end - points.start).distance, 4);
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.down(points.start);
          await tester.pump();
          await mouse.moveTo(points.start + const Offset(-2.5, 0));
          await tester.pump();
          await mouse.moveTo(points.end);
          await tester.pump();
          expect(_selectedText(tester), 'ס');
          expect(_savedSelectedText(tester), 'ס');
          expect(bloc.paragraphTaps, isEmpty);

          await mouse.up();
          await tester.pump(const Duration(milliseconds: 350));

          expect(_savedSelectedText(tester), 'ס');
          expect(
            bloc.paragraphTaps,
            isEmpty,
            reason: 'A real text drag must not dispatch a paragraph tap.',
          );
          expect(_selectedText(tester), 'ס');
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );

      testWidgets(
        'ordinary mouse click still selects its source line: '
        '${reader.name}, continuous=$continuous',
        (tester) async {
          final bloc = await _mount(tester, reader, continuous: continuous);
          final points = _shortDragPoints(tester);
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.down(points.start);
          await mouse.moveBy(const Offset(0.5, 0));
          await mouse.up();
          await tester.pump(const Duration(milliseconds: 350));

          expect(bloc.paragraphTaps, [2]);
          expect(_selectedText(tester), isEmpty);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  }
}
