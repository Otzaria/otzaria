import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/settings/services/backup/backup_merge.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';

import '../helpers/memory_settings_cache.dart';

Map<String, dynamic> _semanticJson({
  String query = 'השבת אבדה',
  List<String> facets = const ['/הלכה', '/era/ראשונים'],
  bool includeLexical = false,
  bool groupIdenticalText = false,
  String? lockedBookFacet,
}) => {
  'query': query,
  'facets': facets,
  'includeLexical': includeLexical,
  'groupIdenticalText': groupIdenticalText,
  'lockedBookFacet': ?lockedBookFacet,
};

Bookmark _entry({Map<String, dynamic>? semantic}) => Bookmark.fromJson({
  'ref': 'השבת אבדה',
  'book': TextBook(title: 'השבת אבדה').toJson(),
  'index': 0,
  'isSearch': true,
  'semanticSearch': ?semantic,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late UserStateDatabase database;
  late UserStateListStore store;
  late HistoryRepository repository;
  late HistoryBloc bloc;
  final tabs = <SemanticSearchTab>[];
  var previousInline = false;

  setUp(() async {
    final root = AppPaths.debugProfileDataRootPath;
    if (root == null || AppPaths.cachedDataRootPath != root) {
      throw StateError('History tests require the isolated test profile.');
    }
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('semantic_history_');
    database = UserStateDatabase.openAt('${directory.path}/state.db');
    previousInline = UserStateDatabase.debugWriteInline;
    UserStateDatabase.debugWriteInline = true;
    store = UserStateListStore(database: database);
    repository = HistoryRepository(store: store);
    bloc = HistoryBloc(repository);
    await bloc.stream.firstWhere((state) => state is HistoryLoaded);
  });

  tearDown(() async {
    await bloc.close();
    for (final tab in tabs) {
      tab.dispose();
    }
    tabs.clear();
    store.dispose();
    database.close();
    UserStateDatabase.debugWriteInline = previousInline;
    directory.deleteSync(recursive: true);
  });

  SemanticSearchTab tab(SemanticQueryOptions options) {
    final created = SemanticSearchTab(options: options);
    tabs.add(created);
    return created;
  }

  Future<void> publish(HistoryEvent event) async {
    bloc.add(event);
    await pumpEventQueue();
  }

  test('semantic history: JSON and copy preserve options', () {
    final raw = _semanticJson(lockedBookFacet: '/הלכה/id:7');
    final entry = _entry(semantic: raw);
    final restored = Bookmark.fromJson(
      jsonDecode(jsonEncode(entry.toJson())) as Map<String, dynamic>,
    );
    expect(
      restored.toJson()['semanticSearch'],
      raw,
      reason: 'Semantic history must retain its typed request.',
    );
    expect(
      restored.copyWith(workspaceId: 'desk').toJson()['semanticSearch'],
      raw,
    );
  });

  test('semantic history: key separates kind options and book', () {
    final request = _semanticJson();
    final entries = [
      _entry(),
      _entry(semantic: request),
      _entry(semantic: {...request, 'includeLexical': true}),
      _entry(semantic: {...request, 'groupIdenticalText': true}),
      _entry(semantic: {...request, 'order': 'catalogue'}),
      _entry(semantic: {...request, 'order': 'generation'}),
      _entry(
        semantic: {
          ...request,
          'facets': ['/הלכה'],
        },
      ),
      _entry(semantic: {...request, 'lockedBookFacet': '/הלכה/id:7'}),
    ];
    expect(
      entries.map((entry) => entry.historyKey).toSet(),
      hasLength(8),
      reason: 'Each semantic request and the literal search need distinct identities.',
    );
    expect(
      _entry(
        semantic: {
          ...request,
          'facets': ['/era/ראשונים', '/הלכה', '/הלכה'],
        },
      ).historyKey,
      entries[1].historyKey,
    );
  });

  test('semantic history: legacy search remains literal', () {
    final entry = _entry();
    final restored = Bookmark.fromJson(entry.toJson());
    expect(restored.toJson().containsKey('semanticSearch'), isFalse);
    expect(restored.historyKey, entry.historyKey);
    expect(restored.isSearch, isTrue);
    expect(restored.book.title, 'השבת אבדה');
  });

  test('semantic history: AddHistory persists submitted snapshot', () async {
    final facets = ['/הלכה', '/era/ראשונים'];
    final query = List.filled(15, 'השבת אבדה').join(' ');
    final current = tab(
      SemanticQueryOptions(
        query: query,
        facets: facets,
        includeLexical: false,
        groupIdenticalText: false,
      ),
    );
    final event = AddHistory(current);
    facets.add('/מחשבה');
    current.queryController.text = 'טיוטה שלא הוגשה';
    await publish(event);
    final fresh = HistoryRepository(store: store);
    final saved = await fresh.loadHistory();
    expect(
      saved,
      hasLength(1),
      reason: 'Submitting a semantic tab must persist history.',
    );
    expect(saved.single.book.title, query);
    expect(
      saved.single.toJson()['semanticSearch'],
      _semanticJson(query: query),
    );
    expect(current.createdResultsBloc, isNull);
    expect(current.searchBloc.state.searchQuery, isEmpty);
  });

  test(
    'semantic history: capture and grouped close retain smart tabs',
    () async {
      final first = tab(const SemanticQueryOptions(query: 'צדקה'));
      final second = tab(const SemanticQueryOptions(query: 'חסד'));
      await publish(CaptureStateForHistory(first));
      await publish(FlushHistory());
      expect(
        await repository.loadHistory(),
        hasLength(1),
        reason: 'Lifecycle capture must keep semantic history.',
      );
      await publish(AddHistoryForTabs([first, second]));
      final saved = await repository.loadHistory();
      expect(saved.map((entry) => entry.book.title).toSet(), {'צדקה', 'חסד'});
      expect(
        saved.every((entry) => entry.toJson()['semanticSearch'] is Map),
        isTrue,
      );
      expect(first.createdResultsBloc, isNull);
      expect(second.createdResultsBloc, isNull);
    },
  );

  test('semantic history: deletion targets one typed entry', () async {
    final request = _semanticJson();
    final literal = _entry();
    final smart = _entry(semantic: request);
    final hybrid = _entry(semantic: {...request, 'includeLexical': true});
    await publish(BulkAddHistory([literal, smart, hybrid]));
    expect(
      bloc.state.history,
      hasLength(3),
      reason: 'Typed histories must coexist before deleting one.',
    );
    final index = bloc.state.history.indexWhere(
      (entry) => entry.historyKey == smart.historyKey,
    );
    await publish(RemoveHistory(index));
    expect(
      (await repository.loadHistory()).map((entry) => entry.historyKey).toSet(),
      {literal.historyKey, hybrid.historyKey},
    );
    await publish(BulkAddHistory([hybrid]));
    expect(await repository.loadHistory(), hasLength(2));
  });

  test('semantic history: cloud backup merge keeps options', () {
    final literal = _entry().toJson();
    final request = _semanticJson();
    final smart = _entry(semantic: request).toJson();
    final hybrid = _entry(semantic: {...request, 'includeLexical': true})
        .toJson();
    final older = DateTime.utc(2026, 1);
    final newer = DateTime.utc(2026, 2);
    final merged = BackupMerge.merge(
      {
        'history': [literal, smart],
      },
      {
        'history': [smart, hybrid],
      },
      olderTimestamp: older,
      newerTimestamp: newer,
      now: newer,
    );
    final history = (merged['history'] as List).cast<Map<String, dynamic>>();
    expect(
      history,
      hasLength(3),
      reason: 'Backup merging must preserve literal and semantic requests.',
    );
    expect(
      history.where((entry) => entry['semanticSearch'] != null),
      hasLength(2),
    );
    expect(
      history.singleWhere((entry) => entry['semanticSearch'] == null)['ref'],
      'השבת אבדה',
    );
  });

  test('semantic history: backup import is idempotent across kinds', () {
    final literal = _entry();
    final smart = _entry(semantic: _semanticJson());
    final incoming = [
      smart,
      _entry(semantic: _semanticJson(includeLexical: true)),
    ];
    final first = BackupImportMerge.mergeHistory([literal], incoming);
    expect(
      first.added,
      2,
      reason: 'Import must not collapse smart history into a literal query.',
    );
    final second = BackupImportMerge.mergeHistory(first.merged, incoming);
    expect(second.added, 0);
    expect(
      second.merged.map((entry) => entry.historyKey).toSet(),
      hasLength(3),
    );
  });

  test(
    'semantic history: restored and cloned tabs do not search on startup',
    () {
      final submitted = SemanticSearchTab(
        options: const SemanticQueryOptions(
          query: 'צדקה',
          facets: ['/הלכה', '/base'],
        ),
        lockedBookFacet: '/הלכה/id:7',
        runOnFirstShow: true,
      );
      tabs.add(submitted);
      final restored =
          OpenedTab.fromJson(submitted.toJson()) as SemanticSearchTab;
      final clone = submitted.clone();
      tabs.addAll([restored, clone]);
      for (final candidate in [restored, clone]) {
        expect(candidate.runOnFirstShow, isFalse);
        expect(candidate.createdResultsBloc, isNull);
        expect(candidate.options, submitted.options);
        expect(candidate.lockedBookFacet, submitted.lockedBookFacet);
      }
    },
  );
}
