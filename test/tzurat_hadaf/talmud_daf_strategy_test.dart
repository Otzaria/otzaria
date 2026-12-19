import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../test_helpers/memory_cache_provider.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:path/path.dart' as p;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_test_support.dart';

void main() {
  setUpAll(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  test('tab copy of a hidden standalone dash has one space', () {
    final json = pageJson('ברכות', 'ב-א');
    (json['els'] as List<Map<String, Object?>>).single['runs'] = [
      ['אָמַר – רָבָא', <String>[]],
    ];
    const hide = TextDisplayProfile(punctuation: MarkVisibility.hide);
    final shown = applyDafTextProfile(
      DafPage.fromJson(json),
      hide,
    ).elements.single.text;
    expect(shown, contains(kDivineNameWordJoiner));
    expect(dafCopiedText(shown), 'אָמַר רָבָא');
  });
  late Directory dir;
  late String path;

  setUp(() async {
    // הגופנים נטענים פעם אחת לתהליך; טעינה שהתחילה בזמן המדומה של בדיקה
    // קודמת לא תסתיים בבדיקה הבאה.
    TalmudDafFontLoader.debugReset();
    dir = tempDir();
    path = p.join(dir.path, 'daf.db');
    writeTestDb(path, {
      'ברכות': ['ב-א', 'ב-ב'],
    });
    await trustTestDb(path);
  });
  tearDown(() async {
    await TalmudDafRepository.debugCloseAll();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows: הקובץ עוד פתוח; תיקייה זמנית.
    }
  });

  // ספר שאינו מסכת בבלי ושאינו במסד: האיתור מחזיר null בלי תוכן עניינים,
  // והתצוגה מגיעה למצב "חסר" בלי לטעון עמודים.
  final book = TextBook(title: 'שבת', categoryPath: 'אחר');

  Widget view({TextBook? testBook, LineScrollController? lines}) => MaterialApp(
    theme: AppThemeData.light(
      AppThemeData.createColorScheme(
        AppSeedColors.defaultLight,
        Brightness.light,
      ),
      compactMenuMode: false,
    ),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: TalmudDafBookView(
          dbPath: path,
          book: testBook ?? book,
          textIndex: 0,
          lineCount: 12,
          lines: lines,
        ),
      ),
    ),
  );

  /// אחרי שכל המשתמשים שחררו החיבור סגור: acquire חדש פותח חיבור אחר.
  Future<void> expectNoUsers(WidgetTester tester) async {
    await tester.runAsync(() async {
      final r = await TalmudDafRepository.acquire(path);
      final ref = r.pages(testTract('ברכות')).first;
      await r.release();
      await expectLater(r.load(ref), throwsStateError);
    });
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump();
  }

  testWidgets('disposed after the db opened: the connection is released', (
    tester,
  ) async {
    await tester.pumpWidget(view());
    await wait(tester);
    await wait(tester);
    await tester.pumpWidget(const SizedBox());
    await wait(tester);
    await expectNoUsers(tester);
  });

  testWidgets('disposed while the db is opening: the connection is released', (
    tester,
  ) async {
    await tester.pumpWidget(view());
    await tester.pumpWidget(const SizedBox());
    // הפתיחה מסתיימת (isolate) וההמשך שלה רץ בזמן המדומה של הבדיקה.
    for (var i = 0; i < 4; i++) {
      await wait(tester);
    }
    await expectNoUsers(tester);
  });

  testWidgets('a non-Bavli book with a matching title does not open a daf', (
    tester,
  ) async {
    await tester.pumpWidget(
      view(
        testBook: TextBook(title: 'ברכות', categoryPath: 'משנה/סדר זרעים'),
      ),
    );
    await wait(tester);
    await wait(tester);
    for (
      var i = 0;
      i < 8 && find.text('אין לספר הזה צורת דף').evaluate().isEmpty;
      i++
    ) {
      await wait(tester);
    }
    final unavailable = find.text('אין לספר הזה צורת דף').evaluate().length;
    await tester.pumpWidget(const SizedBox());
    await wait(tester);
    expect(unavailable, 1);
  });

  testWidgets('navigation in the tab moves to the page of the line', (
    tester,
  ) async {
    final navDb = p.join(dir.path, 'nav.db');
    writeTestDb(navDb, {
      'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
    });
    final root = TocEntry(text: 'ברכות', index: 0, level: 0);
    root.children = [
      for (final (label, index) in [('דף ב.', 1), ('דף ב:', 5), ('דף ג.', 9)])
        TocEntry(text: label, index: index, level: 1, parent: root),
    ];
    // כל עמוד מכסה את שורות הספר שלו: ב. 1–4, ב: 5–8, ג. 9–11.
    const ranges = {'ב-א': (1, 4), 'ב-ב': (5, 8), 'ג-א': (9, 11)};
    await tester.runAsync(
      () => trustTestDb(
        navDb,
        source: (page) => DafCoveredSource(
          7,
          'ברכות',
          ranges[page]!.$1,
          ranges[page]!.$2,
          'x',
        ),
      ),
    );
    DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
    addTearDown(() => DafOutputPolicy.debugResolve = null);
    final fixtureSource = await tester.runAsync(
      () => TalmudDafRepository.acquire(navDb),
    );
    final lines = LineScrollController();
    final visible = <List<int>>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeData.light(
          AppThemeData.createColorScheme(
            AppSeedColors.defaultLight,
            Brightness.light,
          ),
          compactMenuMode: false,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: TalmudDafBookView(
              dbPath: navDb,
              book: TextBook(
                id: 7,
                title: 'ברכות',
                categoryPath: 'תלמוד בבלי/סדר זרעים',
              ),
              textIndex: 1,
              lineCount: 12,
              lines: lines,
              onVisibleLinesChanged: visible.add,
              tableOfContents: [root],
            ),
          ),
        ),
      ),
    );
    // העמוד שהדף מציג. הנתונים במסד הבדיקה אינם עמוד שאפשר לצייר, ולכן
    // נבדק העמוד הנוכחי של הדף ולא הציור.
    String? shown() {
      final pager = find.byType(TalmudDafPager);
      if (pager.evaluate().isEmpty) return null;
      final state = tester.element(pager).read<TalmudDafBloc>().state;
      return state is TalmudDafReady ? state.current.stem : null;
    }

    // הפתיחה (isolate וגופנים) איטית במחשב עמוס.
    for (var i = 0; i < 60 && shown() == null; i++) {
      await wait(tester);
    }
    expect(shown(), 'ב-א');
    expect(lines.externalNavigator, isNotNull);
    await wait(tester);
    visible.clear();

    // שורה 9 היא דף ג.; שורה 6 בתוך דף ב:
    for (final (line, stem) in [(9, 'ג-א'), (6, 'ב-ב'), (1, 'ב-א')]) {
      unawaited(lines.scrollToLine(line));
      for (
        var i = 0;
        i < 20 &&
            (shown() != stem ||
                visible.lastOrNull?.first != (line == 6 ? 5 : line));
        i++
      ) {
        await wait(tester);
      }
      expect(shown(), stem, reason: 'line $line');
    }
    expect(visible.map((l) => l.first), [9, 5, 1]);
    expect(lines.position.value?.topLine, 1);

    // דפדוף בדף מדווח את העמוד; יעד שמציין את העמוד שנפתח בתחילה חוזר אליו.
    final bloc = tester
        .element(find.byType(TalmudDafPager))
        .read<TalmudDafBloc>();
    final opened = (bloc.state as TalmudDafReady).current;
    bloc.add(const TalmudDafPageRequested(1));
    String? reported() =>
        TalmudDafRef.fromViewHint(lines.position.value?.viewHint)?.stem;
    for (var i = 0; i < 20 && (shown() != 'ב-ב' || reported() != 'ב-ב'); i++) {
      await wait(tester);
    }
    expect(shown(), 'ב-ב');
    expect(reported(), 'ב-ב');
    unawaited(lines.scrollToLine(1, viewHint: opened.viewHint));
    for (var i = 0; i < 20 && shown() != 'ב-א'; i++) {
      await wait(tester);
    }
    expect(shown(), 'ב-א');

    await tester.pumpWidget(const SizedBox());
    await wait(tester);
    expect(lines.externalNavigator, isNull);
    await tester.runAsync(() => fixtureSource!.release());
    lines.dispose();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  });

  testWidgets('a newer source target wins while initial location is pending', (
    tester,
  ) async {
    final pendingDb = p.join(dir.path, 'pending.db');
    writeTestDb(pendingDb, {
      'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
    });
    const ranges = {'ב-א': (1, 4), 'ב-ב': (5, 8), 'ג-א': (9, 11)};
    await tester.runAsync(
      () => trustTestDb(
        pendingDb,
        source: (page) => DafCoveredSource(
          7,
          'ברכות',
          ranges[page]!.$1,
          ranges[page]!.$2,
          'x',
        ),
      ),
    );
    // האימות של האיתור הראשון ממתין, ובינתיים המשתמש עובר לשורה אחרת.
    final gate = Completer<void>();
    var resolves = 0;
    DafOutputPolicy.debugResolve = (_) async {
      resolves++;
      await gate.future;
      return BookProtection.none;
    };
    addTearDown(() => DafOutputPolicy.debugResolve = null);
    final held = await tester.runAsync(
      () => TalmudDafRepository.acquire(pendingDb),
    );
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeData.light(
          AppThemeData.createColorScheme(
            AppSeedColors.defaultLight,
            Brightness.light,
          ),
          compactMenuMode: false,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: TalmudDafBookView(
              dbPath: pendingDb,
              book: TextBook(
                id: 7,
                title: 'ברכות',
                categoryPath: 'תלמוד בבלי/סדר זרעים',
              ),
              textIndex: 1,
              lineCount: 12,
              lines: lines,
            ),
          ),
        ),
      ),
    );
    String? shown() {
      final pager = find.byType(TalmudDafPager);
      if (pager.evaluate().isEmpty) return null;
      final state = tester.element(pager).read<TalmudDafBloc>().state;
      return state is TalmudDafReady ? state.current.stem : null;
    }

    for (var i = 0; i < 60 && resolves == 0; i++) {
      await wait(tester);
    }
    expect(resolves, greaterThan(0));
    await lines.jumpToLine(5);
    gate.complete();
    for (var i = 0; i < 60 && shown() == null; i++) {
      await wait(tester);
    }
    expect(shown(), 'ב-ב');
    expect(lines.position.value?.topLine, 5);
    expect(find.text('אין לספר הזה צורת דף'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await wait(tester);
    await tester.runAsync(() => held!.release());
  });

  test('the lines of a page run from its anchor to the next one', () {
    final stems = ['ב-א', 'ב-ב', 'ג-א', 'ג-ב'];
    // ג. has no heading: its line is the anchor of the page before it
    final root = TocEntry(text: 'ברכות', index: 0, level: 0);
    root.children = [
      for (final (label, index) in [('דף ב.', 1), ('דף ב:', 5), ('דף ג:', 9)])
        TocEntry(text: label, index: index, level: 1, parent: root),
    ];
    final toc = [root];
    final map = TalmudDafIndexMap.fromToc(stems, toc);
    expect(talmudDafPageLines(map, 0, lineCount: 12), [1, 2, 3, 4]);
    expect(talmudDafPageLines(map, 1, lineCount: 12), [5, 6, 7, 8]);
    expect(talmudDafPageLines(map, 2, lineCount: 12), [5]);
    expect(talmudDafPageLines(map, 3, lineCount: 12), [9, 10, 11]);
    expect(talmudDafPageLines(map, 0, lineCount: 12, maxLines: 2), [1, 2]);
    expect(talmudDafPageLines(map, 9, lineCount: 12), isEmpty);
  });
}
