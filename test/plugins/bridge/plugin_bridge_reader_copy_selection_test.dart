import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/services/reader_selection_copy_service.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _History extends Mock implements HistoryBloc {}

class _Navigation extends Mock implements NavigationBloc {}

class _Calendar extends Mock implements CalendarCubit {}

class _Workspaces extends Mock implements WorkspaceBloc {}

class _Search extends Mock implements SearchRepository {}

class _Notes extends Mock implements PersonalNotesRepository {}

class _OpenBooks extends Mock implements BookOpenCoordinator {}

class _Tabs extends Mock implements TabsBloc {
  TabsState current = TabsState.initial();
  @override
  TabsState get state => current;
  @override
  bool isClosed = false;
}

class _Permissions extends Mock implements PluginRegistryRepository {
  bool granted = true;
  int checks = 0;
  Completer<void>? firstCheckGate;
  final firstCheckStarted = Completer<void>();
  @override
  Future<bool?> getPermission(String pluginId, String permission) async {
    expect(pluginId, 'copy.test');
    expect(permission, 'reader.open');
    if (++checks == 1) {
      firstCheckStarted.complete();
      await firstCheckGate?.future;
    }
    return granted;
  }
}

class _Book extends TextBook {
  _Book(String title) : super(title: title);
  Completer<List<TocEntry>>? pendingToc;
  final tocStarted = Completer<void>();
  @override
  Future<List<TocEntry>> get tableOfContents {
    if (!tocStarted.isCompleted) tocStarted.complete();
    return pendingToc?.future ?? Future.value(const []);
  }
}

class _Reader extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _Reader(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }
  Future<void>? closing;
  void setState(TextBookState next) => emit(next);
  @override
  Future<void> close() => closing = super.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

InstalledPlugin _plugin({List<String> permissions = const ['reader.open']}) =>
    InstalledPlugin(
      pluginId: 'copy.test',
      name: 'Copy test',
      version: '1.0.0',
      installPath: '/',
      entrypointPath: 'index.html',
      enabled: true,
      pinned: false,
      installedAt: DateTime(2026),
      updatedAt: DateTime(2026),
      manifest: PluginManifest(
        schemaVersion: 1,
        id: 'copy.test',
        name: 'Copy test',
        version: '1.0.0',
        description: '',
        author: '',
        homepage: '',
        entrypoint: 'index.html',
        minAppVersion: '0.9.99',
        sdkVersion: '1.x',
        permissions: permissions,
        networkEnabled: false,
        networkAllowlist: const [],
        toolTabTitle: 'Copy test',
        toolTabOrder: 1,
        defaultPinned: false,
        publishedDataTypes: const [],
      ),
    );

class _Harness {
  _Harness({
    bool pageShape = false,
    int lines = 1,
    BookProtection protection = BookProtection.none,
    String instanceId = PluginInstanceIds.defaultForeground,
  }) {
    final loaded = TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: List.generate(lines, (i) => '<b>word$i</b>'),
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      linksByLine: const {},
      tableOfContents: const [],
      visibleIndices: const [0],
      searchText: '',
      protection: protection,
    );
    text = List.generate(lines, (i) => 'word$i').join(' ');
    reader = _Reader(loaded);
    tab = TextBookTab(book: book, index: 0, blocOverride: reader);
    tabs.current = TabsState(tabs: [tab], currentTabIndex: 0);
    registration = ReaderSelectionCopyRegistry.instance.register(
      tab,
      surface: pageShape
          ? ReaderSelectionCopySurface.pageShape
          : ReaderSelectionCopySurface.regular,
      capture: () {
        if (!hasSelection) return null;
        final capturedRevision = revision;
        return ReaderSelectionCopySnapshot(
          state: reader.state as TextBookLoaded,
          settings: SettingsState.initial().copyWith(copyWithHeaders: 'none'),
          plainText: text,
          lineStart: 0,
          lineEnd: lines - 1,
          source: null,
          fontFamily: 'Arial',
          fontSize: 18,
          isCurrent: () => revision == capturedRevision,
        );
      },
    );
    dependencies = PluginBridgeDependencies(
      historyBloc: _History(),
      tabsBloc: tabs,
      navigationBloc: _Navigation(),
      calendarCubit: _Calendar(),
      workspaceBloc: _Workspaces(),
      searchRepository: _Search(),
      personalNotesRepository: _Notes(),
      bookOpenCoordinator: _OpenBooks(),
      themePayloadBuilder: () => {},
      showConfirmDialog: ({required title, required content}) async => true,
      showWarningDialog: ({
        required title,
        required content,
        required subtitle,
      }) async => true,
      hasUserActivation: (pluginId, instanceId) async {
        activationChecks++;
        if (!activationStarted.isCompleted) activationStarted.complete();
        return await activationGate?.future ?? activated;
      },
      writeReaderClipboard: (content, {required plainTextOnly}) async {
        if (writeError != null) throw writeError!;
        writes.add((content: content, plainTextOnly: plainTextOnly));
      },
    );
    window = dependencies.window;
    adapter = PluginBridgeAdapter(
      _plugin(),
      dependencies: dependencies,
      pluginRepository: permissions,
      instanceId: instanceId,
      windowDependenciesResolver: () {
        windowResolutions++;
        return window;
      },
    );
  }
  final book = _Book('source');
  final tabs = _Tabs();
  final permissions = _Permissions();
  late final _Reader reader;
  late final TextBookTab tab;
  late final ReaderSelectionCopyRegistration registration;
  late final PluginBridgeDependencies dependencies;
  late PluginBridgeWindowDependencies window;
  late final PluginBridgeAdapter adapter;
  final writes = <({ReaderSelectionCopyContent content, bool plainTextOnly})>[];
  late String text;
  int revision = 0;
  bool hasSelection = true;
  bool activated = true;
  int activationChecks = 0;
  int windowResolutions = 0;
  Completer<bool>? activationGate;
  final activationStarted = Completer<void>();
  Object? writeError;

  Future<dynamic> copy([Map<String, dynamic> options = const {}]) =>
      adapter.withWindowDependencies(
        () => adapter.execute('reader', 'copySelection', options),
        domain: 'reader',
        rpcAction: 'copySelection',
      );

  Future<dynamic> copyRpc([Map<String, dynamic> options = const {}]) =>
      PluginBridgeHandler(
        _plugin(),
        adapter: adapter,
        registry: permissions,
      ).handleRpcForTesting([
        {'method': 'reader.copySelection', 'payload': options},
      ]);

  Future<void> close() async {
    final permission = permissions.firstCheckGate;
    if (permission != null && !permission.isCompleted) permission.complete();
    final gate = activationGate;
    if (gate != null && !gate.isCompleted) gate.complete(false);
    final toc = book.pendingToc;
    if (toc != null && !toc.isCompleted) toc.complete(const []);
    registration.dispose();
    adapter.dispose();
    tab.dispose();
    await reader.closing;
  }
}

Matcher _error(String code) => throwsA(
  isA<Exception>().having(
    (error) => error.toString(),
    'code',
    contains(code),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));
  _Harness create({
    bool pageShape = false,
    int lines = 1,
    BookProtection protection = BookProtection.none,
    String instanceId = PluginInstanceIds.defaultForeground,
  }) {
    final harness = _Harness(
      pageShape: pageShape,
      lines: lines,
      protection: protection,
      instanceId: instanceId,
    );
    addTearDown(harness.close);
    return harness;
  }

  for (final pageShape in [false, true]) {
    test(
      'writes native formatted content after permission checks, pageShape=$pageShape',
      () async {
        final h = create(pageShape: pageShape);
        expect(await h.copy(), {'copied': true});
        expect(h.writes.single.content.plainText, 'word0');
        expect(h.writes.single.content.htmlText, '<b>word0</b>');
        expect(h.writes.single.plainTextOnly, isFalse);
        expect(h.activationChecks, 1);
        expect(h.permissions.checks, 2);
      },
    );
  }
  test('plain text request retains the shared formatter and changes only clipboard formats', () async {
    final h = create();
    expect(await h.copy({'plainTextOnly': true}), {'copied': true});
    expect(h.writes.single.plainTextOnly, isTrue);
    expect(h.writes.single.content.plainText, 'word0');
  });
  test('empty selection keeps the existing clipboard untouched', () async {
    final h = create()..hasSelection = false;
    expect(await h.copy(), {'copied': false});
    expect(h.writes, isEmpty);
    expect(h.permissions.checks, 1);
  });
  test(
    'invalid caller text never reaches the host activation or clipboard',
    () async {
      final h = create();
      await expectLater(
        h.copy({'text': 'replacement'}),
        _error('error.invalid_params'),
      );
      expect(h.activationChecks, 0);
      expect(h.writes, isEmpty);
    },
  );
  test(
    'the RPC handler requires the declared reader permission before execution',
    () async {
      final h = create();
      final denied = PluginBridgeHandler(
        _plugin(permissions: const []),
        adapter: h.adapter,
        registry: h.permissions,
      );
      final result = await denied.handleRpcForTesting([
        {'method': 'reader.copySelection', 'payload': const {}},
      ]) as Map<String, dynamic>;
      expect(result['success'], isFalse);
      expect(result['error']['code'], 'permission_denied');
      expect(h.activationChecks, 0);
      expect(h.writes, isEmpty);

      final allowed = PluginBridgeHandler(
        _plugin(),
        adapter: h.adapter,
        registry: h.permissions,
      );
      final copied = await allowed.handleRpcForTesting([
        {'method': 'reader.copySelection', 'payload': const {}},
      ]) as Map<String, dynamic>;
      expect(copied['success'], isTrue);
      expect(copied['data'], {'copied': true});
      expect(h.writes, hasLength(1));
    },
  );

  for (final change in ['selection', 'pane', 'page', 'permission ABA']) {
    test(
      'the RPC copies no new source after $change during permission lookup',
      () async {
        final h = create();
        h.permissions.firstCheckGate = Completer<void>();
        final pending = h.copyRpc();
        await h.permissions.firstCheckStarted.future;
        switch (change) {
          case 'selection':
            h.text = 'new selection';
            h.revision++;
          case 'pane':
            final other = create()..text = 'different document';
            h.tabs.current = TabsState(
              tabs: [h.tab, other.tab],
              currentTabIndex: 1,
            );
          case 'page':
            h.adapter.releaseRuntime();
          case 'permission ABA':
            PluginRegistryRepository.revokePendingFileAccess('copy.test');
        }
        h.permissions.firstCheckGate!.complete();
        final result = await pending as Map<String, dynamic>;
        expect(result['success'], isFalse);
        expect(
          result['error']['code'],
          change == 'permission ABA'
              ? 'error.forbidden'
              : 'error.selection_changed',
        );
        expect(h.activationChecks, 0);
        expect(h.writes, isEmpty);
      },
    );
  }

  test(
    'a background RPC cannot resolve or copy from the active window',
    () async {
      final h = create(instanceId: PluginInstanceIds.background);
      final result = await h.copyRpc() as Map<String, dynamic>;
      expect(result['success'], isFalse);
      expect(result['error']['code'], 'error.unsupported_context');
      expect(h.windowResolutions, 0);
      expect(h.activationChecks, 0);
      expect(h.writes, isEmpty);
    },
  );
  test(
    'a missing reading tab is unsupported and cannot use a cached selection',
    () async {
      final h = create();
      h.tabs.current = TabsState.initial();
      await expectLater(h.copy(), _error('error.unsupported_context'));
      expect(h.activationChecks, 0);
      expect(h.writes, isEmpty);
    },
  );
  test('a disposed reader registration cannot supply source text', () async {
    final h = create();
    h.registration.dispose();
    await expectLater(h.copy(), _error('error.unsupported_context'));
    expect(h.activationChecks, 0);
    expect(h.writes, isEmpty);
  });
  test(
    'a different reading mode cannot use a registration from the old surface',
    () async {
      final h = create();
      h.reader.setState(
        (h.reader.state as TextBookLoaded).copyWith(showPageShapeView: true),
      );
      await expectLater(h.copy(), _error('error.unsupported_context'));
      expect(h.activationChecks, 0);
      expect(h.writes, isEmpty);
    },
  );
  test(
    'user activation is required before the clipboard can be changed',
    () async {
      final h = create()..activated = false;
      await expectLater(h.copy(), _error('error.forbidden'));
      expect(h.writes, isEmpty);
    },
  );
  test(
    'denied reader permission cannot be bypassed by a live selection',
    () async {
      final h = create();
      h.permissions.granted = false;
      await expectLater(h.copy(), _error('error.forbidden'));
      expect(h.writes, isEmpty);
    },
  );
  test(
    'publisher overflow is rejected in full rather than copied as a prefix',
    () async {
      final h = create(lines: 41, protection: const BookProtection(level: 2));
      await expectLater(h.copy(), _error('error.copy_restricted'));
      expect(h.writes, isEmpty);
    },
  );
  test(
    'clipboard errors never report a successful copy or expose native detail',
    () async {
      final h = create()..writeError = StateError('private native detail');
      await expectLater(
        h.copy(),
        throwsA(
          isA<Exception>()
              .having(
                (error) => error.toString(),
                'code',
                contains('error.clipboard_write'),
              )
              .having(
                (error) => error.toString(),
                'detail',
                isNot(contains('private native detail')),
              ),
        ),
      );
      expect(h.writes, isEmpty);
      h.writeError = null;
      expect(await h.copy(), {'copied': true});
    },
  );

  for (final change in [
    'selection',
    'pane',
    'close',
    'page',
    'registration',
    'state',
    'permission',
    'permission ABA',
  ]) {
    test('pending activation cannot copy after $change changes', () async {
      final h = create()..activationGate = Completer<bool>();
      final request = h.copy();
      final expectedCode = change.startsWith('permission')
          ? 'error.forbidden'
          : 'error.selection_changed';
      final assertion = expectLater(request, _error(expectedCode));
      try {
        await h.activationStarted.future;
        switch (change) {
          case 'selection':
            h.revision++;
            break;
          case 'pane':
            h.tabs.current = TabsState.initial();
            break;
          case 'close':
            h.tabs.isClosed = true;
            break;
          case 'page':
            h.adapter.releaseRuntime();
            break;
          case 'registration':
            h.registration.dispose();
            break;
          case 'state':
            h.reader.setState(
              (h.reader.state as TextBookLoaded).copyWith(fontSize: 19),
            );
            break;
          case 'permission':
            h.permissions.granted = false;
            break;
          case 'permission ABA':
            PluginRegistryRepository.revokePendingFileAccess('copy.test');
            break;
        }
      } finally {
        h.activationGate!.complete(true);
      }
      await assertion;
      expect(h.writes, isEmpty);
    });
  }

  test('overlapping calls do not queue a stale selection for a later clipboard write', () async {
    final h = create()..activationGate = Completer<bool>();
    final first = h.copy();
    try {
      await h.activationStarted.future;
      await expectLater(h.copy(), _error('error.forbidden'));
    } finally {
      h.activationGate!.complete(true);
    }
    expect(await first, {'copied': true});
    expect(h.writes, hasLength(1));
  });

  test(
    'permission revoked during TOC formatting prevents the final write',
    () async {
      final h = create();
      h.book.pendingToc = Completer<List<TocEntry>>();
      final request = h.copy({'headers': 'book_and_path'});
      final assertion = expectLater(request, _error('error.forbidden'));
      try {
        await h.book.tocStarted.future;
        h.permissions.granted = false;
      } finally {
        h.book.pendingToc!.complete(const []);
      }
      await assertion;
      expect(h.writes, isEmpty);
    },
  );

  test('an RPC that timed out in TOC formatting cannot write later', () {
    final h = create();
    fakeAsync((clock) {
      h.book.pendingToc = Completer<List<TocEntry>>();
      Map<String, dynamic>? result;
      h.copyRpc({'headers': 'book_and_path'}).then((value) {
        result = value as Map<String, dynamic>;
      });
      clock.flushMicrotasks();
      expect(h.book.tocStarted.isCompleted, isTrue);
      clock.elapse(kPluginDefaultRpcTimeout);
      expect(result?['error']['code'], 'error.timeout');

      h.book.pendingToc!.complete(const []);
      clock.flushMicrotasks();
      expect(h.writes, isEmpty);
    });
  });

  test(
    'catalog invalidation while activation is pending cancels the copy',
    () async {
      final repository = DataRepository.instance;
      final previous = repository.cachedLibraryFutureForTesting;
      repository.library = Future.value(Library(categories: []));
      final h = create()..activationGate = Completer<bool>();
      final request = h.copy();
      final assertion = expectLater(request, _error('error.selection_changed'));
      try {
        await h.activationStarted.future;
        repository.invalidateLibraryCache();
        h.activationGate!.complete(true);
        await assertion;
        expect(h.writes, isEmpty);
      } finally {
        if (!h.activationGate!.isCompleted) h.activationGate!.complete(false);
        try {
          await assertion;
        } finally {
          if (previous == null) {
            repository.invalidateLibraryCache();
          } else {
            repository.library = previous;
            await repository.cachedLibraryFutureForTesting;
          }
        }
      }
    },
  );

  test(
    'a change in the global active window does not redirect a captured request',
    () async {
      final h = create()..activationGate = Completer<bool>();
      final other = create();
      other.text = 'other window';
      final request = h.copy();
      try {
        await h.activationStarted.future;
        h.window = other.dependencies.window;
      } finally {
        h.activationGate!.complete(true);
      }
      expect(await request, {'copied': true});
      expect(h.writes.single.content.plainText, 'word0');
      expect(other.writes, isEmpty);
    },
  );
}
