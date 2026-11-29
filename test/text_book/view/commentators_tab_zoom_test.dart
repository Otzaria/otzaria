import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';
import '../../unit/mocks/mock_settings_repository.mocks.dart';

TextBookLoaded _loaded(TextBook book) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['שורה א', 'שורה ב'],
  fontSize: 25,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  testWidgets('זום משנה רק את כרטיסיית המפרשים, גם בשני טאבים של אותו ספר', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final book = TextBook(title: 'חולין');
    final sourceBloc = StubTextBookBloc(_loaded(book));
    final otherSourceBloc = StubTextBookBloc(_loaded(book));
    final tabBloc = StubTextBookBloc(_loaded(book));
    final otherBloc = StubTextBookBloc(_loaded(book));
    final sourceTab = TextBookTab(
      book: book,
      index: 0,
      blocOverride: sourceBloc,
    );
    final otherSourceTab = TextBookTab(
      book: book,
      index: 0,
      blocOverride: otherSourceBloc,
    );
    final tab = CommentatorsTab(sourceTab: sourceTab, blocOverride: tabBloc);
    final other = CommentatorsTab(
      sourceTab: otherSourceTab,
      blocOverride: otherBloc,
    );
    final repository = MockSettingsRepository();
    final firstWrite = Completer<void>();
    final writes = <double>[];
    when(repository.updateCommentatorsFontSize(any)).thenAnswer((invocation) {
      writes.add(invocation.positionalArguments.single as double);
      return writes.length == 1 ? firstWrite.future : Future<void>.value();
    });
    final settings = SettingsBloc(repository: repository);
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      if (!firstWrite.isCompleted) firstWrite.complete();
      try {
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        try {
          await _finishCleanup(
            tester,
            Future.wait([
              settings.close(),
              notes.close(),
              tabBloc.close(),
              otherBloc.close(),
              sourceBloc.close(),
              otherSourceBloc.close(),
            ]),
          );
        } finally {
          tab.dispose();
          other.dispose();
          sourceTab.dispose();
          otherSourceTab.dispose();
        }
      }
    });

    Future<void> show(CommentatorsTab active) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<PersonalNotesBloc>.value(value: notes),
            ],
            child: Scaffold(
              body: CommentatorsTabScreen(
                key: ObjectKey(active),
                tab: active,
                openBookCallback: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    double shownSize() => tester
        .widget<CommentaryListBase>(find.byType(CommentaryListBase))
        .fontSize;

    await show(tab);
    expect(shownSize(), 22);
    await tester.tap(find.byTooltip('הגדל את גודל הטקסט').first);
    await tester.pump();
    await tester.tap(find.byTooltip('הגדל את גודל הטקסט').first);
    await tester.pump();
    expect(shownSize(), 26);
    expect(tab.commentaryFontSizes.regular, 26);
    expect(other.commentaryFontSizes.regular, isNull);
    expect(sourceTab.commentaryFontSizes.regular, isNull);
    expect(settings.state.commentatorsFontSize, 22);
    expect(writes, isEmpty);

    await show(other);
    expect(shownSize(), 22);
    await tester.tap(find.byTooltip('הקטן את גודל הטקסט').first);
    await tester.pump();
    expect(shownSize(), 20);
    expect(other.commentaryFontSizes.regular, 20);
    expect(tab.commentaryFontSizes.regular, 26);

    await show(tab);
    expect(shownSize(), 26);
    expect(writes, isEmpty);
  });

  testWidgets('קיצור חלונית הניווט פותח וסוגר אותה בכרטיסיית המפרשים '
      '(issue #2678)', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'חולין');
    final tabBloc = StubTextBookBloc(_loaded(book));
    final sourceTab = TextBookTab(book: book, index: 0);
    final tab = CommentatorsTab(sourceTab: sourceTab, blocOverride: tabBloc);
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
      await tabBloc.close();
      sourceTab.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    bool paneOpen() =>
        tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen;
    // בלי מפרשים הרשימה פותחת את לשונית הבחירה, ולכן נבדק היפוך המצב.
    final initial = paneOpen();
    final modifier = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    for (final expected in [!initial, initial]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(paneOpen(), expected);
    }
  });

  testWidgets('אפשר לסגור את חלונית הניווט במפרשי טקסט אחרי הקטנת החלון', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'חולין');
    final tabBloc = StubTextBookBloc(
      _loaded(
        book,
      ).copyWith(tableOfContents: [TocEntry(text: 'פרק א', index: 0)]),
    );
    final sourceTab = TextBookTab(book: book, index: 0);
    final tab = CommentatorsTab(sourceTab: sourceTab, blocOverride: tabBloc)
      ..selectedCommentators = const [];
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
      await tabBloc.close();
      sourceTab.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    if (!tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen) {
      await tester.tap(find.byType(NavPanelToggleButton));
      await tester.pumpAndSettle();
    }
    tester.view.physicalSize = const Size(700, 900);
    await tester.pumpAndSettle();
    // מסך צר סוגר את החלונית; הכפתור פותח אותה מעל התוכן וסוגר שוב.
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isFalse,
    );
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isTrue,
    );
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isFalse,
    );
  });

  testWidgets('חיפוש הכותרות קבוע ומתמקד בפתיחה ובחזרה ללשונית הניווט', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'ספר בדיקה');
    final loaded = _loaded(
      book,
    ).copyWith(tableOfContents: [TocEntry(text: 'כותרת א', index: 0)]);
    final tabBloc = StubTextBookBloc(loaded);
    final sourceTab = TextBookTab(book: book, index: 0);
    final tab = CommentatorsTab(sourceTab: sourceTab, blocOverride: tabBloc)
      ..selectedCommentators = const [];
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
      await tabBloc.close();
      sourceTab.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    final navigationField = find.widgetWithText(TextField, 'איתור כותרת...');
    EditableText field() => tester.widget<EditableText>(
      find.descendant(of: navigationField, matching: find.byType(EditableText)),
    );
    expect(navigationField, findsOneWidget);
    expect(field().focusNode.hasFocus, isTrue);
    await tester.enterText(navigationField, 'כותרת');
    await tester.tap(
      find.descendant(
        of: find.byType(NavPanelTabHeader),
        matching: find.text('חיפוש'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ניווט'));
    await tester.pumpAndSettle();
    expect(field().focusNode.hasFocus, isTrue);
    expect(field().controller.text, 'כותרת');
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    expect(field().focusNode.hasFocus, isTrue);
    expect(field().controller.text, 'כותרת');
  });
}

Future<void> _finishCleanup<T>(
  WidgetTester tester,
  Future<T> pending,
) async {
  var done = false;
  Object? error;
  StackTrace? stack;
  pending.then<void>(
    (_) {
      done = true;
    },
    onError: (Object value, StackTrace trace) {
      error = value;
      stack = trace;
      done = true;
    },
  );
  for (var i = 0; i < 500 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(Duration.zero);
  }
  expect(done, isTrue, reason: 'commentary tab fixture did not close');
  if (error != null) Error.throwWithStackTrace(error!, stack!);
}
