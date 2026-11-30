import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_external_search_service.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/external_search_results_section.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

class _SearchBloc extends SearchBloc {
  _SearchBloc(SearchState state) {
    emit(state);
  }
  void set(SearchState state) => emit(state);
}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

Future<void> main() async {
  final ready = await tryInitSearchEngine();
  setUp(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'unsupported providers cannot run or return stale results in source-bold scope',
    (tester) async {
      const plugin = 'source-bold-test';
      const provider = 'source-bold-provider';
      final registry = PluginSearchDialogRegistry.instance;
      registry.registerPayload(plugin, {
        'id': 'external',
        'type': 'checkbox',
        'title': 'מקור חיצוני',
        'openPluginOnSubmit': false,
        'resultsProvider': provider,
        'resultsTitle': 'מקור חיצוני',
      });
      final requests = <Map<String, dynamic>>[];
      final service = PluginExternalSearchService.forTesting((
        _,
        _,
        payload, {
        preferBackground = false,
      }) async {
        requests.add(payload);
      })..register(provider, plugin);
      const ordinary = SearchState(
        searchQuery: 'דין',
        configuration: SearchConfiguration(
          searchMode: SearchMode.exact,
          pluginSearchSelections: {'source-bold-test/external': true},
        ),
      );
      final bold = ordinary.copyWith(
        configuration: ordinary.configuration.copyWith(boldOnly: true),
      );
      final bloc = _SearchBloc(bold);
      final tab = SearchingTab('חיפוש', 'דין', searchBloc: bloc);
      final settings = _SettingsBloc();
      whenListen(
        settings,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial(),
      );
      addTearDown(() async {
        registry.removeAll(plugin);
        service.removePlugin(plugin);
        tab.dispose();
        await bloc.close();
        await settings.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<SettingsBloc>.value(
            value: settings,
            child: Scaffold(
              body: CustomScrollView(
                slivers: [
                  ExternalSearchResultsSection(
                    tab: tab,
                    searchService: service,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(requests, isEmpty);
      expect(tab.externalSearchStatus.value, isNull);
      expect(find.textContaining('לא נמצאו תוצאות'), findsNothing);

      bloc.set(ordinary);
      await tester.pump();
      expect(requests, hasLength(1));
      expect(tab.externalSearchStatus.value!.loading, isTrue);
      final pendingId = requests.single['requestId'] as String;
      bloc.set(bold);
      await tester.pump();
      expect(tab.externalSearchStatus.value, isNull);
      service.respond(
        plugin,
        pendingId,
        results: [
          {'title': 'תוצאה ישנה', 'externalId': 1, 'hitCount': 4},
        ],
        totalBooks: 1,
        totalHits: 4,
      );
      await tester.pumpAndSettle();
      expect(find.text('תוצאה ישנה'), findsNothing);
      expect(tab.externalSearchStatus.value, isNull);
      expect(tab.externalSearchSummary.value, isNull);

      bloc.set(ordinary);
      await tester.pump();
      expect(requests, hasLength(2));
      service.respond(
        plugin,
        requests.last['requestId'] as String,
        results: [
          {'title': 'תוצאה חדשה', 'externalId': 2, 'hitCount': 2},
        ],
        totalBooks: 1,
        totalHits: 2,
      );
      await tester.pumpAndSettle();
      expect(find.text('תוצאה חדשה'), findsOneWidget);
      expect(tab.externalSearchStatus.value!.hits, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !ready,
  );
}
