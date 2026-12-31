import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/plugins/repository/plugin_correction_draft_repository.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_context_menu_item.dart';
import 'package:otzaria/plugins/models/plugin_permission_grant.dart';
import 'package:otzaria/plugins/models/plugin_toolbar_item.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_external_search_service.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/plugin_in_book_search_service.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/plugins/services/plugin_lazy_activation_service.dart';
import 'package:otzaria/plugins/services/plugin_shortcut_registry.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/plugins/declarative/models/declarative_program.dart';
import 'package:otzaria/plugins/declarative/services/declarative_plugin_host_service.dart';
import 'package:otzaria/models/books.dart';

import '../../test_helpers/plugin_usage_harness.dart' show usagePlugin;

class _FakeRepo implements PluginRegistryRepository {
  @override
  Future<InstalledPlugin?> getPlugin(String id) async =>
      usagePlugin(id, sourceType: 'development');

  @override
  Future<void> setPermission(String id, String perm, bool granted) async {}

  @override
  Future<List<PluginPermissionGrant>> getPluginPermissions(String id) async =>
      [];

  @override
  Future<List<String>> getGrantedPermissionNames(String id) async => [];

  @override
  Future<String?> getNewTabPageOwner() async => null;

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async => [];

  @override
  Future<List<InstalledPlugin>> getDevelopmentPlugins() async => [];

  /// ניתוק שביקש רישום ביומן; במסד הרישום באותה טרנזקציה (#7883).
  final detachedWithClosure = <String>[];

  @override
  Future<void> detachDevelopmentPlugin(
    String id, {
    bool reloadPluginList = true,
    bool recordTabClosure = false,
  }) async {
    if (recordTabClosure) detachedWithClosure.add(id);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeDeclarativeHost implements DeclarativePluginHost {
  final removed = <String>[];

  @override
  void removePlugin(String pluginId) => removed.add(pluginId);

  @override
  Future<void> syncPlugins(List<InstalledPlugin> plugins) async {}

  @override
  Future<void> readerBookChanged(Book? book, {required String context}) async {}

  @override
  Future<void> dispatchAction(
    String pluginId,
    CompiledDeclarativeAction action,
  ) async {}

  @override
  Future<void> dispatchSelectionAction(
    String pluginId,
    Map<String, dynamic> actionTemplate,
    Map<String, dynamic> selectionPayload,
  ) async {}

  @override
  Future<void> dispatchLibraryBookAction(
    String pluginId,
    Map<String, dynamic> actionTemplate,
    Map<String, dynamic> bookPayload,
  ) async {}

  @override
  void dispose() {}
}

Map<String, dynamic> _highlightPayload() => {
  'highlightId': 'h1',
  'bookId': 'book',
  'sectionIndex': 1,
  'range': {
    'type': 'text-range-v1',
    'schemaVersion': 1,
    'layer': 'source',
    'sourceTextHash':
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    'start': {'grapheme': 2, 'codePoint': 2, 'utf16': 2},
    'end': {'grapheme': 6, 'codePoint': 6, 'utf16': 6},
    'exactText': 'טקסט',
    'beforeText': {
      'raw': 'לפני',
      'normalized': 'לפני',
      'maxGraphemes': 30,
      'actualGraphemes': 4,
      'truncatedAtBoundary': true,
    },
    'afterText': {
      'raw': 'אחרי',
      'normalized': 'אחרי',
      'maxGraphemes': 30,
      'actualGraphemes': 4,
      'truncatedAtBoundary': true,
    },
    'occurrenceIndexInSection': 0,
    'occurrenceCountInSection': 1,
  },
  'style': {'backgroundColor': '#FFE066', 'opacity': 0.7, 'priority': 3},
};

void main() {
  const toolbarItem = PluginToolbarItem(
    id: 'button',
    title: 'Button',
    icon: 'apps_24_regular',
  );
  const menuItem = PluginContextMenuItem(id: 'item', label: 'Item');

  late Database correctionDb;

  setUp(() {
    correctionDb = sqlite3.openInMemory();
    PluginCorrectionSessionService.instance.draftRepository =
        PluginCorrectionDraftRepository.direct(correctionDb);
  });

  tearDown(() async {
    PluginNewTabPageRegistry.instance.remove('p1');
    PluginNewTabPageRegistry.instance.remove('p2');
    PluginCorrectionSessionService.instance.removeOwner('p1');
    PluginCorrectionSessionService.instance.removeOwner('p2');
    PluginToolbarRegistry.instance.removeAll('p1');
    ContextMenuRegistry.instance.removeAll('p1');
    PluginShortcutRegistry.instance.removeAll('p1');
    PluginHighlightRegistry.instance.removePlugin('p1');
    PluginLazyActivationService.instance.removePlugin('p1');
    PluginExternalSearchService.instance.removePlugin('p1');
    PluginInBookSearchService.instance.removePlugin('p1');
    PluginLazyActivationService.instance.backgroundDeactivator = null;
    await _idle();
    correctionDb.close();
  });

  Future<void> revoke(String permission) async {
    final bloc = PluginSystemBloc(repository: _FakeRepo());
    addTearDown(bloc.close);
    bloc.add(
      SetPluginPermissionRequested(
        pluginId: 'p1',
        permission: permission,
        granted: false,
      ),
    );
    await expectLater(bloc.stream, emitsThrough(isA<PluginSystemLoaded>()));
  }

  for (final permission in ['navigation.write', pluginNewTabPagePermission]) {
    test('שלילת $permission משחררת בעלות בכפתור לשונית חדשה', () async {
      final registry = PluginNewTabPageRegistry.instance;
      expect(registry.register('p1'), isTrue);
      expect(registry.register('p2'), isFalse);
      await revoke(permission);
      expect(registry.register('p2'), isTrue);
      expect(registry.activePluginId, 'p2');
    });
  }

  test('revoking reader.toolbar removes the plugin toolbar items', () async {
    PluginToolbarRegistry.instance.register('p1', toolbarItem);

    await revoke('reader.toolbar');

    expect(PluginToolbarRegistry.instance.getAll(), isEmpty);
  });

  test('revoking reader.context_menu removes the context menu items', () async {
    ContextMenuRegistry.instance.register('p1', menuItem);

    await revoke('reader.context_menu');

    expect(ContextMenuRegistry.instance.getAll(), isEmpty);
  });

  test('revoking app.shortcuts removes runtime plugin shortcuts', () async {
    PluginShortcutRegistry.instance.registerPayload('p1', {
      'id': 'runtime-command',
      'label': 'פעולה',
      'key': 'ctrl+alt+r',
      'command': 'run',
    });

    await revoke('app.shortcuts');

    expect(PluginShortcutRegistry.instance.getAll(), isEmpty);
  });

  test('revoking reader.highlight removes the plugin highlights', () async {
    PluginHighlightRegistry.instance.setHighlight(
      ownerPluginId: 'p1',
      payload: _highlightPayload(),
    );

    await revoke('reader.highlight');

    expect(
      PluginHighlightRegistry.instance.getAllHighlights(
        bookId: 'book',
        sectionIndex: 1,
      ),
      isEmpty,
    );
  });

  group('סשני תיקון מקומיים', () {
    final events = <(String, Map<String, dynamic>)>[];

    Future<void> beginFor(String owner, String tab) =>
        PluginCorrectionSessionService.instance.begin(
          owner: owner,
          tabId: tab,
          bookId: 'ספר',
          bookUid: 'id:1',
          libraryVersion: '1',
          loadSource: (_) async => 'מקור',
          onEvent: (topic, payload) => events.add((topic, payload)),
        );

    setUp(events.clear);

    test(
      'שלילת reader.local_edit מסיימת את הסשן עם plugin_unavailable',
      () async {
        await beginFor('p1', 'tab-1');

        await revoke('reader.local_edit');
        await _idle();

        expect(
          PluginCorrectionSessionService.instance.hasSessionForTab('tab-1'),
          isFalse,
        );
        expect(events.single.$1, 'reader.correctionSessionEnded');
        expect(events.single.$2['reason'], 'plugin_unavailable');
      },
    );

    test('ניתוק תוסף פיתוח מסיים את הסשן שלו', () async {
      await beginFor('p1', 'tab-1');
      final closures = PluginTabClosures.memory();
      addTearDown(closures.dispose);
      final repo = _FakeRepo();
      final bloc = PluginSystemBloc(repository: repo, tabClosures: closures);
      addTearDown(bloc.close);

      bloc.add(const DetachDevelopmentPluginRequested('p1'));
      await Future<void>.delayed(Duration.zero);
      await _idle();

      expect(
        PluginCorrectionSessionService.instance.hasSessionForTab('tab-1'),
        isFalse,
      );
      expect(events.single.$2['reason'], 'plugin_unavailable');
      expect(repo.detachedWithClosure, ['p1']);
    });

    test('שלילת הרשאה אחרת משאירה את הסשן', () async {
      await beginFor('p1', 'tab-1');

      await revoke('reader.open');
      await _idle();

      expect(
        PluginCorrectionSessionService.instance.hasSessionForTab('tab-1'),
        isTrue,
      );
      expect(events, isEmpty);
    });

    test('שלילת הרשאה של תוסף אחד אינה מסיימת סשן של תוסף אחר', () async {
      await beginFor('p2', 'tab-2');

      await revoke('reader.local_edit');
      await _idle();

      expect(
        PluginCorrectionSessionService.instance.hasSessionForTab('tab-2'),
        isTrue,
      );
    });
  });

  test('revoking an unrelated permission keeps the registrations', () async {
    PluginToolbarRegistry.instance.register('p1', toolbarItem);
    ContextMenuRegistry.instance.register('p1', menuItem);

    await revoke('notes.read');

    expect(PluginToolbarRegistry.instance.getAll(), hasLength(1));
    expect(ContextMenuRegistry.instance.getAll(), hasLength(1));
  });

  test('כל שינוי הרשאה מבטל מיד תרומה דקלרטיבית פעילה', () async {
    final host = _FakeDeclarativeHost();
    final bloc = PluginSystemBloc(
      repository: _FakeRepo(),
      declarativeHost: host,
    );
    addTearDown(bloc.close);

    bloc.add(
      const SetPluginPermissionRequested(
        pluginId: 'p1',
        permission: 'reader.open',
        granted: false,
      ),
    );
    await expectLater(bloc.stream, emitsThrough(isA<PluginSystemLoaded>()));

    expect(host.removed, ['p1']);
  });

  test('שלילת reader.open מסירה ספקי חיפוש של התוסף', () async {
    PluginExternalSearchService.instance.register('external-p1', 'p1');
    PluginInBookSearchService.instance.register('in-book-p1', 'p1');

    await revoke('reader.open');

    expect(
      PluginExternalSearchService.instance.hasProvider('external-p1'),
      isFalse,
    );
    expect(
      PluginInBookSearchService.instance.hasProvider('in-book-p1'),
      isFalse,
    );
  });

  for (final permission in [
    'app.run_on_startup',
    'app.startup_contributions',
  ]) {
    test(
      'revoking $permission immediately tears down a lazy instance',
      () async {
        final deactivations = <String>[];
        final lazy = PluginLazyActivationService.instance
          ..backgroundDeactivator = deactivations.add
          ..syncPlugin(
            'p1',
            broadcastTopics: const {},
            scheduleStartup: false,
          )
          ..trackIdleTeardown('p1');
        await lazy.onBackgroundInstanceReady('p1');

        await revoke(permission);

        expect(deactivations, ['p1']);
      },
    );
  }
}

/// סיום סשן תיקון (שמירה, שחרור lease ואירוע) רץ אחרי ההסרה עצמה.
Future<void> _idle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
