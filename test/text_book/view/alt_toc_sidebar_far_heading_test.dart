import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/alt_toc_sidebar_view.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/navigation/nav_tree_collapse_all_button.dart';
import 'package:path/path.dart' as p;
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../../helpers/seforim_fixture_db.dart';
import '../../test_helpers/memory_cache_provider.dart';

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  final TextBookRepository repository = TextBookRepository(
    fileSystem: FileSystemData.instance,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _line = 'שורה';
const _roots = 160;
const _sizes = [0, 3, 40, 200];
const _targetRoot = 155; // 155 % 4 == 3: ענף של 200 סעיפים
const _targetChild = 180;
var _targetId = 0;
var _prevRootId = 0;
var _siblingId = 0;

/// #5994 (סבב שני, PR #8535): ברשימה עצלה הגלילה לכותרת רחוקה ניחשה לפי
/// גובה השורות הבנויות וויתרה אחרי 4 קפיצות. בענפים בגבהים שונים (כמו
/// סעיפי משנה ברורה, 697 סימנים; כאן 160, כ-9,700 כותרות) הכותרת לא נבנתה,
/// והסימון כבר עודכן.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final provider = DatabaseLibraryProvider.instance;
  final previousDataRoot = AppPaths.cachedDataRootPath;
  late Directory tempDir;

  /// [_roots] כותרות ראשיות עם 0, 3, 40 ו-200 סעיפים לסירוגין; שורה 1 ממופה
  /// לראשונה, שורה 2 לסעיף עמוק בענף גבוה בסוף הספר.
  Future<void> setUpDb({
    int rootCount = _roots,
    List<int> sizes = _sizes,
    int targetRoot = _targetRoot,
    int targetChild = _targetChild,
  }) async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_alt_toc_far');
    final libraryPath = p.join(tempDir.path, 'library');
    Directory(libraryPath).createSync();
    final dbPath = p.join(libraryPath, DatabaseConstants.databaseFileName);
    File(
      SeforimFixtureDb.create(
        Directory(libraryPath),
        SeforimFixtureVariant.full,
      ),
    ).renameSync(dbPath);
    final db = sqlite3.sqlite3.open(dbPath);
    db.execute('UPDATE alt_toc_structure SET key = ? WHERE id = 1', ['Book']);
    db.execute('DELETE FROM alt_toc_entry');
    db.execute('DELETE FROM line_alt_toc');
    db.execute('BEGIN');
    var id = 100;
    for (var r = 0; r < rootCount; r++) {
      final rootId = id++;
      if (r == targetRoot - 1) _prevRootId = rootId;
      final children = sizes[r % sizes.length];
      db.execute('INSERT INTO tocText VALUES (?, ?)', [
        rootId,
        'סימן ${r + 1}',
      ]);
      db.execute(
        'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, '
        'lineId, hasChildren) VALUES (?, 1, NULL, ?, 1, 2, ?)',
        [rootId, rootId, children > 0 ? 1 : 0],
      );
      for (var c = 0; c < children; c++) {
        final childId = id++;
        db.execute('INSERT INTO tocText VALUES (?, ?)', [
          childId,
          'סעיף ${r + 1}/${c + 1}',
        ]);
        db.execute(
          'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, '
          'level, lineId, hasChildren) VALUES (?, 1, ?, ?, 2, 2, 0)',
          [childId, rootId, childId],
        );
        if (r == targetRoot && c == targetChild) _targetId = childId;
        if (r == targetRoot && c == 10) _siblingId = childId;
      }
    }
    db.execute('COMMIT');
    db.execute(
      'INSERT INTO line (id, bookId, lineIndex, content) VALUES (6, ?, 3, ?), (7, ?, 4, ?)',
      [
        SeforimFixtureIds.bereshitId,
        'שורה ד',
        SeforimFixtureIds.bereshitId,
        'שורה ה',
      ],
    );
    db.execute(
      'INSERT INTO line_alt_toc VALUES (2, 1, 100), (3, 1, ?), (6, 1, ?), (7, 1, ?)',
      [_targetId, _prevRootId, _siblingId],
    );
    db.execute('UPDATE line SET content = ? WHERE id = 2', [_line]);
    db.close();

    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data_root'));
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');
    await provider.sqliteProvider.dispose();
    provider.clearCache();
    LibraryProviderManager.instance.resetForTesting();
    await provider.initialize();
  }

  tearDown(() async {
    LibraryProviderManager.instance.resetForTesting();
    provider.clearCache();
    await provider.sqliteProvider.dispose();
    AppPaths.debugOverrideDataRootPath(previousDataRoot);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<_TestTextBookBloc> pumpSidebar(
    WidgetTester tester, {
    int visibleLine = 1,
    NavPanelSearchHost? searchHost,
  }) async {
    final book = TextBook(
      title: SeforimFixtureIds.bereshitTitle,
      categoryId: SeforimFixtureIds.torahCategoryId,
    );
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {BookCompositeKey.fromBook(book)!: provider},
      providers: [provider],
    );
    final bloc = _TestTextBookBloc(
      _loadedState(book, visibleLine: visibleLine),
    );
    addTearDown(bloc.close);
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    final sidebar = SizedBox(
      width: 400,
      height: 800,
      child: AltTocSidebarView(
        book: book,
        closeLeftPaneCallback: () {},
        lines: lines,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<TextBookBloc>.value(
            value: bloc,
            child: searchHost == null
                ? sidebar
                : NavPanelSearchScope(host: searchHost, child: sidebar),
          ),
        ),
      ),
    );
    await _settleRealAsync(tester);
    await tester.pumpAndSettle();
    return bloc;
  }

  Future<void> expandAll(WidgetTester tester) async {
    tester
        .widget<NavTreeCollapseAllButton>(find.byType(NavTreeCollapseAllButton))
        .onExpandAll();
    await tester.pump();
    await _settleRealAsync(tester);
    await tester.pumpAndSettle();
  }

  Future<void> readAt(
    WidgetTester tester,
    _TestTextBookBloc bloc,
    int line,
  ) async {
    final book = (bloc.state as TextBookLoaded).book;
    // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
    bloc.emit(_loadedState(book, visibleLine: line));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await _settleRealAsync(tester);
    await tester.pumpAndSettle();
  }

  Finder list() => find
      .descendant(
        of: find.byType(NavTreeFocusGroup),
        matching: find.byType(Scrollable),
      )
      .first;

  Finder targetTile() => find.ancestor(
    of: find.text('סעיף ${_targetRoot + 1}/${_targetChild + 1}'),
    matching: find.byType(NavTreeTile),
  );

  /// הסעיף בתוך החלון (ב-dev הוא בנוי תמיד, גם כשהוא מחוץ לחלון).
  bool targetOnScreen(WidgetTester tester) {
    if (targetTile().evaluate().isEmpty) return false;
    final rect = tester.getRect(targetTile());
    return rect.bottom > 0 && rect.top < 800;
  }

  void expectTargetOnScreen(WidgetTester tester) {
    expect(targetTile(), findsOneWidget);
    expect(tester.widget<NavTreeTile>(targetTile()).isSelected, isTrue);
    final rect = tester.getRect(targetTile());
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(800));
  }

  testWidgets(
    'כל הענפים פתוחים, גבהים שונים: מעבר בקריאה לסעיף עמוק בענף גבוה רחוק '
    'מציג אותו ומסמן אותו',
    (tester) async {
      await tester.runAsync(setUpDb);
      final bloc = await pumpSidebar(tester);
      await expandAll(tester);
      await readAt(tester, bloc, 2);
      expectTargetOnScreen(tester);
    },
  );

  testWidgets(
    'ענפים סגורים: מעבר בקריאה לסעיף עמוק פותח את הענף שלו ומציג את הסעיף',
    (tester) async {
      await tester.runAsync(setUpDb);
      final bloc = await pumpSidebar(tester);
      await readAt(tester, bloc, 2);
      expectTargetOnScreen(tester);
    },
  );

  testWidgets(
    'גלילה ידנית למעלה ואז מעבר בקריאה בתוך אותו ענף: הסעיף מוצג שוב',
    (tester) async {
      await tester.runAsync(setUpDb);
      final bloc = await pumpSidebar(tester);
      await expandAll(tester);
      await readAt(tester, bloc, 2);
      // גלילה רחוק מהסעיף המסומן, לראש הרשימה, וגרירה ידנית קטנה בסופה
      tester.state<ScrollableState>(list()).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.drag(list(), const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(find.text('סימן 1'), findsOneWidget);
      expect(targetOnScreen(tester), isFalse);
      await readAt(tester, bloc, 1);
      await readAt(tester, bloc, 2);
      expectTargetOnScreen(tester);
    },
  );

  Future<void> scrollToTop(WidgetTester tester) async {
    tester.state<ScrollableState>(list()).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.drag(list(), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(find.text('סימן 1'), findsOneWidget);
  }

  Finder offstageTarget() => find.ancestor(
    of: find.text(
      'סעיף ${_targetRoot + 1}/${_targetChild + 1}',
      skipOffstage: false,
    ),
    matching: find.byType(NavTreeTile, skipOffstage: false),
  );

  testWidgets(
    'אחרי גלילה הרחק מהכותרת המסומנת, הכניסה לרשימה במקלדת עדיין מגיעה אליה',
    (tester) async {
      await tester.runAsync(setUpDb);
      final bloc = await pumpSidebar(tester);
      await expandAll(tester);
      await readAt(tester, bloc, 2);
      await scrollToTop(tester);

      // הכניסה לרשימה (NavPanelSearchHost.focusPaneContent, Tab) בוחרת את
      // השורה המסומנת לפי סדר המעבר שלה (-1); השורה צריכה להיות בנויה.
      expect(targetOnScreen(tester), isFalse);
      expect(offstageTarget(), findsOneWidget);
      expect(tester.widget<NavTreeTile>(offstageTarget()).isSelected, isTrue);
    },
  );

  testWidgets('שורה שבפוקוס נשארת בפוקוס כשגוללים אותה מחוץ לחלון (#3247)', (
    tester,
  ) async {
    await tester.runAsync(setUpDb);
    final bloc = await pumpSidebar(tester);
    await expandAll(tester);
    await readAt(tester, bloc, 2);
    await tester.tap(targetTile());
    await tester.pumpAndSettle();
    final focused = FocusManager.instance.primaryFocus;
    expect(focused?.context, isNotNull);

    await scrollToTop(tester);

    expect(FocusManager.instance.primaryFocus, same(focused));
    expect(focused!.context, isNotNull);
  });

  /// כותרות שבחלון בפועל (גם כשכל העץ הוא פריט אחד, כמו ב-dev).
  List<String> titlesOnScreen(WidgetTester tester) => [
    for (final e in find.byType(NavTreeTile, skipOffstage: false).evaluate())
      if (e.renderObject case final RenderBox box
          when box.attached && box.hasSize)
        if (box.localToGlobal(Offset.zero).dy case final top
            when top + box.size.height > 0 && top < 800)
          (e.widget as NavTreeTile).title,
  ];

  for (final expanded in [true, false]) {
    testWidgets(
      'אחרי מעבר לכותרת רחוקה, חזרה בקריאה לסימן הקודם מציגה את הענף שלו '
      '(${expanded ? 'הכל פתוח' : 'ענפים סגורים'})',
      (tester) async {
        await tester.runAsync(setUpDb);
        final bloc = await pumpSidebar(tester);
        if (expanded) await expandAll(tester);
        await readAt(tester, bloc, 2);
        expectTargetOnScreen(tester);
        await readAt(tester, bloc, 3);
        final shown = titlesOnScreen(tester);
        expect(
          shown.where(
            (t) =>
                t == 'סימן $_targetRoot' || t.startsWith('סעיף $_targetRoot/'),
          ),
          isNotEmpty,
          reason: 'בחלון: ${shown.take(3)} ... ${shown.reversed.take(2)}',
        );
      },
    );
  }

  testWidgets(
    'גלילה ידנית הרחק מהענף המסומן ואז מעבר בקריאה לסעיף אחר באותו ענף: '
    'הסעיף מוצג',
    (tester) async {
      await tester.runAsync(setUpDb);
      final bloc = await pumpSidebar(tester);
      await expandAll(tester);
      await readAt(tester, bloc, 2);
      await scrollToTop(tester);
      await readAt(tester, bloc, 4);
      final shown = titlesOnScreen(tester);
      expect(
        shown,
        contains('סעיף ${_targetRoot + 1}/11'),
        reason: 'בחלון: ${shown.take(3)} ... ${shown.reversed.take(2)}',
      );
    },
  );

  /// הפוקוס על השורה המסומנת, ואז חץ למטה ×2 וחץ למעלה ×3. ב-dev (כל העץ
  /// פריט אחד) הפוקוס זז שורה-שורה וכל שורה נגללת לחלון.
  FocusNode selectedRow() =>
      FocusManager.instance.rootScope.descendants.firstWhere(
        (n) =>
            n.debugLabel == 'navTreeRow' &&
            n.context
                    ?.findAncestorWidgetOfExactType<NavTreeTile>()
                    ?.isSelected ==
                true,
      );

  Future<void> expectArrowsLikeDev(WidgetTester tester) async {
    final steps = <String>[];
    void record() {
      final ctx = FocusManager.instance.primaryFocus?.context;
      final tile = ctx == null
          ? null
          : (ctx.widget is NavTreeTile
                ? ctx.widget as NavTreeTile
                : ctx.findAncestorWidgetOfExactType<NavTreeTile>());
      steps.add(
        '${tile?.title}:${titlesOnScreen(tester).contains(tile?.title)}',
      );
    }

    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      record();
    }
    final t = _targetRoot + 1;
    final c = _targetChild + 1;
    expect(steps, [
      'סעיף $t/${c + 1}:true',
      'סעיף $t/${c + 2}:true',
      'סעיף $t/${c + 1}:true',
      'סעיף $t/$c:true',
      'סעיף $t/${c - 1}:true',
    ]);
  }

  testWidgets(
    'מקלדת אחרי גלילה הרחק מהסעיף המסומן: כניסה לרשימה ואז חצים — אותו '
    'רצף כמו ב-dev',
    (tester) async {
      await tester.runAsync(setUpDb);
      final bloc = await pumpSidebar(tester);
      await expandAll(tester);
      await readAt(tester, bloc, 2);
      await scrollToTop(tester);
      // כניסה לרשימה (focusPaneContent / Tab) בוחרת את השורה המסומנת, שסדר
      // המעבר שלה -1.
      selectedRow().requestFocus();
      await tester.pumpAndSettle();
      await expectArrowsLikeDev(tester);
    },
  );

  testWidgets(
    'מקלדת: הפוקוס על הסעיף המסומן, גלילה ממנו לראש הרשימה, ואז חצים — '
    'אותו רצף כמו ב-dev',
    (tester) async {
      await tester.runAsync(setUpDb);
      final bloc = await pumpSidebar(tester);
      await expandAll(tester);
      await readAt(tester, bloc, 2);
      selectedRow().requestFocus();
      await tester.pumpAndSettle();
      await scrollToTop(tester);
      await expectArrowsLikeDev(tester);
    },
  );

  testWidgets(
    'Tab מהסעיף המסומן עובר לראש הרשימה, כמו ב-dev, גם כשהשורות שם אינן '
    'בנויות',
    (tester) async {
      await tester.runAsync(setUpDb);
      final bloc = await pumpSidebar(tester);
      await expandAll(tester);
      await readAt(tester, bloc, 2);
      selectedRow().requestFocus();
      await tester.pumpAndSettle();
      // ב-dev: Tab ראשון לכפתור שבראש הרשימה, השני לכותרת המבנה הראשון.
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      final focused = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<NavTreeTile>();
      // ב-dev הפוקוס נוחת שם מחוץ לחלון; כאן גם מוצג. נבדק רק היעד.
      expect(focused?.title, 'פרשה');
    },
  );
  testWidgets(
    'מקלדת: הפוקוס על כותרת של ענף גבוה וגוללים בתוך אותו ענף, כך שהענף '
    'בחלון והשורה לא — חץ למעלה עובר לסעיף האחרון של הענף הקודם, כמו ב-dev',
    (tester) async {
      await tester.runAsync(setUpDb);
      await pumpSidebar(tester);
      await expandAll(tester);
      final position = tester.state<ScrollableState>(list()).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      // סימן 160 (200 סעיפים) הוא האחרון; גוללים מעלה עד שהכותרת שלו בנויה.
      final header = find.ancestor(
        of: find.text('סימן $_roots'),
        matching: find.byType(NavTreeTile),
      );
      for (var i = 0; i < 40 && header.evaluate().isEmpty; i++) {
        position.jumpTo(position.pixels - 400);
        await tester.pumpAndSettle();
      }
      final tile = tester.widget<NavTreeTile>(header);
      FocusManager.instance.rootScope.descendants
          .firstWhere(
            (n) =>
                n.debugLabel == 'navTreeRow' &&
                n.context?.findAncestorWidgetOfExactType<NavTreeTile>() == tile,
          )
          .requestFocus();
      await tester.pumpAndSettle();
      // בתוך הענף של סימן 160: הכותרת רחוקה מעל החלון, הענף עצמו בחלון.
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(titlesOnScreen(tester), isNot(contains('סימן $_roots')));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<NavTreeTile>();
      expect(focused?.title, 'סעיף ${_roots - 1}/40');
      expect(titlesOnScreen(tester), contains(focused?.title));
    },
  );

  // מספיק ענפים כדי לצאת מהמטמון, בלי להרכיב אלפי כותרות בבדיקות המיקוד.
  const compactTargetRoot = 39;
  const compactTargetChild = 35;
  Future<void> setUpCompactDb() => setUpDb(
    rootCount: 44,
    sizes: const [0, 3, 12, 50],
    targetRoot: compactTargetRoot,
    targetChild: compactTargetChild,
  );

  FocusNode rowNode(String title) =>
      FocusManager.instance.rootScope.descendants.firstWhere(
        (node) =>
            node.debugLabel == 'navTreeRow' &&
            node.context?.findAncestorWidgetOfExactType<NavTreeTile>()?.title ==
                title,
      );

  String? currentTitle() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<NavTreeTile>()
      ?.title;

  String targetTitle(int delta) =>
      'סעיף ${compactTargetRoot + 1}/${compactTargetChild + 1 + delta}';

  testWidgets('כותרת המבנה שומרת מיקוד בזמן גלילה בתוך המבנה', (tester) async {
    await tester.runAsync(setUpCompactDb);
    await pumpSidebar(tester);
    await expandAll(tester);
    final category = rowNode('פרשה');
    category.requestFocus();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(category));
    final position = tester.state<ScrollableState>(list()).position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(category));
  });

  testWidgets('שני חצים מהירים ממשיכים משורה שנגללה מחוץ לחלון', (
    tester,
  ) async {
    await tester.runAsync(setUpCompactDb);
    final bloc = await pumpSidebar(tester);
    await expandAll(tester);
    await readAt(tester, bloc, 2);
    rowNode(targetTitle(0)).requestFocus();
    await tester.pumpAndSettle();
    await scrollToTop(tester);
    expect(currentTitle(), targetTitle(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(currentTitle(), targetTitle(2));
  });

  testWidgets('חץ ואז Tab לפני גמר החשיפה מעבירים את המיקוד לראש הרשימה', (
    tester,
  ) async {
    await tester.runAsync(setUpCompactDb);
    final bloc = await pumpSidebar(tester);
    await expandAll(tester);
    await readAt(tester, bloc, 2);
    rowNode(targetTitle(1)).requestFocus();
    await tester.pumpAndSettle();
    await scrollToTop(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      focused.findAncestorWidgetOfExactType<NavTreeCollapseAllButton>(),
      isNotNull,
    );
    expect(find.text('סימן 1'), findsOneWidget);
  });

  for (final sameFrame in [false, true]) {
    testWidgets('חץ מושהה לא מזיז מיקוד חדש (מיקוד לאחר הפריסה: $sameFrame)', (
      tester,
    ) async {
      await tester.runAsync(setUpCompactDb);
      final bloc = await pumpSidebar(tester);
      await expandAll(tester);
      await readAt(tester, bloc, 2);
      rowNode(targetTitle(0)).requestFocus();
      await tester.pumpAndSettle();
      await scrollToTop(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final newFocus = rowNode(targetTitle(1));
      if (sameFrame) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => newFocus.requestFocus(),
        );
      } else {
        newFocus.requestFocus();
      }
      await tester.pumpAndSettle();
      expect(currentTitle(), targetTitle(1));
    });
  }

  testWidgets('Tab מכותרת ענף מסומנת מציג את כפתור ההרחבה שקיבל מיקוד', (
    tester,
  ) async {
    await tester.runAsync(setUpCompactDb);
    final bloc = await pumpSidebar(tester);
    await expandAll(tester);
    await readAt(tester, bloc, 3);
    final title = 'סימן $compactTargetRoot';
    final heading = rowNode(title);
    heading.requestFocus();
    await tester.pumpAndSettle();
    expect(currentTitle(), title);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(currentTitle(), title);
    expect(FocusManager.instance.primaryFocus, isNot(same(heading)));
    final context = FocusManager.instance.primaryFocus!.context!;
    final box = context.findRenderObject()! as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    expect(top, greaterThan(0));
    expect(top, lessThan(600));
  });

  for (final repeat in [false, true]) {
    testWidgets(
      'חץ אחרי ניקוי חיפוש מגיע לכותרת המסומנת (כולל חץ חוזר: $repeat)',
      (tester) async {
        await tester.runAsync(setUpCompactDb);
        final host = NavPanelSearchHost();
        addTearDown(host.dispose);
        final bloc = await pumpSidebar(tester, searchHost: host);
        await expandAll(tester);
        await readAt(tester, bloc, 2);
        expect(rowNode(targetTitle(0)), isNotNull);
        await scrollToTop(tester);
        expect(rowNode(targetTitle(0)), isNotNull);
        await tester.enterText(find.byType(EditableText), 'סימן 1');
        await _settleRealAsync(tester);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          isEmpty,
        );
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        if (repeat) await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(currentTitle(), targetTitle(repeat ? 1 : 0));
      },
    );
  }

  testWidgets('קפיצה שבוטלה משחררת את הבקשה ואפשר להמשיך בחיצים', (
    tester,
  ) async {
    await tester.runAsync(setUpCompactDb);
    final bloc = await pumpSidebar(tester);
    await expandAll(tester);
    await readAt(tester, bloc, 2);
    rowNode(targetTitle(0)).requestFocus();
    await tester.pumpAndSettle();
    await scrollToTop(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);

    final tree = tester.widget<ScrollablePositionedList>(
      find.byType(ScrollablePositionedList),
    );
    tree.itemScrollController!.listController!.cancelPositioning();
    await tester.pumpAndSettle();
    expect(currentTitle(), targetTitle(0));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(currentTitle(), targetTitle(1));
  });

  testWidgets('סגירת החלונית בזמן חשיפה מבטלת את מקש המעבר המושהה', (
    tester,
  ) async {
    await tester.runAsync(setUpCompactDb);
    final bloc = await pumpSidebar(tester);
    await expandAll(tester);
    await readAt(tester, bloc, 2);
    rowNode(targetTitle(0)).requestFocus();
    await tester.pumpAndSettle();
    await scrollToTop(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    final newFocus = FocusNode();
    addTearDown(newFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Focus(
          focusNode: newFocus,
          autofocus: true,
          child: const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(newFocus));
    expect(tester.takeException(), isNull);
  });

  testWidgets('החלפת ספר באותה חלונית מבטלת מעבר גם אם מזהה המבנה נשאר', (
    tester,
  ) async {
    await tester.runAsync(setUpCompactDb);
    final bloc = await pumpSidebar(tester);
    await expandAll(tester);
    await readAt(tester, bloc, 2);
    rowNode(targetTitle(0)).requestFocus();
    await tester.pumpAndSettle();
    await scrollToTop(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    // הבנייה החוזרת מוסרת מופע ספר אחר לאותו AltTocSidebarView.
    final replacementBloc = await pumpSidebar(tester);
    expect(
      (replacementBloc.state as TextBookLoaded).book,
      isNot(same((bloc.state as TextBookLoaded).book)),
    );
    expect(currentTitle(), targetTitle(0));
    expect(tester.takeException(), isNull);
  });
}

/// שאילתות המסד רצות ב-isolate וזקוקות לזמן אמיתי, בזו אחר זו.
Future<void> _settleRealAsync(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
  }
}

TextBookLoaded _loadedState(TextBook book, {required int visibleLine}) {
  return TextBookLoaded(
    book: book,
    showLeftPane: true,
    content: const ['בראשית א', _line, 'שורה ג', 'שורה ד', 'שורה ה'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: [visibleLine],
    selectedIndex: null,
    searchText: '',
  );
}
