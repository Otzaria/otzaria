import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

class _MockHistoryBloc extends Mock implements HistoryBloc {}

class _StubTabsBloc extends Mock implements TabsBloc {
  @override
  TabsState get state => TabsState.initial();
}

class _MockNavigationBloc extends Mock implements NavigationBloc {}

class _MockWorkspaceBloc extends Mock implements WorkspaceBloc {}

class _MockPersonalNotesRepository extends Mock
    implements PersonalNotesRepository {}

class _MockBookOpenCoordinator extends Mock implements BookOpenCoordinator {}

class _MockCalendarCubit extends Mock implements CalendarCubit {}

class _PluginRegistry extends PluginRegistryRepository {
  @override
  Future<bool?> getPermission(String pluginId, String permission) async => true;
}

/// `search.query` של תוסף עם רג'קס חוצה רווחים, מול המנוע: המנות, הדפדוף,
/// `truncated` והביטול כפי שמתועד ב-docs/plugin-sdk/API_REFERENCE.md.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  const wanted = 120;
  const many = 100001;
  late SeforimTestLibrary fixture;
  late PluginBridgeAdapter adapter;

  setUpAll(() async {
    if (!ready) return;
    fixture = await SeforimTestLibrary.create([
      TestLibraryBook(1, 'ספר', [
        for (var i = 0; i < wanted; i++) ...[
          'מאימתי קורין את שמע בערבין',
          'קורין את שמע מאימתי',
        ],
      ]),
      TestLibraryBook(2, 'ספר גדול', List.filled(many, 'אבגד הוזח')),
    ]);
    final now = DateTime(2026);
    adapter = PluginBridgeAdapter(
      InstalledPlugin(
        pluginId: 'test.plugin',
        name: 'Test Plugin',
        version: '1.0.0',
        installPath: '/',
        entrypointPath: 'index.html',
        enabled: true,
        pinned: true,
        manifest: PluginManifest(
          schemaVersion: 1,
          id: 'test.plugin',
          name: 'Test Plugin',
          version: '1.0.0',
          description: '',
          author: '',
          homepage: '',
          entrypoint: 'index.html',
          minAppVersion: '1.0.0',
          sdkVersion: '1.x',
          permissions: const [],
          networkEnabled: false,
          networkAllowlist: const [],
          toolTabTitle: 'Test Plugin',
          toolTabOrder: 1,
          defaultPinned: true,
          publishedDataTypes: const [],
        ),
        installedAt: now,
        updatedAt: now,
      ),
      dependencies: PluginBridgeDependencies(
        historyBloc: _MockHistoryBloc(),
        tabsBloc: _StubTabsBloc(),
        navigationBloc: _MockNavigationBloc(),
        calendarCubit: _MockCalendarCubit(),
        workspaceBloc: _MockWorkspaceBloc(),
        searchRepository: fixture.repository,
        personalNotesRepository: _MockPersonalNotesRepository(),
        bookOpenCoordinator: _MockBookOpenCoordinator(),
        themePayloadBuilder: () => <String, dynamic>{},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
      ),
      pluginRepository: _PluginRegistry(),
    );
  });

  tearDownAll(() async {
    if (ready) await fixture.dispose();
  });

  Future<(Object?, List<Map<String, dynamic>>)> query(
    String pattern,
    Map<String, dynamic> args, {
    FutureOr<void> Function(Map<String, dynamic> chunk)? onChunk,
  }) async {
    final chunks = <Map<String, dynamic>>[];
    final outcome = await adapter.execute(
      'search',
      'query',
      {'query': pattern, 'regex': true, '__streamId': 'line_regex', ...args},
      eventSink: (topic, payload) async {
        final chunk = payload['chunk'] as Map<String, dynamic>;
        chunks.add(chunk);
        await onChunk?.call(chunk);
      },
    );
    return (outcome, chunks);
  }

  List<int> lines(List<Map<String, dynamic>> chunks) => [
    for (final chunk in chunks)
      for (final result in chunk['results'] as List)
        (result as Map)['index'] as int,
  ];

  group('רג׳קס חוצה רווחים של תוסף', () {
    test('התוצאות במנות של עד 50, ואחריהן הספירה', () async {
      final (outcome, chunks) = await query(r'/^מאימתי.*שמע/', {
        'limit': 100,
        'includeBookCounts': true,
      });
      expect(outcome, containsPair('completed', true));
      expect(lines(chunks), [for (var i = 0; i < 100; i++) i * 2]);
      expect(
        chunks.map((chunk) => (chunk['results'] as List).length),
        everyElement(lessThanOrEqualTo(50)),
      );
      expect(chunks.first['total'], isNull);
      expect(chunks.last['total'], wanted);
      expect(chunks.last['truncated'], isFalse);
      expect(
        (chunks.last['bookCounts'] as List).single,
        containsPair('count', wanted),
      );
    });

    test('הדף הבא ממשיך אחרי הקודם, עם אותה ספירה', () async {
      final (_, chunks) = await query(r'/^מאימתי.*שמע/', {
        'limit': 15,
        'offset': 110,
      });
      expect(lines(chunks), [for (var i = 110; i < wanted; i++) i * 2]);
      expect(chunks.last['total'], wanted);
    });

    test('יותר מ-100,000 שורות תואמות: truncated', () async {
      final (_, chunks) = await query(r'/^אבגד הוזח$/', {'limit': 1});
      expect(chunks.last['total'], 100000);
      expect(chunks.last['truncated'], isTrue);
    });

    test('ביטול באמצע הסריקה עוצר את החיפוש', () async {
      final (outcome, chunks) = await query(
        r'/^אבגד הוזח$/',
        {'limit': 50},
        onChunk: (_) => adapter.execute('search', 'query', {
          '__cancelStreamId': 'line_regex',
        }),
      );
      expect(outcome, containsPair('cancelled', true));
      expect(chunks.map((chunk) => chunk['total']), everyElement(isNull));
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
