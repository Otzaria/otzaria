import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/view/commentator_links_preview.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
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
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

import '../../test_helpers/context_menu_description.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final pageShape in [false, true]) {
    group(pageShape ? 'צורת הדף' : 'מפרשים בצד', () {
      testWidgets('לחיצה על פסקה מתוך טווח כותרת בוחרת את הפסקה', (
        tester,
      ) async {
        final fixture = await _pump(
          tester,
          pageShape: pageShape,
          processSelections: true,
        );

        await _tapLine(tester, 0);
        expect(fixture.bloc.loaded.selectedIndex, 0);
        expect(fixture.bloc.loaded.selectedIndices, {0, 1, 2, 3});

        await _tapLine(tester, 1);
        expect(fixture.bloc.loaded.selectedIndex, 1);
        expect(fixture.bloc.loaded.selectedIndices, {1});

        await _tapLine(tester, 1);
        expect(fixture.bloc.loaded.selectedIndices, isEmpty);
      });

      testWidgets('בחירת Ctrl הזהה לטווח כותרת ממשיכה להתבטל בלחיצה רגילה', (
        tester,
      ) async {
        final fixture = await _pump(
          tester,
          pageShape: pageShape,
          processSelections: true,
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        for (final line in [1, 2, 3, 0]) {
          await _tapLine(tester, line);
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        expect(fixture.bloc.loaded.selectedIndex, 0);
        expect(fixture.bloc.loaded.selectedIndices, {0, 1, 2, 3});
        expect(
          fixture.bloc.received.whereType<SelectHeadingSection>(),
          isEmpty,
        );

        await _tapLine(tester, 1);
        expect(fixture.bloc.loaded.selectedIndices, isEmpty);
      });

      testWidgets('תפריט כותרת מציג את ראשון ואחרון ומשאיר את הפרק הבא בחוץ', (
        tester,
      ) async {
        final fixture = await _pump(tester, pageShape: pageShape);
        final entries = await _menu(tester, 0);
        final descriptions = describeContextMenu(entries);

        expect(descriptions, contains(kSectionCommentatorsMenuLabel));
        expect(descriptions, contains('  ראשון'));
        expect(descriptions, contains('  אחרון'));
        expect(descriptions, isNot(contains('  בחוץ')));
        expect(fixture.repository.calls, contains((start: 0, end: 3)));
        expect(
          fixture.repository.calls,
          contains((start: 0, end: 0)),
          reason: 'פעולות מקור ואח מקביל ממשיכות לקבל רק את שורת הכותרת',
        );

        _entry(entries, 'הצג את כל המפרשים על קטע זה').onTap!();
        await tester.pump();
        expect(
          fixture.bloc.received.whereType<SelectHeadingSection>().single.index,
          0,
        );
        expect(
          fixture.bloc.received
              .whereType<UpdateCommentators>()
              .single
              .commentators,
          ['ראשון', 'אחרון'],
        );
      });

      testWidgets('לחיצה מהצצת הכותרת שומרת בחירה שהתעדכנה אחרי הפתיחה', (
        tester,
      ) async {
        final fixture = await _pump(tester, pageShape: pageShape);
        final entries = await _menu(tester, 0);
        final commentators = _entry(entries, kSectionCommentatorsMenuLabel);
        final item = commentators.childrenBuilder!().singleWhere(
          (entry) => entry.label == 'אחרון',
        );
        final preview = item.hoverPreviewBuilder!(
          tester.element(find.byType(AppContextMenuRegion).first),
        ) as CommentatorLinksPreview;
        expect(preview.links.single.index1, 4);
        expect(fixture.bloc.received.whereType<UpdateCommentators>(), isEmpty);

        fixture.bloc.setActiveCommentators(['ראשון', 'אחרון']);
        await tester.pump();
        preview.onOpen();
        expect(
          fixture.bloc.received
              .whereType<UpdateCommentators>()
              .single
              .commentators,
          ['ראשון', 'אחרון'],
        );

        await tester.pumpWidget(const SizedBox.shrink());
        preview.onOpen();
        expect(
          fixture.bloc.received.whereType<UpdateCommentators>(),
          hasLength(1),
        );
      });

      testWidgets('פתיחת חלונית הקישורים בוחרת את הטווח של הכותרת', (
        tester,
      ) async {
        final fixture = await _pump(tester, pageShape: pageShape);
        final entries = await _menu(tester, 0);
        _entry(entries, 'פתח קישורים בחלונית צד').onTap!();
        await tester.pump();

        expect(fixture.linksPaneOpens, 1);
        expect(
          fixture.bloc.received.whereType<SelectHeadingSection>().single.index,
          0,
        );
      });

      testWidgets('תפריט הכותרת נפתח ב־RTL וברוחב 360 עם טקסט מוגדל', (
        tester,
      ) async {
        await _pump(tester, pageShape: pageShape, width: 360, textScale: 1.3);
        await _menu(tester, 0);
        final center = tester.getCenter(
          find.byType(AppContextMenuRegion).first,
        );
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await gesture.addPointer(location: center);
        addTearDown(gesture.removePointer);
        await gesture.down(center);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text(kSectionCommentatorsMenuLabel), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text(kSectionCommentatorsMenuLabel), findsNothing);
      });

      testWidgets('תפריט פסקה רגילה אינו כולל מפרש מהפסקה האחרונה', (
        tester,
      ) async {
        final fixture = await _pump(tester, pageShape: pageShape);
        final entries = await _menu(tester, 1);
        final descriptions = describeContextMenu(entries);

        expect(descriptions, contains(kParagraphCommentatorsMenuLabel));
        expect(descriptions, contains('  ראשון'));
        expect(descriptions, isNot(contains('  אחרון')));
        expect(fixture.repository.calls, [(start: 1, end: 1)]);
        expect(tester.takeException(), isNull);
      });
    });
  }
}

const _content = [
  '<h2>פרק ראשון</h2>',
  'תחילת הפרק',
  '<h3>סעיף פנימי</h3>',
  'סוף הפרק',
  '<h2>פרק שני</h2>',
  'טקסט בפרק הבא',
];

Future<_Fixture> _pump(
  WidgetTester tester, {
  required bool pageShape,
  double width = 900,
  double textScale = 1,
  bool processSelections = false,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final repository = _Repository();
  final book = TextBook(title: 'ספר בדיקת כותרת');
  final bloc = _RecordingBloc(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: _content,
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: const [],
      commentatorGroups: const [
        CommentatorGroup(
          title: 'מפרשים',
          commentators: ['ראשון', 'אחרון', 'בחוץ'],
        ),
      ],
      availableCommentators: const ['ראשון', 'אחרון', 'בחוץ'],
      commentatorsLoaded: true,
      links: const [],
      visibleLinks: const [],
      linksByLine: {
        2: [_reference(2, 'מקור ראשון')],
        4: [_reference(4, 'מקור אחרון')],
        5: [_reference(5, 'מקור מהפרק הבא')],
      },
      tableOfContents: [
        TocEntry(text: 'פרק ראשון', index: 0, level: 2),
        TocEntry(text: 'סעיף פנימי', index: 2, level: 3),
        TocEntry(text: 'פרק שני', index: 4, level: 2),
      ],
      removeNikud: false,
      visibleIndices: const [0],
      selectedIndex: null,
      searchText: '',
    ),
    repository,
    processSelections: processSelections,
  );
  final settingsBloc = StubSettingsBloc(SettingsState.initial());
  final notesBloc = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final tab = TextBookTab(book: book, index: 0);
  final fixture = _Fixture(bloc, repository);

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
          onOpenSidebarTab: (_) => fixture.linksPaneOpens++,
        )
      : CombinedView(
          data: _content,
          openBookCallback: (opened) => opened.dispose(),
          openLeftPaneTab: (_, {searchText}) {},
          textSize: 18,
          showCommentaryAsExpansionTiles: false,
          onOpenCommentatorsPane: () {},
          onOpenCommentatorsPaneWithFilter: () {},
          onOpenLinksPane: () => fixture.linksPaneOpens++,
          tab: tab,
        );

  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
      ),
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
  return fixture;
}

Future<void> _tapLine(WidgetTester tester, int line) async {
  await tester.tap(find.byType(AppContextMenuRegion).at(line));
  await tester.pump(const Duration(milliseconds: 350));
}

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
  for (final entry in entries) {
    if (entry.label == label) return entry;
    final children = entry.children ?? entry.childrenBuilder?.call();
    if (children == null) continue;
    final found = _findEntry(children, label);
    if (found != null) return found;
  }
  throw StateError('לא נמצאה פעולה: $label');
}

AppContextMenuEntry? _findEntry(
  List<AppContextMenuEntry> entries,
  String label,
) {
  for (final entry in entries) {
    if (entry.label == label) return entry;
    final children = entry.children ?? entry.childrenBuilder?.call();
    if (children == null) continue;
    final found = _findEntry(children, label);
    if (found != null) return found;
  }
  return null;
}

Link _reference(int line, String title) => Link(
  heRef: title,
  index1: line,
  path2: title,
  index2: 1,
  connectionType: 'reference',
);

class _Fixture {
  _Fixture(this.bloc, this.repository);

  final _RecordingBloc bloc;
  final _Repository repository;
  int linksPaneOpens = 0;
}

class _RecordingBloc extends TextBookBloc {
  _RecordingBloc(
    TextBookLoaded loaded,
    TextBookRepository repository, {
    required this.processSelections,
  }) : super(
         initialState: TextBookInitial.named(loaded.book, 0, false, const []),
         repository: repository,
       ) {
    emit(loaded);
  }

  final bool processSelections;
  final received = <TextBookEvent>[];

  TextBookLoaded get loaded => state as TextBookLoaded;

  void setActiveCommentators(List<String> titles) =>
      emit(loaded.copyWith(activeCommentators: titles));

  @override
  void add(TextBookEvent event) {
    received.add(event);
    if (processSelections && event is UpdateSelectedIndex) {
      super.add(event);
    }
  }
}

class _Repository implements TextBookRepository {
  final calls = <({int start, int end})>[];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    calls.add((start: startIndex, end: endIndex));
    return [
      for (final (line, title) in [(2, 'ראשון'), (4, 'אחרון'), (5, 'בחוץ')])
        if (line >= startIndex + 1 && line <= endIndex + 1)
          Link(
            heRef: title,
            index1: line,
            path2: title,
            index2: 7,
            connectionType: 'commentary',
          ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
