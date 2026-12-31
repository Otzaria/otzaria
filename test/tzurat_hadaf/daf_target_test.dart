import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart' as ui_snack;
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as db;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_commentary_repository.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_highlights.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import 'talmud_daf_test_support.dart';

/// שורה עם הפניה וציון, שורה בלי יעד, וכותרת בלי זרם בחירה שיש בה יעד.
class _TargetSource extends FakeDafSource {
  _TargetSource()
    : super({
        'ברכות': ['ב-א'],
      });

  @override
  Future<DafPage> load(DafPageRef ref) async {
    final json = pageJson(ref.tract, ref.page);
    json['srcs'] = [
      {'ref': 'ב.', 'title': 'ברכות', 'lineIndex': 1},
      {'ref': 'ד.', 'title': 'פסחים'},
      {'ref': 'סימן א', 'title': 'טור'},
      {'ref': 'ז.', 'title': 'שבת'},
    ];
    final els = [...json['els'] as List<Map<String, Object?>>];
    els.single['runs'] = [
      [
        'אבגדה ',
        <String>[],
        [0, 0, 1],
      ],
      [
        'א',
        ['mk'],
        null,
        2,
      ],
      [
        'וזחטי',
        <String>[],
        [0, 1, 2, 1],
        1,
      ],
      [
        ' כלמנס',
        <String>[],
        [0, 3, 1],
      ],
    ];
    els.add({
      'c': ['head'],
      'r': 30,
      't': 5,
      'w': 40,
      'h': 3,
      'fs': 2,
      'runs': [
        ['כותרת', <String>[], null, 3],
      ],
    });
    return DafPage.fromJson({...json, 'els': els});
  }
}

class _Repository extends SeforimRepository {
  _Repository(super.database, this.titles);
  final Map<int, String> titles;
  void Function()? beforeGetBook;

  // המטא-דאטה אינה נבדקת כאן; השורות והכתובות מגיעות מהמסד.
  @override
  Future<db.Book?> getBook(int id) async {
    beforeGetBook?.call();
    return db.Book(
      id: id,
      categoryId: id + 10,
      sourceId: 1,
      title: titles[id]!,
      fileType: 'txt',
    );
  }
}

void main() {
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 15; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  // חותמת זמן מתקדמת: בלעדיה לחיצות סמוכות נספרות כלחיצה כפולה.
  var clock = Duration.zero;
  Future<void> tapAt(
    WidgetTester t,
    Offset at, [
    PointerDeviceKind kind = PointerDeviceKind.mouse,
  ]) async {
    clock += const Duration(seconds: 2);
    final gesture = await t.createGesture(kind: kind);
    await gesture.down(at, timeStamp: clock);
    await gesture.up(timeStamp: clock + const Duration(milliseconds: 50));
    await settle(t);
    await t.pump(const Duration(milliseconds: 600));
  }

  group('לחיצה על יעד', () {
    late List<String?> targets;
    late List<bool> segments;

    Future<Offset Function(int element, int offset)> open(
      WidgetTester t, {
      bool handler = true,
      DafHighlightController? highlights,
    }) async {
      targets = [];
      segments = [];
      t.view.physicalSize = const Size(800, 600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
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
              body: TalmudDafView.withBloc(
                highlights: highlights,
                onSegmentTap: (_, {required isMark}) => segments.add(isMark),
                onTargetTap: handler
                    ? (target) => targets.add(target.title)
                    : null,
                createBloc: () => TalmudDafBloc(
                  tract: 'ברכות',
                  openSource: () async => _TargetSource(),
                  loadFonts: () async => fakeFonts,
                ),
              ),
            ),
          ),
        ),
      );
      await settle(t);
      final view = find.byType(DafPageView);
      final page = t.widget<DafPageView>(view).page;
      final box = t.renderObject<RenderDafPage>(view);
      return (element, offset) {
        final r = page.boxesForRange(element, offset, offset + 1).first;
        return box.localToGlobal(page.fromPage(r.center, box.size));
      };
    }

    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      testWidgets('הפניה, ציון וכותרת נפתחים (${kind.name})', (t) async {
        final point = await open(t);
        Future<void> tap(int element, int offset) =>
            tapAt(t, point(element, offset), kind);

        await tap(0, 8);
        expect(targets, ['פסחים']);
        await tap(0, 6);
        expect(targets, ['פסחים', 'טור']);
        await tap(1, 1);
        expect(targets, ['פסחים', 'טור', 'שבת']);
        // היעד קודם למפרשים של הקטע.
        expect(segments, isEmpty);
        await tap(0, 2);
        await tap(0, 14);
        expect(targets, hasLength(3));
        expect(segments, [false, false]);
      });
    }

    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      testWidgets('יעד שיש עליו הערה: נפתח היעד לבדו (${kind.name})', (
        t,
      ) async {
        final notes = <int>[];
        final highlights = DafHighlightController()
          ..onNoteTap = notes.add
          ..spec = DafHighlightSpec(
            bookTitle: 'ברכות',
            palette: DafHighlightPalette.of(const ColorScheme.light()),
            overlays: const [
              DafSourceMark(line: 1, color: Colors.red, isNote: true),
            ],
          );
        addTearDown(highlights.dispose);
        final point = await open(t, highlights: highlights);
        await tapAt(t, point(0, 8), kind);
        expect(targets, ['פסחים']);
        expect(notes, isEmpty);
        // שאר ההערה נפתחת כרגיל.
        await tapAt(t, point(0, 2), kind);
        expect(targets, ['פסחים']);
        expect(notes, [1]);
      });
    }

    testWidgets('ריחוף עכבר על הערה מדווח עליה, ויציאה ממנה מדווחת ריק '
        '(#8605)', (t) async {
      final hovers = <List<String>>[];
      DafHighlightSpec spec(List<DafSourceMark> overlays) => DafHighlightSpec(
        bookTitle: 'ברכות',
        palette: DafHighlightPalette.of(const ColorScheme.light()),
        overlays: overlays,
      );
      const note = DafSourceMark(
        line: 1,
        color: Colors.red,
        isNote: true,
        noteId: 'n1',
      );
      final highlights = DafHighlightController()
        ..onNoteHover = (ids, _) {
          hovers.add(ids);
        }
        ..spec = spec(const [note]);
      addTearDown(highlights.dispose);
      final point = await open(t, highlights: highlights);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      Future<void> move(Offset to) async {
        await mouse.moveTo(to);
        await t.pump();
      }

      await move(point(0, 2));
      expect(hovers, [
        ['n1'],
      ]);
      // תנועה בתוך אותה הערה אינה מדווחת שוב.
      await move(point(0, 3));
      expect(hovers, hasLength(1));
      // יעד קודם להערה, כמו בלחיצה.
      await move(point(0, 8));
      expect(hovers.last, isEmpty);
      await move(point(0, 2));
      expect(hovers.last, ['n1']);
      // החלפת עמוד או מחיקת ההערה בזמן הריחוף סוגרות את החלונית.
      highlights.spec = spec(const []);
      await t.pump();
      expect(hovers.last, isEmpty);
      final count = hovers.length;
      // בלי הערות בעמוד: אין דיווח.
      await move(point(0, 3));
      await move(point(0, 14));
      expect(hovers, hasLength(count));
      highlights.spec = spec(const [note]);
      await move(point(0, 2));
      expect(hovers.last, ['n1']);
      await move(const Offset(1, 1));
      expect(hovers.last, isEmpty);
    });

    testWidgets('לחיצה וגרירה מתוך הערה אינן משאירות ריחוף (#8605)', (t) async {
      final hovers = <List<String>>[];
      final highlights = DafHighlightController()
        ..onNoteHover = (ids, _) {
          hovers.add(ids);
        }
        ..spec = DafHighlightSpec(
          bookTitle: 'ברכות',
          palette: DafHighlightPalette.of(const ColorScheme.light()),
          overlays: const [
            DafSourceMark(
              line: 1,
              color: Colors.red,
              isNote: true,
              noteId: 'n1',
            ),
          ],
        );
      addTearDown(highlights.dispose);
      final point = await open(t, highlights: highlights);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(point(0, 2));
      await t.pump();
      expect(hovers.last, ['n1']);
      await mouse.down(point(0, 2));
      await t.pump();
      expect(hovers.last, isEmpty);
      await mouse.moveTo(point(0, 4));
      await t.pump();
      await mouse.up();
      await settle(t);
      expect(hovers.last, isEmpty);
    });

    testWidgets('גרירה, לחיצה כפולה ולחיצה ליד הטקסט אינן פותחות', (t) async {
      final point = await open(t);
      await t.dragFrom(
        point(0, 7),
        point(0, 11) - point(0, 7),
        kind: PointerDeviceKind.mouse,
      );
      await settle(t);
      await t.dragFrom(
        point(1, 1),
        const Offset(0, 200),
        kind: PointerDeviceKind.mouse,
      );
      await settle(t);
      expect(targets, isEmpty);
      await t.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 2; i++) {
        await t.tapAt(point(0, 8), kind: PointerDeviceKind.mouse);
        await t.pump(const Duration(milliseconds: 50));
      }
      await settle(t);
      expect(targets, ['פסחים'], reason: 'only the first click');
      await t.pump(const Duration(milliseconds: 600));
      final edge = point(1, 4);
      await tapAt(t, edge - const Offset(40, 0));
      expect(targets, ['פסחים']);
    });

    testWidgets('לחיצת עכבר שבוטלה אינה פותחת', (t) async {
      final point = await open(t);
      final press = await t.startGesture(
        point(0, 8),
        kind: PointerDeviceKind.mouse,
      );
      await press.cancel();
      await settle(t);
      expect(targets, isEmpty);
      expect(segments, isEmpty);
      await tapAt(t, point(0, 8));
      expect(targets, ['פסחים']);
    });

    testWidgets('בלי מטפל ביעד, הלחיצה בוחרת קטע כמו היום', (t) async {
      final point = await open(t, handler: false);
      await t.tapAt(point(0, 8), kind: PointerDeviceKind.mouse);
      await settle(t);
      expect(segments, [false]);
    });

    testWidgets('סמן של קישור מעל יעד, וסמן טקסט מעל שאר הטקסט', (t) async {
      final point = await open(t);
      Finder cursor(MouseCursor cursor) => find.byWidgetPredicate(
        (w) => w is MouseRegion && w.cursor == cursor && w.onHover != null,
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      for (final (element, offset, expected) in [
        (0, 2, SystemMouseCursors.text),
        (0, 8, SystemMouseCursors.click),
        (1, 1, SystemMouseCursors.click),
      ]) {
        await mouse.moveTo(point(element, offset));
        await t.pump();
        expect(cursor(expected), findsOneWidget);
      }
    });
  });

  group('איתור היעד בספרייה', () {
    late Directory dir;
    late MyDatabase database;
    late _Repository repository;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('daf-target-');
      final path = '${dir.path}/library.db';
      final raw = sqlite3.open(path);
      raw.execute(
        'CREATE TABLE book(id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER)',
      );
      raw.execute(
        'CREATE TABLE line(id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, content TEXT, heRef TEXT)',
      );
      raw.execute(
        'CREATE TABLE book_protection(bookId INTEGER, level INTEGER)',
      );
      raw.execute('INSERT INTO book_protection VALUES(1,2)');
      const titles = {1: 'טור', 2: 'כפול', 3: 'כפול'};
      titles.forEach(
        (id, title) =>
            raw.execute('INSERT INTO book VALUES(?,?,?)', [id, title, id + 10]),
      );
      for (final (book, line, ref) in [
        (1, 0, 'פתיחה'),
        (1, 1, 'סימן א'),
        (1, 2, 'סימן ב'),
        (1, 3, 'חוזר'),
        (1, 4, 'חוזר'),
        (2, 0, 'סימן א'),
        (3, 0, 'סימן א'),
        (3, 1, 'סימן ב'),
      ]) {
        raw.execute(
          'INSERT INTO line(bookId,lineIndex,content,heRef) VALUES(?,?,?,?)',
          [book, line, 'תוכן', ref],
        );
      }
      raw.close();
      database = MyDatabase.withPath(path, readOnly: true, official: true);
      repository = _Repository(database, titles);
    });
    tearDown(() async {
      database.close();
      await TalmudDafRepository.debugCloseAll();
      dir.deleteSync(recursive: true);
    });

    Future<(int?, int?)?> locate(String? title, String ref, [int? line]) async {
      final found = await DafCommentaryRepository.resolveOfficialTarget(
        DafTextSource(ref: ref, title: title, lineIndex: line),
        officialRepository: repository,
      );
      return found == null ? null : (found.book.id, found.line);
    }

    test('הכתובת קובעת, ומספר השורה הוא רמז בלבד', () async {
      expect(await locate('טור', 'סימן ב'), (1, 2));
      expect(await locate('טור', 'סימן ב', 2), (1, 2));
      expect(await locate('טור', 'סימן ב', 0), (1, 2));
      expect(await locate('טור', 'סימן ב', 999), (1, 2));
    });

    test('כתובת שנעלמה או כפולה מחזירה את הספר לבדו', () async {
      expect(await locate('טור', 'סימן ת', 1), (1, null));
      expect(await locate('טור', 'חוזר'), (1, null));
      expect(await locate('טור', ''), (1, null));
    });

    test('שינוי בספרייה בזמן חיפוש ספר ללא כתובת מבטל את הפתיחה', () async {
      repository.beforeGetBook = () {
        final writer = sqlite3.open('${dir.path}/library.db');
        try {
          writer.execute("UPDATE book SET title='שם אחר' WHERE id=1");
        } finally {
          writer.close();
        }
      };
      await expectLater(locate('טור', 'סימן ת'), throwsStateError);
    });

    test('ספר חסר או שם שאינו חד-משמעי אינו נפתח', () async {
      expect(await locate('אין כזה', 'סימן א'), isNull);
      expect(await locate(null, 'סימן א'), isNull);
      expect(await locate('כפול', 'סימן א'), isNull);
      expect(await locate('כפול', 'סימן ת'), isNull);
      expect(await locate('כפול', 'סימן ב'), (3, 1));
    });

    testWidgets('הלשונית נפתחת בשורה, ובלי שורה בתחילת הספר', (t) async {
      for (final (ref, index) in [('סימן ב', 2), ('סימן ת', 0)]) {
        final target = DafTextSource(ref: ref, title: 'טור', lineIndex: 1);
        final found = (await t.runAsync(
          () => DafCommentaryRepository.resolveOfficialTarget(
            target,
            officialRepository: repository,
          ),
        ))!;
        final tab = await t.runAsync(
          () => buildLinkTargetTab(dafTargetLink(target, found)),
        );
        expect(tab, isA<TextBookTab>());
        expect((tab as TextBookTab).book.id, 1);
        expect(tab.book.title, 'טור');
        expect(tab.index, index);
        tab.dispose();
      }
    });

    testWidgets(
      'לחיצה בקורא פותחת את הספר במקומו, ומודיעה על כתובת או ספר חסרים',
      (
        t,
      ) async {
        final pages = '${dir.path}/pages.db';
        final json = pageJson('ברכות', 'ב-א')
          ..['srcs'] = [
            {'ref': 'סימן ב', 'title': 'טור'},
            {'ref': 'סימן ת', 'title': 'טור', 'lineIndex': 1},
            {'ref': 'סימן א', 'title': 'אין כזה'},
          ];
        (json['els'] as List<Map<String, Object?>>).single['runs'] = [
          ['אבגדה ', <String>[]],
          for (var i = 0; i < 3; i++) ['וזחטי ', <String>[], null, i],
        ];
        writeTestDb(
          pages,
          {
            'ברכות': ['ב-א'],
          },
          page: (_, _) => json,
        );
        const covered = DafCoveredSource(7, 'ברכות', 0, 9, 'x');
        DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
        BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
            repository;
        addTearDown(() {
          DafOutputPolicy.debugResolve = null;
          BookProtectionRepository.instance.debugReset();
        });
        late final TalmudDafRepository held;
        await t.runAsync(() async {
          await trustTestDb(pages, source: (_) => covered);
          held = await TalmudDafRepository.acquire(
            pages,
          );
        });
        addTearDown(() => t.runAsync(held.release));

        final opened = <OpenedTab>[];
        addTearDown(() {
          for (final tab in opened) {
            tab.dispose();
          }
        });
        t.view.physicalSize = const Size(800, 600);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        TalmudDafFontLoader.debugReset();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: ui_snack.navigatorKey,
            theme: AppThemeData.light(
              AppThemeData.createColorScheme(
                AppSeedColors.defaultLight,
                Brightness.light,
              ),
              compactMenuMode: false,
            ),
            home: Scaffold(
              body: TalmudDafBookView(
                dbPath: pages,
                book: TextBook(id: 7, title: 'ברכות'),
                textIndex: 0,
                lineCount: 10,
                openBookCallback: opened.add,
                resolveTarget: (target) =>
                    DafCommentaryRepository.resolveOfficialTarget(
                      target,
                      officialRepository: repository,
                    ),
              ),
            ),
          ),
        );
        Future<void> until(bool Function() done) async {
          for (var i = 0; i < 60 && !done(); i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await t.pump(const Duration(milliseconds: 25));
          }
          expect(done(), isTrue);
        }

        final view = find.byType(DafPageView);
        await until(() => view.evaluate().isNotEmpty);
        Future<void> tapRun(int run) async {
          final page = t.widget<DafPageView>(view).page;
          final box = t.renderObject<RenderDafPage>(view);
          final rect = page.boxesForRange(0, 8 + run * 6, 9 + run * 6).first;
          await tapAt(
            t,
            box.localToGlobal(page.fromPage(rect.center, box.size)),
          );
        }

        bool shown(String message) => find
            .text(ui_snack.UiSnack.normalizeFinalPeriod(message))
            .evaluate()
            .isNotEmpty;
        final missing = CommonMessages.headerNotFoundOpeningStart(
          'סימן ת',
          'טור',
        );

        await tapRun(0);
        await until(() => opened.isNotEmpty);
        final tab = opened.single as TextBookTab;
        expect((tab.book.id, tab.index), (1, 2));
        expect(shown(missing), isFalse);

        // ספר מוגן: הזהות שהלשונית נפתחת בה היא זו של כל קישור, ולפיה נטענת ההגנה.
        final link = Link(
          heRef: 'סימן ב',
          index1: 1,
          path2: 'טור',
          index2: 3,
          connectionType: LinkTypes.reference,
          targetBookId: 1,
          targetCategoryId: 11,
          targetFileType: 'txt',
        );
        final regular = (await t.runAsync(() => buildLinkTargetTab(link)))!;
        opened.add(regular);
        Object identity(OpenedTab tab) {
          final book = (tab as TextBookTab).book;
          return (
            book.id,
            book.title,
            book.source.wireKey,
            book.categoryId,
            book.fileType,
            tab.index,
          );
        }

        expect(identity(tab), identity(regular));
        final protection = await t.runAsync(
          () => BookProtectionRepository.instance.forBook(tab.book),
        );
        expect(protection!.level, 2);
        opened.remove(regular);
        regular.dispose();

        await tapRun(1);
        await until(() => opened.length == 2 && shown(missing));
        final start = opened.last as TextBookTab;
        expect((start.book.id, start.index), (1, 0));
        ui_snack.UiSnack.hide();
        await t.pump(const Duration(seconds: 1));

        await tapRun(2);
        await until(() => shown(CommonMessages.cannotOpenBook('אין כזה')));
        expect(opened, hasLength(2));
        ui_snack.UiSnack.hide();
        await t.pump(const Duration(seconds: 1));
        await t.pumpWidget(const SizedBox());
        await settle(t);
      },
    );
  });
}
