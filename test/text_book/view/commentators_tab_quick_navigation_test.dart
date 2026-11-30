import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/view/commentators_tab_top_bar.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';
import '../../unit/mocks/mock_settings_repository.mocks.dart';

class _LoadingBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _LoadingBloc(TextBook book)
    : super(TextBookInitial.named(book, 0, false, const [])) {
    on<TextBookEvent>((event, emit) {
      if (event is LoadContent) emit(_loaded(book));
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TextBookLoaded _loaded(TextBook book) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const [
    '<h2>פרק א</h2>',
    'פסקה א',
    'פסקה ב',
    '<h2>פרק ב</h2>',
    'פסקה ג',
    'פסקה ד',
  ],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const ['בחירת המקור'],
  commentatorGroups: const [
    CommentatorGroup(title: 'ראשונים', commentators: ['רש"י', 'רמב"ן']),
    CommentatorGroup(title: 'אחרונים', commentators: ['מהרש"א']),
  ],
  availableCommentators: const ['רש"י', 'רמב"ן', 'מהרש"א'],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: [
    TocEntry(text: 'פרק א', index: 0, level: 2),
    TocEntry(text: 'פרק ב', index: 3, level: 2),
  ],
  removeNikud: false,
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() complete, {
  required String reason,
}) async {
  final elapsed = Stopwatch()..start();
  while (!complete() && elapsed.elapsed < const Duration(seconds: 5)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(complete(), isTrue, reason: reason);
}

Future<void> _settleFiles(WidgetTester tester) async {
  var settled = false;
  final pending = PerBookSettings.settle().then((_) => settled = true);
  await _waitFor(
    tester,
    () => settled,
    reason: 'Per-book file operations did not complete',
  );
  await pending;
  await tester.pump();
}

Future<CommentatorsTab> _show(
  WidgetTester tester,
  TextBook book, {
  double width = 1600,
  List<String>? selected = const ['מהרש"א', 'רמב"ן', 'רש"י'],
  bool applyBookSelection = false,
  bool settleFiles = true,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = TextBookTab(
    book: book,
    index: 0,
    blocOverride: StubTextBookBloc(_loaded(book)),
  );
  final bloc = _LoadingBloc(book);
  final tab = CommentatorsTab(sourceTab: source, blocOverride: bloc)
    ..selectedCommentators = selected
    ..applyBookSelection = applyBookSelection;
  final settings = SettingsBloc(repository: MockSettingsRepository());
  final notes = StubPersonalNotesBloc();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    tab.dispose();
    source.dispose();
    await settings.close();
    await notes.close();
  });
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(1.3),
          ),
          child: child!,
        ),
      ),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
        ],
        child: Scaffold(
          body: CommentatorsTabScreen(
            key: ObjectKey(tab),
            tab: tab,
            openBookCallback: (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  if (settleFiles) await _settleFiles(tester);
  expect(find.byType(CommentaryListBase), findsOneWidget);
  return tab;
}

Future<void> _tapAction(WidgetTester tester, String label) async {
  final button = find.byTooltip(label).hitTestable();
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button.first);
  } else {
    await tester.tap(find.byTooltip('עוד פעולות'));
    await tester.pumpAndSettle();
    final item = find.text(label).last;
    await tester.ensureVisible(item);
    await tester.tap(item);
  }
  await tester.pumpAndSettle();
}

void main() {
  late Directory root;
  String? previousRoot;

  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));
  setUp(() async {
    previousRoot = AppPaths.cachedDataRootPath;
    root = await Directory.systemTemp.createTemp('commentators-quick-actions');
    AppPaths.debugOverrideDataRootPath(root.path);
  });
  tearDown(() async {
    await PerBookSettings.settle();
    AppPaths.debugOverrideDataRootPath(previousRoot);
    await root.delete(recursive: true);
  });

  for (final width in [360.0, 1600.0]) {
    testWidgets('דלג למקום חוזר מחיפוש, ממקד ומנווט ברוחב $width', (
      tester,
    ) async {
      final tab = await _show(
        tester,
        TextBook(title: 'ספר בדיקה'),
        width: width,
      );
      await _tapAction(tester, 'חיפוש');
      expect(
        tester
            .widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader))
            .controller
            .index,
        2,
      );
      await _tapAction(tester, 'דלג למקום');
      expect(
        tester
            .widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader))
            .controller
            .index,
        0,
      );
      final field = find.widgetWithText(TextField, 'איתור כותרת...');
      EditableText editor() => tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editor().focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'פרק ב');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavTreeTile, 'פרק ב'));
      await tester.pumpAndSettle();
      expect(tab.currentIndex, 3);
      expect(tab.sourceTab.index, 0);

      await tester.tap(find.byType(NavPanelToggleButton));
      await tester.pumpAndSettle();
      await _tapAction(tester, 'דלג למקום');
      expect(editor().controller.text, 'פרק ב');
      expect(editor().focusNode.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  for (final interruption in ['close', 'switch', 'route']) {
    testWidgets('בקשת דלג למקום מתבטלת בזמן המעבר: $interruption', (
      tester,
    ) async {
      await _show(tester, TextBook(title: 'ביטול מיקוד'), width: 360);
      await _tapAction(tester, 'חיפוש');
      final controller = tester
          .widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader))
          .controller;
      tester
          .widget<CommentatorsTabTopBar>(find.byType(CommentatorsTabTopBar))
          .onGoToLocation!();
      expect(controller.index, 0);
      expect(controller.indexIsChanging, isTrue);

      switch (interruption) {
        case 'close':
          tester
              .widget<NavPanelToggleButton>(find.byType(NavPanelToggleButton))
              .onToggle();
        case 'switch':
          controller.animateTo(2);
        case 'route':
          unawaited(
            Navigator.of(tester.element(find.byType(NavPanelTabHeader))).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(
                  body: TextField(
                    key: ValueKey('covering-field'),
                    autofocus: true,
                  ),
                ),
              ),
            ),
          );
      }
      await tester.pumpAndSettle();

      final navigationFields = find.descendant(
        of: find.widgetWithText(
          TextField,
          'איתור כותרת...',
          skipOffstage: false,
        ),
        matching: find.byType(EditableText, skipOffstage: false),
      );
      for (final field in tester.widgetList<EditableText>(navigationFields)) {
        expect(field.focusNode.hasFocus, isFalse);
      }
      if (interruption == 'close') {
        final toggle = tester.widget<NavPanelToggleButton>(
          find.byType(NavPanelToggleButton),
        );
        expect(toggle.isOpen, isFalse);
        toggle.onToggle();
        await tester.pumpAndSettle();
        final field = find.widgetWithText(TextField, 'איתור כותרת...');
        final editor = tester.widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        expect(editor.focusNode.hasFocus, isFalse);
        await _tapAction(tester, 'דלג למקום');
        expect(editor.focusNode.hasFocus, isTrue);
      } else if (interruption == 'switch') {
        expect(controller.index, 2);
      } else {
        final editor = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const ValueKey('covering-field')),
            matching: find.byType(EditableText),
          ),
        );
        expect(editor.focusNode.hasFocus, isTrue);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('מיון מפורש שומר חברים, מקור ובחירה אחרי פתיחה מחדש', (
    tester,
  ) async {
    final book = TextBook(title: 'מיון נשמר');
    final tab = await _show(
      tester,
      book,
      selected: ['מהרש"א', 'לא מסווג', 'רמב"ן', 'רש"י'],
    );
    await _tapAction(tester, 'סדר מפרשים לפי דורות');
    await _settleFiles(tester);
    const expected = ['רש"י', 'רמב"ן', 'מהרש"א', 'לא מסווג'];
    expect(tab.selectedCommentators, expected);
    expect(tab.toJson()['selectedCommentators'], expected);
    expect(
      (tab.sourceTab.bloc.state as TextBookLoaded).activeCommentators,
      ['בחירת המקור'],
    );
    final saved = await tester.runAsync(
      () => TextBookPerBookSettings.load(book),
    );
    expect(saved?.commentatorsTabSelection, expected);
    expect(saved?.activeCommentators, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    final reopened = await _show(
      tester,
      book,
      selected: null,
      applyBookSelection: true,
    );
    expect(reopened.selectedCommentators, expected);
  });

  testWidgets('מיון ממתין לבחירה השמורה ואינו מאבד פעולה מפורשת', (
    tester,
  ) async {
    final book = TextBook(title: 'בחירה ממתינה');
    await tester.runAsync(
      () => TextBookPerBookSettings.saveCommentatorsTabSelection(
        book,
        ['מהרש"א', 'רש"י'],
      ),
    );
    final release = Completer<void>();
    final blocker = PerBookSettings.runLockedForKey(
      PerBookSettings.bookKey(book),
      () => release.future,
    );
    try {
      final tab = await _show(
        tester,
        book,
        selected: null,
        applyBookSelection: true,
        settleFiles: false,
      );
      await _tapAction(tester, 'סדר מפרשים לפי דורות');
      expect(tab.selectedCommentators, isNull);
      release.complete();
      await _waitFor(
        tester,
        () => tab.selectedCommentators?.first == 'רש"י',
        reason: 'The explicit sort must apply after the saved choice is read',
      );
      await _settleFiles(tester);
      expect(tab.selectedCommentators, ['רש"י', 'מהרש"א']);
      final saved = await tester.runAsync(
        () => TextBookPerBookSettings.load(book),
      );
      expect(saved?.commentatorsTabSelection, ['רש"י', 'מהרש"א']);
    } finally {
      if (!release.isCompleted) release.complete();
      await tester.pump();
      await _settleFiles(tester);
      await blocker;
    }
  });

  testWidgets('שינוי בחירה בזמן ההמתנה הוא הבסיס למיון', (tester) async {
    final book = TextBook(title: 'בחירה חדשה בזמן המתנה');
    await tester.runAsync(
      () => TextBookPerBookSettings.saveCommentatorsTabSelection(
        book,
        ['מהרש"א', 'רש"י'],
      ),
    );
    final release = Completer<void>();
    final blocker = PerBookSettings.runLockedForKey(
      PerBookSettings.bookKey(book),
      () => release.future,
    );
    try {
      final tab = await _show(
        tester,
        book,
        selected: null,
        applyBookSelection: true,
        settleFiles: false,
      );
      await _tapAction(tester, 'סדר מפרשים לפי דורות');
      tester
          .widget<CommentaryListBase>(find.byType(CommentaryListBase))
          .onSelectedCommentatorsOverrideChanged!(['לא מסווג', 'רמב"ן']);
      await tester.pump();
      release.complete();
      await _waitFor(
        tester,
        () => tab.selectedCommentators?.first == 'רמב"ן',
        reason: 'Sort must read the current selection after the pending load',
      );
      await _settleFiles(tester);
      expect(tab.selectedCommentators, ['רמב"ן', 'לא מסווג']);
    } finally {
      if (!release.isCompleted) release.complete();
      await tester.pump();
      await _settleFiles(tester);
      await blocker;
    }
  });

  testWidgets('סגירת הכרטיסייה בזמן המתנת המיון אינה משנה בחירה שמורה', (
    tester,
  ) async {
    final book = TextBook(title: 'מיון אחרי סגירה');
    await tester.runAsync(
      () => TextBookPerBookSettings.saveCommentatorsTabSelection(
        book,
        ['מהרש"א', 'רש"י'],
      ),
    );
    final release = Completer<void>();
    final blocker = PerBookSettings.runLockedForKey(
      PerBookSettings.bookKey(book),
      () => release.future,
    );
    try {
      await _show(
        tester,
        book,
        selected: null,
        applyBookSelection: true,
        settleFiles: false,
      );
      await _tapAction(tester, 'סדר מפרשים לפי דורות');
      await tester.pumpWidget(const SizedBox.shrink());
      release.complete();
      await _settleFiles(tester);
      final saved = await tester.runAsync(
        () => TextBookPerBookSettings.load(book),
      );
      expect(saved?.commentatorsTabSelection, ['מהרש"א', 'רש"י']);
      expect(tester.takeException(), isNull);
    } finally {
      if (!release.isCompleted) release.complete();
      await tester.pump();
      await _settleFiles(tester);
      await blocker;
    }
  });
  testWidgets('callbacks שנלכדו לפני פירוק המסך אינם מפעילים setState', (
    tester,
  ) async {
    await _show(tester, TextBook(title: 'callbacks אחרי פירוק'));
    final bar = tester.widget<CommentatorsTabTopBar>(
      find.byType(CommentatorsTabTopBar),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    bar.onGoToLocation!();
    bar.onSortCommentatorsByEra!();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
