import 'dart:io';

import 'package:flutter/material.dart';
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
import 'package:path/path.dart' as p;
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
const _count = 1000;

/// #5994: חלונית "מבנים" בנתה את כל הכותרות כפריט אחד של הרשימה. כל מעבר
/// כותרת בקריאה וכל גלילה של החלונית עברו על עץ הנגישות של כל השורות,
/// גם אלה שמחוץ לחלון (1,000 כותרות: כ-21,000 צמתים בכל פריים).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final provider = DatabaseLibraryProvider.instance;
  final previousDataRoot = AppPaths.cachedDataRootPath;
  late Directory tempDir;

  /// [_count] כותרות ראשיות; שורה 1 ממופה לראשונה, שורה 2 לאחת לפני האחרונה.
  Future<void> setUpDb() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_alt_toc_lazy');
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
    for (var i = 0; i < _count; i++) {
      db.execute('INSERT INTO tocText VALUES (?, ?)', [
        100 + i,
        'סימן ${i + 1}',
      ]);
      db.execute(
        'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, '
        'lineId, hasChildren) VALUES (?, 1, NULL, ?, 1, 2, 0)',
        [100 + i, 100 + i],
      );
    }
    db.execute('COMMIT');
    db.execute('INSERT INTO line_alt_toc VALUES (2, 1, 100), (3, 1, ?)', [
      100 + _count - 2,
    ]);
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
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<TextBookBloc>.value(
            value: bloc,
            child: SizedBox(
              width: 400,
              height: 800,
              child: AltTocSidebarView(
                book: book,
                closeLeftPaneCallback: () {},
                lines: lines,
              ),
            ),
          ),
        ),
      ),
    );
    await _settleRealAsync(tester);
    await tester.pumpAndSettle();
    return bloc;
  }

  int builtTiles() =>
      find.byType(NavTreeTile, skipOffstage: false).evaluate().length;

  testWidgets('נבנות רק הכותרות שבחלון ובשוליו, לא כל $_count', (
    tester,
  ) async {
    await tester.runAsync(setUpDb);
    await pumpSidebar(tester);

    expect(find.text('סימן 1'), findsOneWidget);
    expect(builtTiles(), lessThan(60));
  });

  for (final startLine in [1, 0]) {
    testWidgets(
      'מעבר בקריאה לכותרת רחוקה גולל אליה ומסמן אותה (שורת פתיחה $startLine)',
      (
        tester,
      ) async {
        await tester.runAsync(setUpDb);
        final bloc = await pumpSidebar(tester, visibleLine: startLine);
        final book = (bloc.state as TextBookLoaded).book;

        // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
        bloc.emit(_loadedState(book, visibleLine: 2));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await _settleRealAsync(tester);
        await tester.pumpAndSettle();

        final target = find.text('סימן ${_count - 1}');
        expect(target, findsOneWidget);
        final tile = find.ancestor(
          of: target,
          matching: find.byType(NavTreeTile),
        );
        expect(tester.widget<NavTreeTile>(tile).isSelected, isTrue);
        final rect = tester.getRect(tile);
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(800));
        expect(builtTiles(), lessThan(60));
      },
    );
  }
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
    content: const ['בראשית א', _line, 'שורה ג', 'שורה ד'],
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
