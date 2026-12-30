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
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../../helpers/seforim_fixture_db.dart';
import '../../test_helpers/memory_cache_provider.dart';

/// סופר קריאות קישורים; כל קריאה מחזירה קישור לכל יעד מבוקש.
class _CountingRepository extends TextBookRepository {
  _CountingRepository() : super(fileSystem: FileSystemData.instance);

  final calls = <({List<String>? targets, int start, int end})>[];
  final failCalls = <int>{};

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    final targets = targetBookTitles?.toList();
    calls.add((targets: targets, start: startIndex, end: endIndex));
    if (failCalls.contains(calls.length)) throw StateError('כשל בדיקה');
    return [
      for (final target in targets ?? const ['רש"י', 'רמב"ן'])
        Link(
          heRef: target,
          index1: startIndex + 1,
          path2: target,
          index2: 1,
          connectionType: 'commentary',
        ),
    ];
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await SqliteDataProvider.instance.getBookTocFromDb(
      SeforimFixtureIds.bereshitTitle,
    );
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _waitIdle(TextBookBloc bloc) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  await _settle();
  while ((bloc.state as TextBookLoaded).linksLoading) {
    if (DateTime.now().isAfter(deadline)) fail('הטעינה לא הסתיימה');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  await _settle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late _CountingRepository repository;
  late TextBook book;

  // פרק של 30 שורות (40..69), כמו שכרטיסיית המפרשים שולחת בכל לחיצה בו.
  final chapter = List<int>.generate(30, (i) => 40 + i);

  // ברירת המחדל של האפליקציה: מפרשים לצד הטקסט (splitedView=true).
  TextBookLoaded loaded({bool splitView = true}) => TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: List<String>.filled(400, 'טקסט'),
    fontSize: 18,
    showSplitView: splitView,
    showPageShapeView: false,
    activeCommentators: const ['רש"י'],
    commentatorGroups: const [],
    availableCommentators: const ['רש"י', 'רמב"ן'],
    commentatorsLoaded: true,
    hasExplicitCommentators: true,
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [40, 41, 42],
    selectedIndex: 41,
    searchText: '',
  );

  Future<TextBookBloc> openTab({bool splitView = true}) async {
    final bloc = TextBookBloc(
      repository: repository,
      initialState: TextBookInitial.named(book, 0, false, const []),
    );
    bloc.emit(loaded(splitView: splitView));
    // הלחיצה הראשונה בפרק: קריאה אחת של כל היעדים.
    bloc.add(LoadAllLinksForIndices(chapter));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(1));
    expect(repository.calls.single.targets, isNull);
    return bloc;
  }

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    temp = Directory.systemTemp.createTempSync('comm-tab-same-chapter-');
    AppPaths.debugOverrideDataRootPath(temp.path);
    final fixture = SeforimFixtureDb.create(temp, SeforimFixtureVariant.full);
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      fixture,
    );
    await SqliteDataProvider.instance.initialize();
    book = TextBook(
      title: SeforimFixtureIds.bereshitTitle,
      categoryId: SeforimFixtureIds.torahCategoryId,
    );
    repository = _CountingRepository();
  });

  tearDown(() async {
    await SqliteDataProvider.instance.dispose();
    DbReadWorker.disposeForTesting();
    AppPaths.debugOverrideDataRootPath(null);
    temp.deleteSync(recursive: true);
  });

  test('לחיצות נוספות באותו פרק אינן קוראות שוב את הקישורים', () async {
    final bloc = await openTab();
    final linksAfterFirst = (bloc.state as TextBookLoaded).links;
    for (final line in [45, 50, 60, 69]) {
      bloc.add(UpdateSelectedIndex(line));
      bloc.add(LoadAllLinksForIndices(chapter));
      await _waitIdle(bloc);
    }
    final state = bloc.state as TextBookLoaded;
    expect(repository.calls, hasLength(1));
    expect(state.links, same(linksAfterFirst));
    expect(state.links.map((l) => l.path2).toSet(), {'רש"י', 'רמב"ן'});
    expect(state.linksLoading, isFalse);
    await bloc.close();
  });

  test('חלק מהפרק שכבר נטען אינו נקרא שוב; פרק אחר נקרא', () async {
    final bloc = await openTab();
    bloc.add(LoadAllLinksForIndices(chapter.sublist(5, 10)));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(1));
    bloc.add(LoadAllLinksForIndices(List<int>.generate(30, (i) => 300 + i)));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(2));
    expect(repository.calls.last.targets, isNull);
    await bloc.close();
  });

  test('פרק קודם, שסופו בתוך החלון שנטען, נקרא', () async {
    final bloc = await openTab();
    bloc.add(LoadAllLinksForIndices(List<int>.generate(30, (i) => 300 + i)));
    await _waitIdle(bloc);
    // החלון 120..499 מסתיים בתוך 150..529, אבל מתחיל לפניו.
    bloc.add(LoadAllLinksForIndices(List<int>.generate(30, (i) => 270 + i)));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(3));
    expect(repository.calls.last.start, 120);
    await bloc.close();
  });

  test('רענון קישורי החלון מחייב קריאה חדשה בלחיצה הבאה', () async {
    final bloc = await openTab();
    bloc.add(const RefreshLinksForCurrentWindow(reason: 'test'));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(2));
    expect(repository.calls.last.targets, ['רש"י']);
    bloc.add(LoadAllLinksForIndices(chapter));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(3));
    expect(repository.calls.last.targets, isNull);
    expect(
      (bloc.state as TextBookLoaded).links.map((l) => l.path2).toSet(),
      containsAll(<String>['רש"י', 'רמב"ן']),
    );
    await bloc.close();
  });

  test('שינוי מפרשים ע"י המשתמש מחייב קריאה חדשה בלחיצה הבאה', () async {
    final bloc = await openTab();
    bloc.add(const UpdateCommentators(['רמב"ן'], isUserAction: true));
    await _waitIdle(bloc);
    final reads = repository.calls.length;
    expect(reads, greaterThan(1));
    bloc.add(LoadAllLinksForIndices(chapter));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(reads + 1));
    expect(repository.calls.last.targets, isNull);
    await bloc.close();
  });

  test('קריאה שנכשלה אינה נחשבת טעונה', () async {
    repository.failCalls.add(1);
    final bloc = TextBookBloc(
      repository: repository,
      initialState: TextBookInitial.named(book, 0, false, const []),
    );
    bloc.emit(loaded());
    bloc.add(LoadAllLinksForIndices(chapter));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(1));
    bloc.add(LoadAllLinksForIndices(chapter));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(2));
    expect((bloc.state as TextBookLoaded).links, isNotEmpty);
    expect((bloc.state as TextBookLoaded).linksLoading, isFalse);
    await bloc.close();
  });

  test('טעינה פעילה: הלחיצה ממתינה וקוראת אחריה', () async {
    final bloc = await openTab();
    bloc.add(const RefreshLinksForCurrentWindow(reason: 'test'));
    bloc.add(LoadAllLinksForIndices(chapter));
    await _waitIdle(bloc);
    expect(repository.calls, hasLength(3));
    expect(repository.calls.last.targets, isNull);
    await bloc.close();
  });

  test('מפרשים מתחת לשורה: טעינת הקורא מחליפה, והכרטיסייה קוראת שוב', () async {
    final bloc = await openTab(splitView: false);
    bloc.add(const UpdateSelectedIndex(45));
    bloc.add(LoadAllLinksForIndices(chapter));
    await _waitIdle(bloc);
    // הקורא טוען את המפרשים המוצגים בלבד ומחליף את רשימת כל היעדים;
    // לכן הכרטיסייה חייבת לקרוא שוב, כמו היום.
    expect(repository.calls.map((c) => c.targets), [
      null,
      ['רש"י'],
      null,
    ]);
    expect(
      (bloc.state as TextBookLoaded).links.map((l) => l.path2).toSet(),
      {'רש"י', 'רמב"ן'},
    );
    await bloc.close();
  });
}
