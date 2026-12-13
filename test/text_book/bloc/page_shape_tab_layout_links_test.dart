// issue #5642: הקישורים נטענים לפי מפרשי הלשונית ולא לפי ההגדרה המשותפת,
// אחרת טורי הלשונית נשארים בלי טקסט.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

import '../../helpers/seforim_fixture_db.dart';
import '../../test_helpers/memory_cache_provider.dart';

const _shared = 'מגן אברהם';
const _own = 'משנה ברורה';

class _Repository extends TextBookRepository {
  _Repository() : super(fileSystem: FileSystemData.instance);

  final targets = <List<String>?>[];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    targets.add(targetBookTitles?.toList());
    return const [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    temp = Directory.systemTemp.createTempSync('page-shape-tab-links-');
    AppPaths.debugOverrideDataRootPath(temp.path);
    final fixture = SeforimFixtureDb.create(temp, SeforimFixtureVariant.full);
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      fixture,
    );
    await SqliteDataProvider.instance.initialize();
  });

  tearDown(() async {
    await SqliteDataProvider.instance.dispose();
    DbReadWorker.disposeForTesting();
    AppPaths.debugOverrideDataRootPath(null);
    try {
      temp.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  Future<List<String>?> loadTargets(TabPageShapeLayout? layout) async {
    final book = TextBook(title: 'שולחן ערוך אורח חיים');
    await PageShapeSettingsManager.saveConfiguration(book.title, {
      'left': _shared,
      'right': null,
      'bottom': null,
      'bottomRight': null,
    });
    final repository = _Repository();
    final bloc = TextBookBloc(
      repository: repository,
      initialState: TextBookInitial.named(book, 0, false, const []),
      pageShapeLayout: layout,
    );
    addTearDown(bloc.close);
    bloc.emit(
      TextBookLoaded(
        book: book,
        showLeftPane: false,
        content: const ['טקסט'],
        fontSize: 18,
        showSplitView: false,
        showPageShapeView: true,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [_shared, _own],
        commentatorsLoaded: true,
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        removeNikud: false,
        visibleIndices: const [0],
        selectedIndex: 0,
        searchText: '',
      ),
    );
    bloc.add(const RefreshLinksForCurrentWindow(reason: 'test'));
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (repository.targets.isEmpty) {
      if (DateTime.now().isAfter(deadline)) fail('הקישורים לא נטענו');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return repository.targets.single;
  }

  test('בלי בחירת לשונית - נטענים מפרשי ההגדרה המשותפת', () async {
    expect(await loadTargets(TabPageShapeLayout()), [_shared]);
  });

  test('בחירת הלשונית קובעת אילו קישורים נטענים', () async {
    final layout = TabPageShapeLayout()
      ..setOverride(
        PageShapeTabLayout(
          commentators: const {'left': _own},
          visibility: const {},
        ),
      );
    addTearDown(layout.dispose);

    expect(await loadTargets(layout), [_own]);
  });
}
