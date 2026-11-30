import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/shared_workspace_catalog.dart';
import 'package:otzaria/workspaces/shared_workspace_link.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';

import '../helpers/memory_settings_cache.dart';

class _Repository extends WorkspaceRepository {
  _Repository(this.workspaces, this.activeId);

  List<Workspace> workspaces;
  final String activeId;
  Future<void> Function()? beforeApply;
  bool failWrite = false;
  int mutations = 0;

  @override
  Stream<void> get remoteChanges => const Stream.empty();

  @override
  Future<(List<Workspace>, String?)> loadWorkspaces() async =>
      (List.of(workspaces), activeId);

  @override
  Future<List<Workspace>> mutateWorkspaces(
    List<Workspace> Function(List<Workspace>) apply,
  ) async {
    await beforeApply?.call();
    if (failWrite) throw StateError('write failed');
    final next = apply(List.of(workspaces));
    mutations++;
    workspaces = next;
    return List.of(next);
  }

  void disposeTabs() {
    final disposed = Set<OpenedTab>.identity();
    for (final workspace in workspaces) {
      for (final tab in workspace.tabs) {
        if (disposed.add(tab)) tab.dispose();
      }
    }
  }
}

const _textRef = SharedWorkspaceBook(
  kind: SharedWorkspaceBookKind.text,
  id: 7,
  title: 'בראשית',
  position: 4,
);
const _pdfRef = SharedWorkspaceBook(
  kind: SharedWorkspaceBookKind.pdf,
  id: 8,
  title: 'דפוס',
  position: 3,
);

List<Book> _books() => [
  TextBook(id: 7, title: 'בראשית'),
  PdfBook(id: 8, title: 'דפוס', path: '/recipient/books/volume.pdf'),
];

SharedWorkspaceLink _link({
  List<SharedWorkspaceBook> books = const [_textRef, _pdfRef],
  int activeIndex = 1,
}) => SharedWorkspaceLink(
  name: 'מקורות',
  books: books,
  activeIndex: activeIndex,
);

Future<WorkspaceBloc> _start(
  _Repository repository,
  Future<SharedWorkspaceCatalog> Function() loader, {
  void Function()? onSwitch,
}) async {
  final bloc = WorkspaceBloc(
    repository: repository,
    sharedWorkspaceCatalogLoader: loader,
    onWorkspaceTabsChanged: (_, _, _) => onSwitch?.call(),
  );
  addTearDown(() async {
    try {
      if (!bloc.isClosed) await bloc.close();
    } finally {
      repository.disposeTabs();
    }
  });
  final loaded = bloc.stream.firstWhere((state) => !state.isLoading);
  bloc.add(LoadWorkspaces());
  await loaded;
  return bloc;
}

Future<SharedWorkspaceImportResult> _import(
  WorkspaceBloc bloc,
  SharedWorkspaceLink link,
  Object identity, {
  List<int>? indices,
}) {
  final result = Completer<SharedWorkspaceImportResult>();
  bloc.add(
    ImportSharedWorkspace(
      link: link,
      catalogIdentity: identity,
      includedBookIndices:
          indices ?? List.generate(link.books.length, (index) => index),
      onCompleted: result.complete,
    ),
  );
  return result.future;
}

_Repository _repository() {
  final existing = Workspace(
    name: 'קיים',
    tabs: [TextBookTab(book: TextBook(id: 99, title: 'קיים'), index: 12)],
  );
  return _Repository([existing], existing.id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  test(
    'import creates a workspace without replacing active tabs or switching',
    () async {
      final repository = _repository();
      final existing = repository.workspaces.single;
      final identity = Object();
      var switches = 0;
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: identity,
          books: _books(),
          isCurrent: () => true,
        ),
        onSwitch: () => switches++,
      );
      expect(
        await _import(bloc, _link(), identity),
        SharedWorkspaceImportResult.created,
      );
      expect(repository.workspaces.length, 2);
      expect(repository.workspaces.first, same(existing));
      expect(bloc.state.activeWorkspaceId, existing.id);
      expect(switches, 0);
      final imported = repository.workspaces.last;
      expect(imported.id, isNot(existing.id));
      expect(imported.activeTabIndex, 1);
      expect((imported.tabs.first as TextBookTab).index, 4);
      expect((imported.tabs.last as PdfBookTab).pageNumber, 3);
      expect(
        (imported.tabs.last as PdfBookTab).book.path,
        '/recipient/books/volume.pdf',
      );
      final restored = Workspace.fromJson(imported.toJson());
      addTearDown(() {
        for (final tab in restored.tabs) {
          tab.dispose();
        }
      });
      expect((restored.tabs.first as TextBookTab).index, 4);
      expect((restored.tabs.last as PdfBookTab).pageNumber, 3);
    },
  );

  test(
    'duplicate references create independent tabs and history identities',
    () async {
      final repository = _repository();
      final identity = Object();
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: identity,
          books: _books(),
          isCurrent: () => true,
        ),
      );
      final result = await _import(
        bloc,
        _link(books: const [_textRef, _textRef]),
        identity,
      );
      expect(result, SharedWorkspaceImportResult.created);
      final tabs = repository.workspaces.last.tabs.cast<TextBookTab>();
      expect(identical(tabs[0], tabs[1]), isFalse);
      expect(identical(tabs[0].lines, tabs[1].lines), isFalse);
      expect(tabs[0].historySlot, isNot(tabs[1].historySlot));
      expect(tabs.map((tab) => tab.index), [4, 4]);
    },
  );

  test(
    'only previewed available occurrences are added and selection remaps',
    () async {
      final repository = _repository();
      final identity = Object();
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: identity,
          books: _books().whereType<TextBook>(),
          isCurrent: () => true,
        ),
      );
      final result = await _import(bloc, _link(), identity, indices: [0]);
      expect(result, SharedWorkspaceImportResult.created);
      expect(repository.workspaces.last.tabs.length, 1);
      expect(repository.workspaces.last.activeTabIndex, 0);
    },
  );

  test(
    'a new catalog identity requires another preview before creation',
    () async {
      final repository = _repository();
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: Object(),
          books: _books(),
          isCurrent: () => true,
        ),
      );
      final result = await _import(bloc, _link(), Object());
      expect(result, SharedWorkspaceImportResult.catalogChanged);
      expect(repository.mutations, 0);
      expect(repository.workspaces.length, 1);
    },
  );

  test(
    'catalog replacement while the write is queued prevents publication',
    () async {
      final repository = _repository();
      final identity = Object();
      var current = true;
      final entered = Completer<void>();
      final release = Completer<void>();
      repository.beforeApply = () async {
        entered.complete();
        await release.future;
      };
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: identity,
          books: _books(),
          isCurrent: () => current,
        ),
      );
      final pending = _import(bloc, _link(), identity);
      try {
        await entered.future;
        current = false;
      } finally {
        release.complete();
      }
      expect(await pending, SharedWorkspaceImportResult.catalogChanged);
      expect(repository.mutations, 0);
      expect(repository.workspaces.length, 1);
    },
  );

  test(
    'the workspace name uses the current shared list at mutation time',
    () async {
      final repository = _repository();
      final identity = Object();
      repository.beforeApply = () async {
        repository.workspaces = [
          ...repository.workspaces,
          Workspace(name: 'מקורות', tabs: []),
        ];
      };
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: identity,
          books: _books(),
          isCurrent: () => true,
        ),
      );
      expect(
        await _import(bloc, _link(), identity),
        SharedWorkspaceImportResult.created,
      );
      expect(repository.workspaces.map((workspace) => workspace.name), [
        'קיים',
        'מקורות',
        'מקורות (2)',
      ]);
    },
  );

  test(
    'an unavailable selected identity aborts the whole requested import',
    () async {
      final repository = _repository();
      final identity = Object();
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: identity,
          books: [_books().first],
          isCurrent: () => true,
        ),
      );
      expect(
        await _import(bloc, _link(), identity),
        SharedWorkspaceImportResult.unavailable,
      );
      expect(repository.mutations, 0);
      expect(repository.workspaces.length, 1);
    },
  );

  test(
    'a write failure preserves the existing workspace and reports failure',
    () async {
      final repository = _repository()..failWrite = true;
      final existing = repository.workspaces.single;
      final identity = Object();
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: identity,
          books: _books(),
          isCurrent: () => true,
        ),
      );
      expect(
        await _import(bloc, _link(), identity),
        SharedWorkspaceImportResult.failed,
      );
      expect(repository.workspaces.single, same(existing));
      expect((existing.tabs.single as TextBookTab).index, 12);
      expect(bloc.state.activeWorkspaceId, existing.id);
    },
  );

  test(
    'closing the owner during catalog loading cancels the queued import',
    () async {
      final repository = _repository();
      final identity = Object();
      final entered = Completer<void>();
      final release = Completer<void>();
      final bloc = await _start(repository, () async {
        entered.complete();
        await release.future;
        return SharedWorkspaceCatalog(
          identity: identity,
          books: _books(),
          isCurrent: () => true,
        );
      });
      final pending = _import(bloc, _link(), identity);
      Future<void>? closing;
      try {
        await entered.future;
        closing = bloc.close();
        expect(bloc.isClosed, isTrue);
      } finally {
        release.complete();
        if (closing != null) await closing;
      }
      expect(await pending, SharedWorkspaceImportResult.cancelled);
      expect(repository.mutations, 0);
    },
  );

  test(
    'closing while the import write is queued cancels before publication',
    () async {
      final repository = _repository();
      final identity = Object();
      final entered = Completer<void>();
      final release = Completer<void>();
      repository.beforeApply = () async {
        entered.complete();
        await release.future;
      };
      final bloc = await _start(
        repository,
        () async => SharedWorkspaceCatalog(
          identity: identity,
          books: _books(),
          isCurrent: () => true,
        ),
      );
      final pending = _import(bloc, _link(), identity);
      Future<void>? closing;
      try {
        await entered.future;
        closing = bloc.close();
        expect(bloc.isClosed, isTrue);
      } finally {
        release.complete();
        if (closing != null) await closing;
      }
      expect(await pending, SharedWorkspaceImportResult.cancelled);
      expect(repository.mutations, 0);
      expect(repository.workspaces.length, 1);
    },
  );
}
