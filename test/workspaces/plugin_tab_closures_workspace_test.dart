import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';

import '../test_helpers/memory_cache_provider.dart';

const _plugin = 'test.plugin';
const _other = 'builtin.calendar';

ToolTab _pluginTab([String title = 'plugin']) =>
    ToolTab(toolId: _plugin, title: title);
ToolTab _otherTab([String title = 'keep']) =>
    ToolTab(toolId: _other, title: title);

/// המאגר האמיתי על SQLite אמיתי, עם אפשרות לעכב את הכתיבה הבאה — כדי שאירוע
/// ימתין בתור של ה-bloc בזמן שהמשתמש משבית תוסף.
class _GatedRepository extends WorkspaceRepository {
  _GatedRepository({
    required super.store,
    required super.sessions,
    required super.closures,
  }) : super(slot: () => 1);

  Completer<void>? _started;
  Completer<void>? _release;
  int failNextReads = 0;

  ({Future<void> started, Completer<void> release}) holdNextWrite() {
    _started = Completer<void>();
    _release = Completer<void>();
    return (started: _started!.future, release: _release!);
  }

  @override
  Future<List<Workspace>> readStoredWorkspaces() {
    if (failNextReads > 0) {
      failNextReads--;
      throw const FileSystemException('database is locked');
    }
    return super.readStoredWorkspaces();
  }

  @override
  Future<List<Workspace>> writeStoredWorkspaces(
    List<Workspace> Function(List<Workspace> current) apply,
  ) async {
    final release = _release;
    if (release != null) {
      _release = null;
      _started!.complete();
      await release.future;
    }
    return super.writeStoredWorkspaces(apply);
  }
}

/// #7883: יומן ההשבתות מול שולחנות העבודה השמורים — המצבים שבהם סגירה לפי
/// השוואת רשימות או צילום קפוא החזירו כרטיסייה של תוסף מושבת, או מחקו
/// כרטיסייה בלי החלטה של המשתמש (סקירות Y-PLONI של PR #8073, 23.12–25.12).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late UserStateDatabase database;
  late UserStateListStore store;
  late PluginTabClosures closures;
  late _GatedRepository repository;

  /// טבלת היומן במסד התוספים: כל מופע של היומן הוא חיבור נפרד אליה.
  late List<PluginTabClosure> journal;
  PluginTabClosures connection() => PluginTabClosures(
    read: () async => List.of(journal),
    readSync: () => List.of(journal),
  );

  /// החלטה שנשמרה במסד; [via] — החיבור שרשם (ברירת מחדל: של החלון).
  Future<PluginTabClosure> record(
    String pluginId,
    PluginTabClosureKind kind, [
    PluginTabClosures? via,
  ]) async {
    final entry = PluginTabClosure(
      seq: (journal.lastOrNull?.seq ?? 0) + 1,
      pluginId: pluginId,
      kind: kind,
    );
    journal.add(entry);
    await (via ?? closures).refresh();
    return entry;
  }

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    dir = Directory.systemTemp.createTempSync('plugin_tab_closures_');
    database = UserStateDatabase.openAt('${dir.path}/state.db');
    UserStateDatabase.debugWriteInline = true;
    store = UserStateListStore(database: database);
    journal = [];
    closures = connection();
    repository = _GatedRepository(
      store: store,
      sessions: WindowSessionStore(database: database),
      closures: closures,
    );
  });

  tearDown(() {
    closures.dispose();
    store.dispose();
    database.close();
    UserStateDatabase.debugWriteInline = false;
    dir.deleteSync(recursive: true);
  });

  /// החלון: הכרטיסיות החיות וה-seq שעד אליו הן נקיות (`TabsBloc`).
  late List<OpenedTab> live;
  late int liveSeq;

  Future<WorkspaceBloc> open(List<Workspace> saved, {String? active}) async {
    await repository.replaceWorkspaces(saved, active ?? saved.first.id);
    live = [];
    liveSeq = closures.latestSeq;
    final bloc = WorkspaceBloc(
      repository: repository,
      readPluginClosureSeq: () => liveSeq,
      onWorkspaceTabsChanged: (tabs, _, _) => live = tabs,
    )..add(LoadWorkspaces());
    await bloc.stream.firstWhere((s) => !s.isLoading);
    addTearDown(bloc.close);
    return bloc;
  }

  /// המשתמש משבית את התוסף, והחלון סוגר את הכרטיסייה החיה שלו (המאזין).
  Future<void> disableAndCloseLive() async {
    final entry = await record(_plugin, PluginTabClosureKind.disable);
    live = [
      for (final tab in live)
        if (!(tab is ToolTab && tab.toolId == _plugin)) tab,
    ];
    liveSeq = entry.seq;
  }

  Future<List<String>> savedTitles(String id) async {
    final (saved, _) = await repository.loadWorkspaces();
    return saved
        .firstWhere((w) => w.id == id)
        .tabs
        .map((t) => t.title)
        .toList();
  }

  Future<List<String>> storedTitles(String id) async {
    final saved = await repository.readStoredWorkspaces();
    return saved
        .firstWhere((w) => w.id == id)
        .tabs
        .map((t) => t.title)
        .toList();
  }

  for (final pin in [true, false]) {
    test(
      '${pin ? 'קיבוע' : 'שמירת צילום'} שממתין בתור, ובזמן ההמתנה התוסף '
      'הושבת: הכרטיסייה לא חוזרת לשולחן (סקירת 25.12, הצילום הקפוא)',
      () async {
        final bloc = await open([
          Workspace(id: 'A', name: 'A', tabs: const []),
          Workspace(id: 'C', name: 'C', tabs: const []),
        ]);
        live = [_otherTab(), _pluginTab()];
        final gate = repository.holdNextWrite();
        bloc.add(RenameWorkspace(workspaceId: 'C', newName: 'C2'));
        await gate.started;
        final saved = Completer<bool>();
        bloc.add(
          pin
              ? SetWorkspacePinned(
                  workspaceId: 'A',
                  isPinned: true,
                  tabsToSave: live,
                  onCompleted: saved.complete,
                )
              : UpdateCurrentWorkspaceTabs(
                  sourceWorkspaceId: 'A',
                  tabs: live,
                  activeTabIndex: 1,
                  onCompleted: saved.complete,
                ),
        );
        await disableAndCloseLive();
        gate.release.complete();

        expect(await saved.future, isTrue);
        expect(await storedTitles('A'), ['keep']);
      },
    );
  }

  test('טעינה חוזרת קוראת השבתה שנרשמה בחיבור אחר למסד', () async {
    await repository.replaceWorkspaces([
      Workspace(id: 'A', name: 'A', tabs: [_otherTab(), _pluginTab()]),
    ], 'A');
    expect(await savedTitles('A'), ['keep', 'plugin']);

    final otherDatabase = UserStateDatabase.openAt('${dir.path}/state.db');
    final otherStore = UserStateListStore(database: otherDatabase);
    final otherClosures = connection();
    addTearDown(() {
      otherClosures.dispose();
      otherStore.dispose();
      otherDatabase.close();
    });
    await record(_plugin, PluginTabClosureKind.disable, otherClosures);

    expect(await savedTitles('A'), ['keep']);
    expect(closures.latestSeq, 0);

    final bloc = WorkspaceBloc(repository: repository);
    addTearDown(bloc.close);
    bloc.add(LoadWorkspaces());
    await bloc.stream.firstWhere((state) => !state.isLoading);
    expect(await storedTitles('A'), ['keep']);
    expect(closures.latestSeq, 0);

    await record(_plugin, PluginTabClosureKind.disable, otherClosures);
    final otherRepository = WorkspaceRepository(
      store: otherStore,
      sessions: WindowSessionStore(database: otherDatabase),
      closures: otherClosures,
      slot: () => 2,
    );
    await otherRepository.replaceWorkspaces([
      Workspace(id: 'A', name: 'A', tabs: [_otherTab(), _pluginTab()]),
    ], 'A');
    // כתיבה מתהליך עם עותק ישן של היומן אינה מחזירה לאחור את סימן המים
    // שקיבל שולחן ששוחזר בתהליך האחר.
    await repository.mutateWorkspaces((current) => current);
    expect(await savedTitles('A'), ['keep', 'plugin']);
  });

  test('כרטיסייה שנפתחה אחרי הפעלה מחדש נשמרת: הגיזום חל רק על מה שקדם '
      'להשבתה', () async {
    final bloc = await open([Workspace(id: 'A', name: 'A', tabs: const [])]);
    live = [_otherTab(), _pluginTab('old')];
    await disableAndCloseLive();
    final enabled = await record(_plugin, PluginTabClosureKind.enable);
    liveSeq = enabled.seq;
    live = [...live, _pluginTab('new')];
    final saved = Completer<bool>();
    bloc.add(
      UpdateCurrentWorkspaceTabs(
        sourceWorkspaceId: 'A',
        tabs: live,
        activeTabIndex: 0,
        onCompleted: saved.complete,
      ),
    );

    expect(await saved.future, isTrue);
    expect(await storedTitles('A'), ['keep', 'new']);
  });

  test(
    'סקירת 24.12, סעיף 2: שולחן שנשמר לפני ההשבתה ולא נטען מאז — אחרי '
    'הפעלה מחדש ומעבר אליו הכרטיסייה לא חוזרת, והטעינה שומרת את הגיזום',
    () async {
      // השולחנות נשמרו בגרסה קודמת, לפני שהיה יומן (בלי סימן מים).
      await store.write(
        WorkspaceRepository.boxName,
        WorkspaceRepository.workspacesKey,
        [
          Workspace(id: 'A', name: 'A', tabs: [_otherTab('a')]).toJson(),
          Workspace(
            id: 'B',
            name: 'B',
            tabs: [_pluginTab(), _otherTab('b')],
            isPinned: true,
          ).toJson(),
        ],
      );
      await record(_plugin, PluginTabClosureKind.disable);
      await record(_plugin, PluginTabClosureKind.enable);
      expect(await storedTitles('B'), ['plugin', 'b']);

      live = [];
      liveSeq = closures.latestSeq;
      final bloc = WorkspaceBloc(
        repository: repository,
        readPluginClosureSeq: () => liveSeq,
        onWorkspaceTabsChanged: (tabs, _, _) => live = tabs,
      )..add(LoadWorkspaces());
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((s) => !s.isLoading);
      expect(await storedTitles('B'), ['b']);

      final done = Completer<bool?>();
      bloc.add(
        SwitchToWorkspace(
          sourceWorkspaceId: bloc.state.activeWorkspaceId,
          targetWorkspaceId: 'B',
          readCurrentTabs: () =>
              (tabs: live, activeTabIndex: 0, activePane: null),
          onCompleted: done.complete,
        ),
      );
      expect(await done.future, isTrue);
      expect(live.map((t) => t.title), ['b']);
    },
  );

  test('מעבר שולחן שכבר באמצע הכתיבה כשהתוסף הושבת: הכרטיסיות שנטענות '
      'לחלון נגזמות לפי ההשבתה', () async {
    final bloc = await open([
      Workspace(id: 'A', name: 'A', tabs: const []),
      Workspace(id: 'B', name: 'B', tabs: [_pluginTab(), _otherTab('b')]),
    ]);
    live = [_otherTab('a')];
    final gate = repository.holdNextWrite();
    final done = Completer<bool?>();
    bloc.add(
      SwitchToWorkspace(
        sourceWorkspaceId: 'A',
        targetWorkspaceId: 'B',
        readCurrentTabs: () =>
            (tabs: live, activeTabIndex: 0, activePane: null),
        onCompleted: done.complete,
      ),
    );
    await gate.started;
    await record(_plugin, PluginTabClosureKind.disable);
    gate.release.complete();

    expect(await done.future, isTrue);
    expect(live.map((t) => t.title), ['b']);
  });

  test('שחזור מגיבוי אינו השבתה: השבתה ישנה אינה מוחקת כרטיסייה '
      'מהשולחנות המשוחזרים (סקירת 24.12, סעיף 5)', () async {
    await record(_plugin, PluginTabClosureKind.disable);
    // מה שבקובץ הגיבוי: בלי סימן מים, או עם סימן ישן ממחשב אחר.
    final restored = [
      Workspace.fromJson(
        Workspace(id: 'A', name: 'A', tabs: [_pluginTab()]).toJson(),
      ),
      Workspace(
        id: 'B',
        name: 'B',
        tabs: [_pluginTab()],
        pluginClosureSeq: 0,
      ),
    ];
    await repository.replaceWorkspaces(restored, 'A');

    expect(await savedTitles('A'), ['plugin']);
    expect(await savedTitles('B'), ['plugin']);
  });

  test('ייבוא ממזג מגיבוי: השבתה שנשמרה בזמן הייבוא אינה גוזמת את השולחנות '
      'מהגיבוי (סקירה 30.12, סעיף 3)', () async {
    await repository.replaceWorkspaces([
      Workspace(id: 'A', name: 'A', tabs: [_otherTab()]),
    ], 'A');
    final gate = repository.holdNextWrite();
    final adding = repository.addRestoredWorkspaces(
      (current) => [
        Workspace(id: 'R', name: 'R', tabs: [_pluginTab()]),
      ],
    );
    await gate.started;
    // ההשבתה נשמרת אחרי שהייבוא התחיל ולפני שכתב: המשתמש לא אישר לסגור
    // את מה שבגיבוי, כי הוא עוד לא היה בשולחנות.
    await record(_plugin, PluginTabClosureKind.disable);
    gate.release.complete();

    expect(await adding, 1);
    expect(await savedTitles('R'), ['plugin']);
    expect(await savedTitles('A'), ['keep']);
  });

  test('שחזור מגיבוי: סימן המים כולל השבתה שנשמרה בחיבור אחר ועוד לא נקראה '
      'בתהליך הזה', () async {
    journal.add(
      const PluginTabClosure(
        seq: 1,
        pluginId: _plugin,
        kind: PluginTabClosureKind.disable,
      ),
    );
    await repository.replaceWorkspaces([
      Workspace(id: 'R', name: 'R', tabs: [_pluginTab()]),
    ], 'R');

    expect(await savedTitles('R'), ['plugin']);
  });

  test('בלי השבתה אין כתיבה בטעינה: טעינה רגילה אינה כותבת לשולחנות', () async {
    await open([
      Workspace(id: 'A', name: 'A', tabs: [_pluginTab()]),
    ]);
    final writes = <Object?>[];
    final sub = store.changes.listen(writes.add);
    addTearDown(sub.cancel);
    final bloc = WorkspaceBloc(repository: repository)..add(LoadWorkspaces());
    addTearDown(bloc.close);
    await bloc.stream.firstWhere((s) => !s.isLoading);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(writes, isEmpty);
  });

  test('סקירת 25.12, סעיף 2: קריאה שנכשלה לא הופכת ל"אין כרטיסיות" — '
      'האזהרה מקבלת את הכשל', () async {
    final bloc = await open([
      Workspace(id: 'A', name: 'A', tabs: const []),
      Workspace(id: 'B', name: 'B', tabs: [_pluginTab()], isPinned: true),
    ]);
    repository.failNextReads = 1;

    await expectLater(
      bloc.savedWorkspaces(),
      throwsA(isA<FileSystemException>()),
    );
    final saved = await bloc.savedWorkspaces();
    expect(saved.map((w) => w.id), ['B']);
  });

  test('an unreadable plugins database does not block the workspaces: they '
      'load and restore as on dev, without pruning (the journal moved to the '
      'plugins database)', () async {
    final broken = PluginTabClosures(
      read: () async => throw StateError('plugins database is locked'),
      readSync: () => throw StateError('plugins database is locked'),
    );
    addTearDown(broken.dispose);
    final other = WorkspaceRepository(
      store: store,
      sessions: WindowSessionStore(database: database),
      closures: broken,
    );

    await other.replaceWorkspaces([
      Workspace(id: 'A', name: 'A', tabs: [_otherTab(), _pluginTab()]),
    ], 'A');
    final (workspaces, activeId) = await other.loadWorkspaces();

    expect(activeId, 'A');
    expect(workspaces.single.tabs.map((t) => t.title), ['keep', 'plugin']);
    expect(await savedTitles('A'), ['keep', 'plugin']);
  });
}
