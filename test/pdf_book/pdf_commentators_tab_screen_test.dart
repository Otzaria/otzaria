import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentary_search_pane.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/pdf_headings.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/pdf_book/view/pdf_commentators_tab_screen.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../helpers/memory_settings_cache.dart';

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _FakeSettingsBloc([SettingsState? initial])
    : super(initial ?? SettingsState.initial()) {
    on<SettingsEvent>((event, _) => events.add(event));
  }

  final events = <SettingsEvent>[];

  void push(SettingsState settings) => emit(settings);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _FakeBookmarkBloc() : super(BookmarkState.initial());

  final addedPages = <int>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #addPdfCommentatorsBookmark) {
      addedPages.add(invocation.namedArguments[#index] as int);
      return true;
    }
    return super.noSuchMethod(invocation);
  }
}

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc()
    : super(
        const PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// מחליף את `pumpAndSettle`: חלונית המפרשים מציגה בזמן טעינה גלגל מסתובב
/// (החלטה 62), והוא לעולם לא "נרגע" — pumpAndSettle נגמר ב-timeout. כאן
/// מקדמים זמן קבוע, שתי שניות, מספיק לאנימציות החלונית ולמעברי הלשוניות.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Widget _wrap(
  Widget child, {
  SettingsState? settings,
  _FakeSettingsBloc? settingsBloc,
}) => MaterialApp(
  home: MultiBlocProvider(
    providers: [
      BlocProvider<SettingsBloc>.value(
        value: settingsBloc ?? _FakeSettingsBloc(settings),
      ),
      BlocProvider<PersonalNotesBloc>.value(
        value: _FakePersonalNotesBloc(),
      ),
    ],
    child: Scaffold(body: child),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  testWidgets('זום מפרשי PDF מקומי לכרטיסייה ושינוי ברירת המחדל חל על כולן', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    )..savedZoom = 1.75;
    addTearDown(sourceTab.dispose);
    final settingsBloc = _FakeSettingsBloc();
    addTearDown(settingsBloc.close);
    final first = PdfCommentatorsTab.of(sourceTab, applyBookSelection: false);
    final second = PdfCommentatorsTab.of(sourceTab, applyBookSelection: false);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final link = Link(
      heRef: 'מפרש בדיקה, קטע א',
      index1: 2,
      path2: '/tmp/מפרש בדיקה.txt',
      index2: 1,
      connectionType: 'COMMENTARY',
    );
    for (final tab in [first, second]) {
      tab.sourceTab
        ..pdfHeadings = PdfHeadings(
          bookTitle: sourceTab.book.title,
          headingsMap: {'פרק א': 1},
        )
        ..linksAreComplete = true
        ..links = [link]
        ..activeCommentators = {'מפרש בדיקה'};
    }
    var active = 0;
    late StateSetter switchTab;

    await tester.pumpWidget(
      _wrap(
        StatefulBuilder(
          builder: (_, setState) {
            switchTab = setState;
            return IndexedStack(
              index: active,
              children: [
                PdfCommentatorsTabScreen(key: ObjectKey(first), tab: first),
                PdfCommentatorsTabScreen(key: ObjectKey(second), tab: second),
              ],
            );
          },
        ),
        settingsBloc: settingsBloc,
      ),
    );
    await _settle(tester);
    double fontSize(PdfCommentatorsTab tab) => tester
        .widget<PdfCommentaryPanel>(
          find.descendant(
            of: find.byKey(ObjectKey(tab), skipOffstage: false),
            matching: find.byType(PdfCommentaryPanel, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .fontSize;
    Finder zoomButton(String tooltip) => find
        .descendant(
          of: find.byKey(ObjectKey(active == 0 ? first : second)),
          matching: find.byTooltip(tooltip),
        )
        .first;

    List<double?> headingSizes(PdfCommentatorsTab tab) => [
      for (final title in ['מפרש בדיקה', link.fallbackDisplayReference])
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(ObjectKey(tab), skipOffstage: false),
                matching: find.text(title, skipOffstage: false),
                skipOffstage: false,
              ),
            )
            .style
            ?.fontSize,
    ];

    expect(fontSize(first), 22);
    expect(fontSize(second), 22);
    expect(headingSizes(first), [20, 18]);
    expect(headingSizes(second), [20, 18]);
    await tester.tap(zoomButton('הגדל את גודל הטקסט'));
    await tester.pump();
    expect(fontSize(first), 25);
    expect(headingSizes(first), [23, 21]);
    await tester.tap(zoomButton('הגדל את גודל הטקסט'));
    await tester.pump();
    expect(fontSize(first), 28);
    expect(fontSize(second), 22);
    expect(headingSizes(first), [26, 24]);
    expect(headingSizes(second), [20, 18]);

    switchTab(() => active = 1);
    await tester.pump();
    await tester.tap(zoomButton('הקטן את גודל הטקסט'));
    await tester.pump();
    expect(fontSize(second), 19);
    expect(fontSize(first), 28);

    settingsBloc.push(settingsBloc.state.copyWith(lineHeight: 2));
    await tester.pump();
    expect(fontSize(first), 28);
    expect(fontSize(second), 19);
    expect(settingsBloc.state.commentatorsFontSize, 22);
    expect(settingsBloc.events, isEmpty);
    expect(sourceTab.savedZoom, 1.75);

    settingsBloc.push(settingsBloc.state.copyWith(commentatorsFontSize: 30));
    await tester.pump();
    expect(fontSize(first), 30);
    expect(fontSize(second), 30);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('שמירת גודל מפרשי PDF', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('pdf-commentary-font-');
      AppPaths.debugOverrideDataRootPath(directory.path);
    });

    tearDown(() async {
      await PerBookSettings.settle();
      AppPaths.debugOverrideDataRootPath(null);
      await directory.delete(recursive: true);
    });

    PdfCommentatorsTab makeTab(PdfBook book) {
      final source = PdfBookTab(book: book, pageNumber: 1)
        ..pdfHeadings = PdfHeadings(
          bookTitle: book.title,
          headingsMap: {book.title: 0},
        )
        ..linksAreComplete = true;
      return PdfCommentatorsTab(
        sourceTab: source,
        disposeSourceTabOnDispose: true,
      );
    }

    double shownSize(WidgetTester tester) => tester
        .widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel))
        .fontSize;

    Future<void> settleSettings(WidgetTester tester) async {
      var settled = false;
      final done = PerBookSettings.settle().then((_) => settled = true);
      for (var attempt = 0; !settled && attempt < 500; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump();
      }
      expect(settled, isTrue, reason: 'פעולות ההגדרות חייבות להסתיים');
      await done;
    }

    for (final enabled in [false, true]) {
      testWidgets('זום ושחזור מכבדים שמירה פר־ספר: $enabled', (tester) async {
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final book = PdfBook(
          title: 'שמירת גודל',
          path: '${directory.path}/book.pdf',
        );
        await tester.runAsync(
          () => PdfBookPerBookSettings(
            zoom: 2.5,
            commentatorsFontSize: 28,
            layoutMode: PdfLayoutMode.bookView,
            activeCommentators: ['רש״י'],
            commentatorsTabSelection: ['תוספות'],
          ).save(book),
        );
        final settings = _FakeSettingsBloc(
          SettingsState.initial().copyWith(enablePerBookSettings: enabled),
        );
        addTearDown(settings.close);
        final tab = makeTab(book);
        addTearDown(tab.dispose);
        try {
          await tester.pumpWidget(
            _wrap(
              PdfCommentatorsTabScreen(key: ObjectKey(tab), tab: tab),
              settingsBloc: settings,
            ),
          );
          await settleSettings(tester);
          expect(shownSize(tester), enabled ? 28 : 22);

          await tester.tap(find.byTooltip('הגדל את גודל הטקסט').first);
          await settleSettings(tester);
          expect(shownSize(tester), enabled ? 31 : 25);
          final stored = await tester.runAsync(
            () => PdfBookPerBookSettings.load(book),
          );
          expect(stored?.commentatorsFontSize, enabled ? 31 : 28);
          expect(stored?.zoom, 2.5);
          expect(stored?.layoutMode, PdfLayoutMode.bookView);
          expect(stored?.activeCommentators, ['רש״י']);
          expect(stored?.commentatorsTabSelection, ['תוספות']);
          expect(settings.events, isEmpty);

          final restored = PdfCommentatorsTab.fromJson(tab.toJson());
          restored.sourceTab
            ..pdfHeadings = tab.sourceTab.pdfHeadings
            ..linksAreComplete = true;
          addTearDown(restored.dispose);
          await tester.pumpWidget(
            _wrap(
              PdfCommentatorsTabScreen(key: ObjectKey(restored), tab: restored),
              settingsBloc: settings,
            ),
          );
          await settleSettings(tester);
          expect(shownSize(tester), enabled ? 31 : 22);

          if (enabled) {
            for (var i = 0; i < 3; i++) {
              await tester.tap(find.byTooltip('הקטן את גודל הטקסט').first);
              await tester.pump();
            }
            await settleSettings(tester);
            expect(shownSize(tester), 22);
            final cleared = await tester.runAsync(
              () => PdfBookPerBookSettings.load(book),
            );
            expect(cleared?.commentatorsFontSize, isNull);
            expect(cleared?.zoom, 2.5);
            expect(cleared?.layoutMode, PdfLayoutMode.bookView);
            expect(cleared?.activeCommentators, ['רש״י']);
            expect(cleared?.commentatorsTabSelection, ['תוספות']);
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await settleSettings(tester);
        }
      });
    }

    testWidgets('זום חסר השפעה בגבול ואיפוס מקומי של מפרשי PDF', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final book = PdfBook(
        title: 'גבול זום ואיפוס',
        path: '${directory.path}/book.pdf',
      );
      final settings = _FakeSettingsBloc(
        SettingsState.initial().copyWith(
          enablePerBookSettings: true,
          commentatorsFontSize: 23,
        ),
      );
      final tab = makeTab(book)..commentatorsFontSize = 40;
      addTearDown(tab.dispose);
      addTearDown(settings.close);
      await tester.runAsync(
        () => PdfBookPerBookSettings(commentatorsFontSize: 31).save(book),
      );
      try {
        await tester.pumpWidget(
          _wrap(PdfCommentatorsTabScreen(tab: tab), settingsBloc: settings),
        );
        await tester.pump();
        await tester.tap(find.byTooltip('הגדל את גודל הטקסט').first);
        await settleSettings(tester);
        expect(shownSize(tester), 40);
        final unchanged = await tester.runAsync(
          () => PdfBookPerBookSettings.load(book),
        );
        expect(unchanged?.commentatorsFontSize, 31);

        final modifier = ShortcutHelper.usesMacModifiers
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
        await tester.sendKeyUpEvent(modifier);
        await settleSettings(tester);
        expect(shownSize(tester), 23);
        expect(settings.events, isEmpty);
        expect(
          await tester.runAsync(() => PdfBookPerBookSettings.load(book)),
          isNull,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await settleSettings(tester);
      }
    });

    testWidgets('בנייה מחודשת בזמן טעינה משחזרת את גודל המפרשים השמור', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final book = PdfBook(
        title: 'בנייה מחודשת בזמן טעינה',
        path: '${directory.path}/book.pdf',
      );
      await tester.runAsync(
        () => PdfBookPerBookSettings(commentatorsFontSize: 30).save(book),
      );
      final gate = Completer<void>();
      final locked = PerBookSettings.runLockedForKey(
        PerBookSettings.bookKey(book),
        () => gate.future,
      );
      final settings = _FakeSettingsBloc(
        SettingsState.initial().copyWith(enablePerBookSettings: true),
      );
      addTearDown(settings.close);
      final tab = makeTab(book);
      addTearDown(tab.dispose);
      Future<void> mount() => tester.pumpWidget(
        _wrap(
          PdfCommentatorsTabScreen(key: ObjectKey(tab), tab: tab),
          settingsBloc: settings,
        ),
      );
      try {
        await mount();
        await tester.pump();
        expect(shownSize(tester), 22);
        await tester.pumpWidget(const SizedBox.shrink());
        await mount();
        await tester.pump();
        expect(shownSize(tester), 22);

        gate.complete();
        await settleSettings(tester);
        await locked;
        expect(shownSize(tester), 30);
        expect(settings.events, isEmpty);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await settleSettings(tester);
        await locked;
      }
    });

    for (final changeDefault in [false, true]) {
      testWidgets(
        'טעינה מאוחרת אינה דורסת ${changeDefault ? 'ברירת מחדל חדשה' : 'זום וחזרה לגודל הפתיחה'}',
        (tester) async {
          tester.view.physicalSize = const Size(1600, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final book = PdfBook(
            title: 'טעינה מאוחרת',
            path: '${directory.path}/book.pdf',
          );
          await tester.runAsync(
            () => PdfBookPerBookSettings(commentatorsFontSize: 34).save(book),
          );
          final gate = Completer<void>();
          final locked = PerBookSettings.runLockedForKey(
            PerBookSettings.bookKey(book),
            () => gate.future,
          );
          final settings = _FakeSettingsBloc(
            SettingsState.initial().copyWith(enablePerBookSettings: true),
          );
          addTearDown(settings.close);
          final tab = makeTab(book);
          addTearDown(tab.dispose);
          try {
            await tester.pumpWidget(
              _wrap(
                PdfCommentatorsTabScreen(tab: tab),
                settingsBloc: settings,
              ),
            );
            await tester.pump();
            expect(shownSize(tester), 22);
            if (changeDefault) {
              settings.push(settings.state.copyWith(commentatorsFontSize: 30));
              await tester.pump();
            } else {
              await tester.tap(find.byTooltip('הגדל את גודל הטקסט').first);
              await tester.pump();
              expect(shownSize(tester), 25);
              await tester.tap(find.byTooltip('הקטן את גודל הטקסט').first);
              await tester.pump();
            }
            expect(shownSize(tester), changeDefault ? 30 : 22);
            gate.complete();
            await settleSettings(tester);
            await locked;
            expect(shownSize(tester), changeDefault ? 30 : 22);
            final stored = await tester.runAsync(
              () => PdfBookPerBookSettings.load(book),
            );
            expect(stored?.commentatorsFontSize, changeDefault ? 34 : null);
            expect(settings.events, isEmpty);
          } finally {
            if (!gate.isCompleted) gate.complete();
            await tester.pumpWidget(const SizedBox.shrink());
            await settleSettings(tester);
            await locked;
          }
        },
      );
    }

    test('שמירות אחרות ואיפוס בחירת מפרשים משמרים את הגודל', () async {
      final book = PdfBook(
        title: 'מיזוג הגדרות',
        path: '${directory.path}/book.pdf',
      );
      await Future.wait([
        PdfBookPerBookSettings(commentatorsFontSize: 28).save(book),
        PdfBookPerBookSettings(
          zoom: 2.5,
          layoutMode: PdfLayoutMode.bookView,
          activeCommentators: ['רש״י'],
          commentatorsTabSelection: ['תוספות'],
        ).save(book),
      ]);
      final saved = await PdfBookPerBookSettings.load(book);
      expect(saved?.commentatorsFontSize, 28);
      expect(saved?.zoom, 2.5);
      expect(saved?.layoutMode, PdfLayoutMode.bookView);
      await PdfBookPerBookSettings.clearActiveCommentators(book);
      await PdfBookPerBookSettings.clearCommentatorsTabSelection(book, [
        'תוספות',
      ]);
      final cleared = await PdfBookPerBookSettings.load(book);
      expect(cleared?.commentatorsFontSize, 28);
      expect(cleared?.zoom, 2.5);
      expect(cleared?.layoutMode, PdfLayoutMode.bookView);
      expect(cleared?.activeCommentators, isNull);
      expect(cleared?.commentatorsTabSelection, isNull);
    });
  });

  testWidgets('כותרת כרטיסיית מפרשי PDF מציינת את הכותרת הנוכחית '
      '(issue #5794)', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'PDF בדיקה': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'PDF בדיקה';

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    expect(find.text('מפרשים על PDF בדיקה'), findsOneWidget);

    sourceTab.currentTitle.value = 'פרק ב';
    await tester.pump();

    expect(find.text('מפרשים על PDF בדיקה, פרק ב'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    sourceTab.pdfHeadings = null;
    sourceTab.currentTitle.value = '';
    sourceTab.pageNumber = 7;
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    expect(find.text('מפרשים על PDF בדיקה, עמוד 7'), findsOneWidget);
  });

  testWidgets('Ctrl+B מוסיף סימניה לעמוד שמפרשיו מוצגים', (tester) async {
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 7,
    );
    addTearDown(sourceTab.dispose);
    final bookmarks = _FakeBookmarkBloc();
    addTearDown(bookmarks.close);
    await tester.pumpWidget(
      _wrap(
        BlocProvider<BookmarkBloc>.value(
          value: bookmarks,
          child: PdfCommentatorsTabScreen(
            tab: PdfCommentatorsTab(sourceTab: sourceTab),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(bookmarks.addedPages, [7]);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('כרטסיית מפרשי PDF מסתנכרנת עם currentTitle של sourceTab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);

    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {
        'פרק א': 1,
        'פרק ב': 10,
      },
    );
    sourceTab.currentTitle.value = 'פרק א';
    sourceTab.currentTextLineNumber = 1;
    sourceTab.currentTextLineNumberEnd = 9;

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);

    await tester.pumpWidget(
      _wrap(PdfCommentatorsTabScreen(tab: tab)),
    );
    await tester.pump();

    // הסנכרון משתקף בטווח השורות שמועבר ל-PdfCommentaryPanel:
    // 'פרק א' מתחיל בשורה 1 (מאפס); החלונית מקבלת את מספור Link.index1 — 2.
    PdfCommentaryPanel panel() =>
        tester.widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel));
    expect(panel().lineStartOverride, 2);

    sourceTab.currentTitle.value = 'פרק ב';
    sourceTab.currentTextLineNumber = 10;
    sourceTab.currentTextLineNumberEnd = 19;
    await tester.pump();

    // הבחירה התעדכנה ל'פרק ב' (שורה 10 מאפס, 11 במספור Link.index1)
    expect(panel().lineStartOverride, 11);
  });

  testWidgets(
    'תצוגת ספר: כותרת משולבת נפתחת על העמוד הראשון ומציגה גם את העמוד השני',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sourceTab = PdfBookTab(
        book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
        pageNumber: 2,
      );
      addTearDown(sourceTab.dispose);

      sourceTab.pdfHeadings = PdfHeadings(
        bookTitle: 'PDF בדיקה',
        headingsMap: {
          'פרק א': 1,
          'פרק ב': 10,
          'פרק ג': 20,
        },
      );
      // כותרת ספירייד משולבת (כפי שנוצרת בתצוגת ספר)
      sourceTab.currentTitle.value = 'פרק ב — פרק ג';

      final tab = PdfCommentatorsTab(sourceTab: sourceTab);

      await tester.pumpWidget(
        _wrap(PdfCommentatorsTabScreen(tab: tab)),
      );
      await tester.pump();

      PdfCommentaryPanel panel() =>
          tester.widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel));

      // לא נופל ל'פרק א' — נבחר העמוד הראשון בספירייד, 'פרק ב' (שורה 10 מאפס,
      // 11 במספור Link.index1 שהחלונית מקבלת)
      expect(panel().lineStartOverride, 11);
      // העמוד השני בספירייד ('פרק ג', שורה 20) נכלל דרך extraLineIndices
      expect(panel().extraLineIndices, contains(21));
    },
  );

  testWidgets('כותרת חוקית עם מקף ארוך אינה מפוצלת בטעות לספירייד', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 3,
    );
    addTearDown(sourceTab.dispose);

    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {
        'שער': 1,
        'שער — מבוא': 30,
        'פרק א': 40,
      },
    );
    // כותרת בודדת חוקית שמכילה מקף ארוך — אינה ספירייד
    sourceTab.currentTitle.value = 'שער — מבוא';

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);

    await tester.pumpWidget(
      _wrap(PdfCommentatorsTabScreen(tab: tab)),
    );
    await tester.pump();

    PdfCommentaryPanel panel() =>
        tester.widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel));

    // נבחרה הכותרת המלאה (שורה 30), לא 'שער' (שורה 1)
    expect(panel().lineStartOverride, 31);
    // אין הוספת עמוד שני — זו כותרת בודדת
    expect(panel().extraLineIndices, isNull);
  });

  testWidgets('ספירייד שכותרתו הראשונה מכילה מקף — מתפצל במקום הנכון', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 2,
    );
    addTearDown(sourceTab.dispose);

    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {
        'שער — מבוא': 10,
        'פרק א': 20,
        'פרק ב': 30,
      },
    );
    // העמוד הראשון בספירייד הוא הכותרת 'שער — מבוא' (מכילה מקף בעצמה)
    sourceTab.currentTitle.value = 'שער — מבוא — פרק א';

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);

    await tester.pumpWidget(
      _wrap(PdfCommentatorsTabScreen(tab: tab)),
    );
    await tester.pump();

    PdfCommentaryPanel panel() =>
        tester.widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel));

    // העמוד הראשון נבחר נכון ('שער — מבוא', שורה 10) ולא פוצל ל'שער'
    expect(panel().lineStartOverride, 11);
    // העמוד השני ('פרק א', שורה 20) נכלל
    expect(panel().extraLineIndices, contains(21));
  });

  testWidgets(
    'כרטסיית מפרשי PDF מציגה "טוען מפרשים..." בזמן טעינת links של sourceTab',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sourceTab = PdfBookTab(
        book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
        pageNumber: 1,
      );
      addTearDown(sourceTab.dispose);

      sourceTab.pdfHeadings = PdfHeadings(
        bookTitle: 'PDF בדיקה',
        headingsMap: {
          'פרק א': 1,
        },
      );
      sourceTab.currentTitle.value = 'פרק א';
      sourceTab.currentTextLineNumber = 1;
      sourceTab.currentTextLineNumberEnd = 9;
      sourceTab.linksLoadingNotifier.value = true;

      final tab = PdfCommentatorsTab(sourceTab: sourceTab);

      await tester.pumpWidget(
        _wrap(PdfCommentatorsTabScreen(tab: tab)),
      );
      await tester.pump();

      expect(find.text('טוען מפרשים...'), findsOneWidget);
      expect(find.text('לא נמצאו מפרשים לקטע הנבחר'), findsNothing);

      sourceTab.linksLoadingNotifier.value = false;
      await tester.pump();

      expect(find.text('לא נמצאו מפרשים לקטע הנבחר'), findsOneWidget);
    },
  );

  for (final isMac in [false, true]) {
    testWidgets(
      '${isMac ? 'Command' : 'Ctrl'}+F פותח את לשונית החיפוש וממקד את השדה',
      (tester) async {
        final previousMacOverride = ShortcutHelper.isMacForTesting;
        ShortcutHelper.isMacForTesting = isMac;
        addTearDown(() => ShortcutHelper.isMacForTesting = previousMacOverride);
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final sourceTab = PdfBookTab(
          book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
          pageNumber: 1,
        );
        addTearDown(sourceTab.dispose);
        final tab = PdfCommentatorsTab(sourceTab: sourceTab);
        await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
        await tester.pump();
        expect(find.byType(NavPanelTabHeader), findsNothing);

        final modifier = ShortcutHelper.usesMacModifiers
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(modifier);
        await _settle(tester);

        expect(
          tester
              .widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader))
              .controller
              .index,
          2,
        );
        expect(
          tester
              .widget<CommentarySearchPane>(find.byType(CommentarySearchPane))
              .focusNode
              .hasFocus,
          isTrue,
        );
      },
    );
  }

  for (final isMac in [false, true]) {
    testWidgets('קיצור ניווט מכבד עריכת חיפוש עברי (macOS: $isMac)', (
      tester,
    ) async {
      ShortcutHelper.isMacForTesting = isMac;
      addTearDown(() => ShortcutHelper.isMacForTesting = null);
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final previousShortcut = Settings.getValue<String>(
        'key-shortcut-toggle-nav-pane',
      );
      addTearDown(
        () => Settings.setValue<String?>(
          'key-shortcut-toggle-nav-pane',
          previousShortcut,
        ),
      );
      await Settings.setValue<String>('key-shortcut-toggle-nav-pane', 'l');
      final sourceTab = PdfBookTab(
        book: PdfBook(title: 'ספר בדיקה', path: '/tmp/book.pdf'),
        pageNumber: 1,
      );
      addTearDown(sourceTab.dispose);
      await tester.pumpWidget(
        _wrap(
          PdfCommentatorsTabScreen(
            tab: PdfCommentatorsTab(sourceTab: sourceTab),
          ),
        ),
      );
      await tester.pump();
      bool paneOpen() =>
          tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen;
      expect(paneOpen(), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL, character: 'ל');
      await _settle(tester);
      expect(paneOpen(), isTrue);

      final modifier = isMac
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      await _settle(tester);
      expect(
        tester
            .widget<CommentarySearchPane>(find.byType(CommentarySearchPane))
            .focusNode
            .hasFocus,
        isTrue,
      );
      for (final shifted in [false, true]) {
        await Settings.setValue<String>(
          'key-shortcut-toggle-nav-pane',
          shifted ? 'shift+l' : 'l',
        );
        if (shifted) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL, character: 'ל');
        if (shifted) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await _settle(tester);
        expect(
          paneOpen(),
          isTrue,
          reason: 'הקלדה בשדה אינה מפעילה קיצור ניווט',
        );
      }
      await Settings.setValue<String>('key-shortcut-toggle-nav-pane', 'meta+l');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await _settle(tester);
      expect(paneOpen(), isFalse, reason: 'קיצור עם modifier פועל גם מתוך שדה');
    });
  }

  testWidgets('קיצור חלונית הניווט פותח וסוגר אותה (issue #2678)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    final modifier = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    for (final expected in [true, false]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
      await _settle(tester);
      expect(
        tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
        expected,
      );
    }
  });

  testWidgets('קיצורי הזום והכותרות פועלים בכרטיסיית מפרשי PDF '
      '(issue #5796)', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'פרק א': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'פרק א';
    final settingsBloc = _FakeSettingsBloc();
    addTearDown(settingsBloc.close);
    await tester.pumpWidget(
      _wrap(
        PdfCommentatorsTabScreen(tab: PdfCommentatorsTab(sourceTab: sourceTab)),
        settingsBloc: settingsBloc,
      ),
    );
    await tester.pump();
    int? lineStart() => tester
        .widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel))
        .lineStartOverride;
    expect(lineStart(), 2);

    Future<void> press(
      LogicalKeyboardKey modifier,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }

    await press(LogicalKeyboardKey.altLeft, LogicalKeyboardKey.pageDown);
    expect(lineStart(), 11);
    await press(LogicalKeyboardKey.altLeft, LogicalKeyboardKey.pageUp);
    expect(lineStart(), 2);

    final ctrl = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await press(ctrl, LogicalKeyboardKey.equal);
    expect(
      tester
          .widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel))
          .fontSize,
      25,
    );
    await press(ctrl, LogicalKeyboardKey.minus);
    expect(
      tester
          .widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel))
          .fontSize,
      22,
    );
    expect(settingsBloc.events, isEmpty);

    // קיצור בלי modifier אינו פועל בזמן הקלדה בשדה החיפוש.
    final previousShortcut = Settings.getValue<String>(
      'key-shortcut-next-toc',
    );
    addTearDown(
      () => Settings.setValue<String?>(
        'key-shortcut-next-toc',
        previousShortcut,
      ),
    );
    await Settings.setValue<String>('key-shortcut-next-toc', 'n');
    await press(ctrl, LogicalKeyboardKey.keyF);
    await _settle(tester);
    expect(ShortcutHelper.isEditingText, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN, character: 'n');
    await tester.pump();
    expect(lineStart(), 2);

    await Settings.setValue<String>('key-shortcut-next-toc', 'alt+pagedown');
    await press(LogicalKeyboardKey.altLeft, LogicalKeyboardKey.pageDown);
    expect(lineStart(), 2);
  });

  testWidgets('חלונית הניווט בעיצוב האחיד: NavSidePanel, כותרת ועץ כרטיסים', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'פרק א': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'פרק א';

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    expect(find.byType(NavSidePanel), findsOneWidget);
    // פתיחת החלונית דרך הכפתור האחיד של כל המסכים.
    await tester.tap(find.byType(NavPanelToggleButton));
    await _settle(tester);

    expect(find.byType(NavPanelTabHeader), findsOneWidget);
    // שורות העץ בעיצוב הספרייה: כרטיס מקובץ + שורת ניווט.
    expect(find.byType(NavTreeGroupCard), findsWidgets);
    expect(find.widgetWithText(NavTreeTile, 'פרק א'), findsOneWidget);
  });

  testWidgets('בחירת כותרת בעץ הניווט שומרת את החיפוש במפרשים', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'פרק א': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'פרק א';
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    await tester.tap(find.byTooltip('חיפוש').first);
    await _settle(tester);
    final searchField = find.widgetWithText(TextField, 'חיפוש במפרשים...');
    await tester.enterText(searchField, 'אמר');
    await _settle(tester);

    await tester.tap(find.text('ניווט'));
    await _settle(tester);
    await tester.tap(find.widgetWithText(NavTreeTile, 'פרק ב'));
    await _settle(tester);

    // המיקוד עבר לשדה הניווט, ולכן PageView רשאי לפרוק את לשונית החיפוש.
    // בודקים שהשאילתה נשמרה כאשר המשתמש חוזר אליה.
    await tester.tap(
      find.descendant(
        of: find.byType(NavPanelTabHeader),
        matching: find.text('חיפוש'),
      ),
    );
    await _settle(tester);
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: searchField,
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      'אמר',
    );
  });

  testWidgets('חיפוש הכותרות מתמקד בפתיחה ובחזרה לניווט ושומר את השאילתה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'כותרת א': 1, 'כותרת ב': 10},
    );
    sourceTab.currentTitle.value = 'כותרת א';
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await _settle(tester);
    await tester.tap(find.byType(NavPanelToggleButton));
    await _settle(tester);
    final navigationField = find.widgetWithText(TextField, 'איתור כותרת');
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
    await _settle(tester);
    await tester.tap(find.text('ניווט'));
    await _settle(tester);
    expect(field().focusNode.hasFocus, isTrue);
    expect(field().controller.text, 'כותרת');
    await tester.tap(find.byType(NavPanelToggleButton));
    await _settle(tester);
    await tester.tap(find.byType(NavPanelToggleButton));
    await _settle(tester);
    expect(field().focusNode.hasFocus, isTrue);
    expect(field().controller.text, 'כותרת');
  });

  // issue #1112 — פערים מול כרטיסיית המפרשים של ספר טקסט.
  group('התאמה לכרטיסיית המפרשים של טקסט (issue #1112)', () {
    PdfBookTab sourceTab() {
      final tab = PdfBookTab(
        book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
        pageNumber: 1,
      );
      tab.pdfHeadings = PdfHeadings(
        bookTitle: 'PDF בדיקה',
        headingsMap: {'פרק א': 1, 'פרק ב': 10},
      );
      tab.currentTitle.value = 'פרק א';
      return tab;
    }

    testWidgets(
      'חלונית מעל התוכן במסך צר: גלילה אינה סוגרת, לחיצה על התוכן סוגרת',
      (
        tester,
      ) async {
        tester.view.physicalSize = const Size(700, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final source = sourceTab();
        addTearDown(source.dispose);

        await tester.pumpWidget(
          _wrap(
            PdfCommentatorsTabScreen(
              tab: PdfCommentatorsTab(sourceTab: source),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byType(NavPanelToggleButton));
        await _settle(tester);
        NavSidePanel panel() =>
            tester.widget<NavSidePanel>(find.byType(NavSidePanel));
        expect(panel().isOpen, isTrue);

        // גלילת המשתמש ברשימת המפרשים, כפי שהיא עולה מהרשימה אל המסך.
        final context = tester.element(find.byType(PdfCommentaryPanel));
        UserScrollNotification(
          metrics: FixedScrollMetrics(
            minScrollExtent: 0,
            maxScrollExtent: 1000,
            pixels: 100,
            viewportDimension: 500,
            axisDirection: AxisDirection.down,
            devicePixelRatio: 1,
          ),
          context: context,
          direction: ScrollDirection.forward,
        ).dispatch(context);
        await _settle(tester);

        expect(panel().isOpen, isTrue, reason: 'גלילה אינה סגירה מפורשת');

        // ההצללה מכסה את המפרשים; לחיצה עליה סוגרת את החלונית.
        await tester.tapAt(const Offset(100, 450));
        await _settle(tester);

        expect(panel().isOpen, isFalse);
      },
    );

    testWidgets('הגדרת רוחב הטקסט חלה על רשימת המפרשים', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = sourceTab();
      source.links = [
        Link(
          heRef: 'מפרש בדיקה',
          index1: 2,
          path2: '/tmp/commentary.txt',
          index2: 0,
          connectionType: 'COMMENTARY',
        ),
      ];
      addTearDown(source.dispose);

      await tester.pumpWidget(
        _wrap(
          PdfCommentatorsTabScreen(tab: PdfCommentatorsTab(sourceTab: source)),
          settings: SettingsState.initial().copyWith(textMaxWidth: 600),
        ),
      );
      await _settle(tester);

      final list = find.descendant(
        of: find.byType(PdfCommentaryPanel),
        matching: find.byType(ScrollablePositionedList),
      );
      expect(
        list,
        findsOneWidget,
      );
      final panelRect = tester.getRect(find.byType(PdfCommentaryPanel));
      // הפריטים בעמודת הטקסט; הרשימה עצמה ברוחב מלא, כדי שגם בשוליים יהיה
      // אפשר לגלול (#6779).
      final items = find.descendant(
        of: list,
        matching: find.byWidgetPredicate(
          (w) => w is ConstrainedBox && w.constraints.maxWidth == 600,
        ),
      );
      expect(items, findsWidgets);
      final listRect = tester.getRect(list);
      for (final item in items.evaluate()) {
        final rect = tester.getRect(find.byWidget(item.widget));
        expect(rect.width, lessThanOrEqualTo(600.0));
        expect(rect.center.dx, closeTo(listRect.center.dx, 0.5));
      }
      expect(listRect.width, greaterThan(600.0));

      final scrollbarRect = tester.getRect(
        find.byType(ScrollablePositionedListScrollbar),
      );
      expect(scrollbarRect.right, panelRect.right);
    });
  });
  testWidgets('אפשר לסגור את חלונית הניווט במפרשי PDF אחרי הקטנת החלון', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF probe', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF probe',
      headingsMap: {'פרק א': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'פרק א';
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();
    await tester.tap(find.byType(NavPanelToggleButton));
    await _settle(tester);
    tester.view.physicalSize = const Size(700, 900);
    await _settle(tester);
    // מסך צר סוגר את החלונית; הכפתור פותח אותה מעל התוכן וסוגר שוב.
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isFalse,
    );
    await tester.tap(find.byType(NavPanelToggleButton));
    await _settle(tester);
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isTrue,
    );
    await tester.tap(find.byType(NavPanelToggleButton));
    await _settle(tester);
    final panel = tester.widget<NavSidePanel>(find.byType(NavSidePanel));
    expect(panel.isOpen, isFalse);
  });

  // issue #8403: כותרות ה-PDF הן אינדקסי שורות מאפס, ו-Link.index1 מאחת.
  // הטווח שהכרטיסייה מעבירה לחלונית צריך לכלול את כל שורות העמוד, כמו
  // בחלונית שבתוך הספר (pdfTextLineRangeForPageRange).
  testWidgets(
    'כרטיסיית מפרשי PDF מציגה את מפרשי כל שורות העמוד ולא את השורה האחרונה של העמוד הקודם',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final sourceTab = PdfBookTab(
        book: PdfBook(title: 'סוכה', path: '/tmp/sukkah.pdf'),
        pageNumber: 3,
      );
      addTearDown(sourceTab.dispose);
      // כמו סוכה ב-v44: כותרת "דף ב." בשורה 1, טקסט העמוד בשורות 2–15,
      // כותרת "דף ב:" בשורה 16, טקסט בשורות 17–35, "דף ג." בשורה 36.
      sourceTab.pdfHeadings = PdfHeadings(
        bookTitle: 'סוכה',
        headingsMap: {'דף ב.': 1, 'דף ב:': 16, 'דף ג.': 36},
      );
      sourceTab.currentTitle.value = 'דף ב:';

      // קישור לפי שורת המקור כפי שהמסד טוען אותו: index1 = lineIndex + 1.
      Link linkOnLine(int lineIndex, String commentator) => Link(
        heRef: '$commentator, $lineIndex',
        index1: lineIndex + 1,
        path2: '/tmp/$commentator.txt',
        index2: lineIndex,
        connectionType: 'COMMENTARY',
      );
      final lastLineOfPreviousAmud = linkOnLine(15, 'רשי');
      final firstLineOfAmud = linkOnLine(17, 'רשי');
      final lastLineOfAmud = linkOnLine(35, 'תוספות');

      await tester.pumpWidget(
        _wrap(
          PdfCommentatorsTabScreen(
            tab: PdfCommentatorsTab(sourceTab: sourceTab),
          ),
        ),
      );
      await tester.pump();

      final panel = tester.widget<PdfCommentaryPanel>(
        find.byType(PdfCommentaryPanel),
      );
      final shown = pdfScopedCommentaryLinks(
        links: [lastLineOfPreviousAmud, firstLineOfAmud, lastLineOfAmud],
        startLine: panel.lineStartOverride!,
        endLine: panel.lineEndOverride!,
        extraLineIndices: panel.extraLineIndices,
        activeCommentators: const {},
        showAllWhenEmpty: true,
      );

      expect(shown, containsAll([firstLineOfAmud, lastLineOfAmud]));
      expect(shown, isNot(contains(lastLineOfPreviousAmud)));
    },
  );
}
