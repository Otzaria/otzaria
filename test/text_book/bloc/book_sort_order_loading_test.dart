import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _titles = ['מאוחר', 'מוקדם', 'הערות על מוקדם'];
const _selection = ['מוקדם', 'מאוחר'];
const _unresolved = {'הערות על מוקדם'};

class _Settings extends MemoryCacheProvider {
  final events = StreamController<String>.broadcast();
  @override
  Stream<String> get changes => events.stream;
  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject(key, value);
    events.add(key);
  }
}

class _Repository extends TextBookRepository {
  _Repository() : super(fileSystem: FileSystemData.instance);
  var calls = 0;
  final started = Completer<void>();
  final reloaded = Completer<void>();
  Completer<void>? openingGate;

  @override
  Future<({List<String> all, Set<String> rare, Set<String> unresolved})>
  getCommentatorsWithRarity(TextBook book) async {
    if (++calls == 1) {
      started.complete();
      await openingGate?.future;
    }
    if (calls >= 2 && !reloaded.isCompleted) reloaded.complete();
    return (all: _titles, rare: <String>{}, unresolved: _unresolved);
  }

  @override
  Future<({List<CommentatorInfo> commentators, Set<String> rare})>
  getCommentatorsDetailed(TextBook book) async {
    final result = await getCommentatorsWithRarity(book);
    return (
      commentators: [
        for (final title in result.all)
          CommentatorInfo(
            title: title,
            hasResolvedLinks: !_unresolved.contains(title),
            source: title == 'הערות על מוקדם'
                ? BookSource.user
                : BookSource.official,
          ),
      ],
      rare: result.rare,
    );
  }

  @override
  Future<Map<String, BookSource>> getExternalCommentatorSources(
    TextBook book,
  ) async => const {};

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<bool> supportsContinuousReadingMode(TextBook book) async => false;

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => const BookContentRange(
    startLine: 0,
    endLine: 0,
    totalLines: 1,
    lines: ['תוכן'],
  );

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => [
    if (targetBookTitles?.contains('מוקדם') ?? true)
      Link(
        index1: 1,
        index2: 1,
        path2: 'מוקדם',
        heRef: 'מוקדם',
        connectionType: LinkTypes.commentary,
      ),
  ];
}

class _Chronology extends BookChronologyRepository {
  final started = Completer<void>();
  final result = Completer<Map<String, int>>();
  var calls = 0;
  Map<String, BookSource>? sources;

  @override
  Future<Map<String, int>> forCommentators(
    Iterable<String> titles, {
    required Map<String, BookSource> sourceByTitle,
  }) {
    calls++;
    sources = sourceByTitle;
    if (!started.isCompleted) started.complete();
    return result.future;
  }
}

TextBookLoaded _loaded(TextBook book) => TextBookLoaded(
  book: book,
  content: const ['תוכן'],
  fontSize: 20,
  showLeftPane: true,
  showSplitView: false,
  activeCommentators: _selection,
  commentatorGroups: const [
    CommentatorGroup(title: 'שאר מפרשים', commentators: _titles),
  ],
  availableCommentators: _titles,
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0],
  searchText: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dataRoot;
  late _Settings settings;
  late _Repository repository;
  late _Chronology chronology;
  late TextBookBloc bloc;

  setUp(() async {
    dataRoot = await Directory.systemTemp.createTemp('book_order_loading_');
    AppPaths.debugOverrideDataRootPath(dataRoot.path);
    settings = _Settings();
    await Settings.init(cacheProvider: settings);
    DataRepository.instance.library = Future.value(Library(categories: []));
    repository = _Repository();
    chronology = _Chronology();
    final book = TextBook(title: 'ספר פתוח', source: BookSource.user);
    bloc = TextBookBloc(
      repository: repository,
      chronologyRepository: chronology,
      initialState: TextBookInitial.named(book, 0, true, const []),
    );
    bloc.emit(_loaded(book));
  });

  tearDown(() async {
    final openingGate = repository.openingGate;
    if (openingGate != null && !openingGate.isCompleted) openingGate.complete();
    if (!chronology.result.isCompleted) chronology.result.complete({});
    await pumpEventQueue();
    await bloc.close();
    await settings.events.close();
    DataRepository.instance.invalidateLibraryCache();
    AppPaths.debugOverrideDataRootPath(null);
    await dataRoot.delete(recursive: true);
  });

  Future<void> select(BookSortOrder order) =>
      Settings.setValue(SettingsRepository.keyBookSortOrder, order.name);

  test(
    'שינוי מיון בפתיחה משאיר את שחזור הבחירה וטעינת הקישורים פעילים',
    () async {
      await bloc.close();
      final book = TextBook(title: 'ספר עם בחירה שמורה');
      await TextBookPerBookSettings.mutate(
        book,
        (_) => TextBookPerBookSettings(activeCommentators: const ['מוקדם']),
      );
      final openingGate = Completer<void>();
      repository.openingGate = openingGate;
      bloc = TextBookBloc(
        repository: repository,
        chronologyRepository: chronology,
        protectionLoader: (_) async => BookProtection.none,
        bookNotesLoader: (_) async => BookNotes.empty,
        initialState: TextBookInitial.named(book, 0, true, const []),
      );
      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
        ),
      );
      await repository.started.future.timeout(const Duration(seconds: 3));
      final opening = bloc.state as TextBookLoaded;
      expect(opening.activeCommentators, isEmpty);
      expect(opening.linksLoading, isTrue);

      await select(BookSortOrder.chronological);
      await chronology.started.future.timeout(const Duration(seconds: 3));
      final states = bloc.stream
          .where((state) => state is TextBookLoaded)
          .cast<TextBookLoaded>();
      final restored = states.firstWhere(
        (state) => state.activeCommentators.isNotEmpty && !state.linksLoading,
      );
      openingGate.complete();
      final loaded = await restored.timeout(const Duration(seconds: 3));
      expect(loaded.activeCommentators, ['מוקדם']);
      expect(loaded.links.map((link) => link.path2), ['מוקדם']);
      expect(loaded.unresolvedCommentators, _unresolved);
      expect(chronology.result.isCompleted, isFalse);

      final sorted = states.firstWhere(
        (state) =>
            state.commentatorGroups.any((group) => group.deathYears.isNotEmpty),
      );
      chronology.result.complete({'מאוחר': 1800, 'מוקדם': 1204});
      expect(
        (await sorted.timeout(const Duration(seconds: 3))).activeCommentators,
        ['מוקדם'],
      );
    },
  );

  test(
    'changing catalog to chronological reloads years without selection',
    () async {
      await select(BookSortOrder.chronological);
      await chronology.started.future.timeout(const Duration(seconds: 3));
      expect(chronology.sources, {
        'מאוחר': BookSource.official,
        'מוקדם': BookSource.official,
        'הערות על מוקדם': BookSource.user,
      });
      expect((bloc.state as TextBookLoaded).activeCommentators, _selection);
      chronology.result.complete({'מאוחר': 1800, 'מוקדם': 1204});
      final loaded = await bloc.stream
          .where(
            (state) =>
                state is TextBookLoaded &&
                state.commentatorGroups.any(
                  (group) => group.deathYears.isNotEmpty,
                ),
          )
          .cast<TextBookLoaded>()
          .first
          .timeout(const Duration(seconds: 3));
      expect(loaded.activeCommentators, _selection);
      expect(loaded.unresolvedCommentators, _unresolved);
      expect(
        orderCommentatorGroups(
          loaded.commentatorGroups,
          BookSortOrder.chronological,
        ).expand((group) => group.commentators),
        ['מוקדם', 'הערות על מוקדם', 'מאוחר'],
      );
    },
  );

  test(
    'returning to catalog ignores pending chronology without selection',
    () async {
      await select(BookSortOrder.chronological);
      await chronology.started.future.timeout(const Duration(seconds: 3));
      await select(BookSortOrder.catalog);
      await repository.reloaded.future.timeout(const Duration(seconds: 3));
      bool catalogReady(TextBookLoaded state) =>
          state.commentatorsLoaded &&
          state.commentatorGroups.every((group) => group.deathYears.isEmpty);
      final current = bloc.state as TextBookLoaded;
      final catalog = catalogReady(current)
          ? current
          : await bloc.stream
                .where((state) => state is TextBookLoaded)
                .cast<TextBookLoaded>()
                .firstWhere(catalogReady)
                .timeout(const Duration(seconds: 3));
      expect(chronology.result.isCompleted, isFalse);
      expect(catalog.activeCommentators, _selection);
      chronology.result.complete({'מאוחר': 1800, 'מוקדם': 1204});
      await pumpEventQueue();
      final loaded = bloc.state as TextBookLoaded;
      expect(loaded, same(catalog));
      expect(chronology.calls, 1);
      expect(
        loaded.commentatorGroups.every((group) => group.deathYears.isEmpty),
        isTrue,
      );
      expect(
        loaded.commentatorGroups.expand((group) => group.commentators),
        _titles,
      );
      expect(loaded.activeCommentators, _selection);
      expect(loaded.unresolvedCommentators, _unresolved);
    },
  );
}
