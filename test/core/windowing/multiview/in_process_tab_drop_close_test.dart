import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/core/windowing/multiview/view_window_close_flow.dart';
import 'package:otzaria/core/windowing/multiview/view_window_opener.dart';
import 'package:otzaria/core/windowing/multiview/view_window_registry.dart';
import 'package:otzaria/core/windowing/multiview/multiview_flag.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';

import '../../../test_helpers/fake_view_window.dart';
import '../../../test_helpers/memory_cache_provider.dart';

class _MemorySessions extends WindowSessionStore {
  final Map<int, WindowSession> rows = {};
  final List<int> boundsWrites = [];
  final List<WindowSession> loaded = [];
  List<WindowSession> closed = const [];
  Future<void>? beforeSaveClosed;

  @override
  Future<List<WindowSession>> loadClosed() async => closed;

  @override
  Future<void> saveClosed(
    List<WindowSession> sessions, {
    int? removeSlot,
    WindowSession? activate,
  }) async {
    await beforeSaveClosed;
    rows.remove(removeSlot);
    if (activate != null) rows[activate.slot] = activate;
    closed = sessions;
  }

  @override
  Future<void> save(
    int slot, {
    required String tabsJson,
    required int currentIndex,
    int? pluginClosureSeq,
  }) async {
    final old = rows[slot];
    rows[slot] = WindowSession(
      slot: slot,
      tabsJson: tabsJson,
      currentIndex: currentIndex,
      activeWorkspaceId: old?.activeWorkspaceId,
      boundsJson: old?.boundsJson,
      pluginClosureSeq: pluginClosureSeq,
    );
  }

  WindowSession _row(int slot) =>
      rows[slot] ?? WindowSession(slot: slot, tabsJson: '[]', currentIndex: 0);

  @override
  Future<void> saveActiveWorkspace(int slot, String? workspaceId) async {
    final old = _row(slot);
    rows[slot] = WindowSession(
      slot: slot,
      tabsJson: old.tabsJson,
      currentIndex: old.currentIndex,
      activeWorkspaceId: workspaceId,
      boundsJson: old.boundsJson,
    );
  }

  @override
  Future<void> saveBounds(int slot, String? boundsJson) async {
    boundsWrites.add(slot);
    final old = _row(slot);
    rows[slot] = WindowSession(
      slot: slot,
      tabsJson: old.tabsJson,
      currentIndex: old.currentIndex,
      activeWorkspaceId: old.activeWorkspaceId,
      boundsJson: boundsJson,
    );
  }

  @override
  Future<String?> loadBoundsJson(int slot) async => rows[slot]?.boundsJson;

  @override
  Future<WindowSession?> load(int slot) async {
    final row = rows[slot];
    if (row != null) loaded.add(row);
    return row;
  }

  @override
  Future<void> delete(int slot) async => rows.remove(slot);
}

class _Nav extends Cubit<NavigationState> implements NavigationBloc {
  _Nav() : super(NavigationState.initial(false));
  @override
  void add(NavigationEvent event) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'העברה נקלטת לפני האישור ונשמרת בשחזור החלון שנסגר',
    (tester) async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      MultiViewMode.debugOverride = true;
      final windows = FakeViewWindows(tester);
      final entry = windows.registry.open(size: const Size(800, 600))!;
      final sessions = _MemorySessions();
      final bloc = TabsBloc(
        repository: TabsRepository(
          sessions: sessions,
          window: entry.tabsSession,
        ),
        session: entry.tabsSession,
        withCompanion: (tab) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return tab;
        },
      );
      final nav = _Nav();
      final drops = InProcessTabDrops(registry: windows.registry);
      final opener = ViewWindowOpener(
        registry: windows.registry,
        sessions: sessions,
        isMainWindowVisible: () async => true,
      );
      await tester.pumpWidget(
        AppWindowScope(
          controller: entry.controller,
          geometry: entry.controller,
          keys: entry.keys,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: bloc),
              BlocProvider<NavigationBloc>.value(value: nav),
            ],
            child: InProcessTabDropReceiver(
              drops: drops,
              child: MaterialApp(
                navigatorKey: entry.keys.navigator,
                home: const SizedBox(),
              ),
            ),
          ),
        ),
      );
      final source = ToolTab(toolId: 'builtin.calendar', title: 'transferred');
      final accepted = await drops.sendTabToWindow(entry.slot, source);
      await tester.pump();
      expect(accepted, isTrue);
      final tabsAtAcknowledgement = bloc.state.tabs
          .map((t) => t.title)
          .toList();
      final close = ViewWindowCloseFlow(
        entry: entry,
        opener: opener,
        confirm: (_, _) async => true,
      );
      final closing = close.run();
      await tester.pump();
      expect(await closing, isTrue);
      expect(windows.stubOf(entry).destroyed, isTrue);
      final closedCount = opener.closedCountForTest;
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await bloc.close();
        await nav.close();
      });
      await tester.pump(const Duration(seconds: 1));
      source.dispose();
      MultiViewMode.debugOverride = null;
      expect(tabsAtAcknowledgement, ['transferred']);
      expect(await sessions.load(entry.slot), isNull);
      expect(closedCount, 1);
      expect(
        sessions.loaded.any((s) => s.tabsJson.contains('transferred')),
        isTrue,
        reason: 'An accepted tab must be available in restored or persisted destination',
      );
    },
  );

  group('חלון שהתרוקן בהעברה נסגר רק כשנשאר ריק (issue #7715)', () {
    late FakeViewWindows windows;
    late ViewWindowEntry entry;
    late _MemorySessions sessions;
    late TabsBloc bloc;
    late _Nav nav;
    late InProcessTabDrops drops;
    late ViewWindowOpener opener;
    late List<String> printed;
    late Completer<void>? companionGate;

    Future<void> pumpWindow(WidgetTester tester) async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      MultiViewMode.debugOverride = true;
      windows = FakeViewWindows(tester);
      entry = windows.registry.open(size: const Size(800, 600))!;
      sessions = _MemorySessions();
      companionGate = null;
      bloc = TabsBloc(
        repository: TabsRepository(
          sessions: sessions,
          window: entry.tabsSession,
        ),
        session: entry.tabsSession,
        disposeDelay: Duration.zero,
        withCompanion: (tab) async {
          await companionGate?.future;
          return tab;
        },
      );
      nav = _Nav();
      drops = InProcessTabDrops(registry: windows.registry);
      opener = ViewWindowOpener(
        registry: windows.registry,
        sessions: sessions,
        isMainWindowVisible: () async => true,
      );
      printed = [];
      final print = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
      addTearDown(() => debugPrint = print);
      await tester.pumpWidget(
        AppWindowScope(
          controller: entry.controller,
          geometry: entry.controller,
          keys: entry.keys,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: bloc),
              BlocProvider<NavigationBloc>.value(value: nav),
            ],
            child: InProcessTabDropReceiver(
              drops: drops,
              child: MaterialApp(
                navigatorKey: entry.keys.navigator,
                home: const SizedBox(),
              ),
            ),
          ),
        ),
      );
    }

    Future<ToolTab> openTab(WidgetTester tester, String title) async {
      final tab = ToolTab(toolId: 'builtin.calendar', title: title);
      bloc.add(AddTab(tab));
      await tester.pump();
      await tester.pump();
      expect(bloc.state.tabs, contains(tab));
      return tab;
    }

    Future<void> tearDownWindow(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await bloc.close();
        await nav.close();
      });
      await tester.pump(const Duration(seconds: 1));
      MultiViewMode.debugOverride = null;
    }

    List<String> titles() => [for (final t in bloc.state.tabs) t.title];

    testWidgets(
      'פתיחה שממתינה ב-withCompanion מבטלת את הסגירה, והסשן נשמר',
      (tester) async {
        await pumpWindow(tester);
        var closeRequests = 0;
        entry.closeHandler = ({onlyIf}) async => closeRequests++;
        final last = await openTab(tester, 'last');

        companionGate = Completer<void>();
        bloc.add(AddTab(ToolTab(toolId: 'builtin.gematria', title: 'pending')));
        await tester.pump();
        drops.removeMovedTabs(entry.id, bloc, [last]);
        await tester.pump();
        await tester.pump();
        expect(titles(), isEmpty);

        companionGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(closeRequests, 0);
        expect(titles(), ['pending']);
        await tearDownWindow(tester);
      },
    );

    testWidgets(
      'במסלול הסגירה האמיתי: פתיחה ממתינה — החלון לא נהרס והסשן נשמר',
      (tester) async {
        await pumpWindow(tester);
        final close = ViewWindowCloseFlow(
          entry: entry,
          opener: opener,
          confirm: (_, _) async => true,
        );
        entry.closeHandler = close.run;
        final last = await openTab(tester, 'last');

        companionGate = Completer<void>();
        bloc.add(AddTab(ToolTab(toolId: 'builtin.gematria', title: 'pending')));
        await tester.pump();
        drops.removeMovedTabs(entry.id, bloc, [last]);
        for (var i = 0; i < 5; i++) {
          await tester.pump();
        }
        companionGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(windows.stubOf(entry).destroyed, isFalse);
        expect(entry.isClosing, isFalse);
        expect(titles(), ['pending']);
        expect(printed.where((m) => m.contains('אין משבצת')), isEmpty);
        expect(sessions.rows[entry.slot]?.tabsJson, contains('pending'));
        await tearDownWindow(tester);
      },
    );

    testWidgets(
      'כרטיסיה שנקלטה בזמן המתנה לאישור הסגירה — החלון לא נהרס',
      (tester) async {
        await pumpWindow(tester);
        final confirmation = Completer<bool>();
        var confirmations = 0;
        final close = ViewWindowCloseFlow(
          entry: entry,
          opener: opener,
          confirm: (_, _) {
            confirmations++;
            return confirmation.future;
          },
        );
        entry.closeHandler = close.run;
        final last = await openTab(tester, 'last');

        drops.removeMovedTabs(entry.id, bloc, [last]);
        for (var i = 0; i < 5; i++) {
          await tester.pump();
        }
        expect(confirmations, 1, reason: 'הסגירה ממתינה לאישור');
        final incoming = ToolTab(toolId: 'builtin.gematria', title: 'incoming');
        expect(await drops.sendTabToWindow(entry.slot, incoming), isTrue);
        await tester.pump();
        confirmation.complete(true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(windows.stubOf(entry).destroyed, isFalse);
        expect(entry.isClosing, isFalse);
        expect(titles(), ['incoming']);
        expect(sessions.rows[entry.slot]?.tabsJson, contains('incoming'));
        incoming.dispose();
        await tearDownWindow(tester);
      },
    );

    testWidgets('חלון שנשאר ריק נסגר במסלול האמיתי', (tester) async {
      await pumpWindow(tester);
      final close = ViewWindowCloseFlow(
        entry: entry,
        opener: opener,
        confirm: (_, _) async => true,
      );
      entry.closeHandler = close.run;
      final last = await openTab(tester, 'last');

      drops.removeMovedTabs(entry.id, bloc, [last]);
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 50));

      expect(windows.stubOf(entry).destroyed, isTrue);
      await tearDownWindow(tester);
    });

    testWidgets('שתי העברות חופפות שסילקו את כל הכרטיסיות סוגרות את החלון', (
      tester,
    ) async {
      await pumpWindow(tester);
      entry.closeHandler = ViewWindowCloseFlow(
        entry: entry,
        opener: opener,
      ).run;
      final first = await openTab(tester, 'first');
      final second = await openTab(tester, 'second');

      drops.removeMovedTabs(entry.id, bloc, [first]);
      drops.removeMovedTabs(entry.id, bloc, [second]);
      await tester.pump(const Duration(milliseconds: 50));

      expect(titles(), isEmpty);
      expect(windows.stubOf(entry).destroyed, isTrue);
      await tearDownWindow(tester);
    });

    testWidgets('פתיחה ממתינה שלא נקלטה משאירה את החלון מועמד לסגירה', (
      tester,
    ) async {
      await pumpWindow(tester);
      entry.closeHandler = ViewWindowCloseFlow(
        entry: entry,
        opener: opener,
      ).run;
      final last = await openTab(tester, 'last');
      companionGate = Completer<void>();
      bloc.add(
        AddTab(
          ToolTab(toolId: 'builtin.gematria', title: 'duplicate'),
          insertAfter: last,
        ),
      );
      await tester.pump();
      drops.removeMovedTabs(entry.id, bloc, [last]);
      await tester.pump();
      expect(titles(), isEmpty);
      expect(windows.stubOf(entry).destroyed, isFalse);

      companionGate!.complete();
      await tester.pump(const Duration(milliseconds: 50));

      expect(titles(), isEmpty);
      expect(windows.stubOf(entry).destroyed, isTrue);
      await tearDownWindow(tester);
    });

    testWidgets('חלון שהתחייב לסגירה אינו פעיל בזמן כתיבת השחזור', (
      tester,
    ) async {
      await pumpWindow(tester);
      entry.closeHandler = ViewWindowCloseFlow(
        entry: entry,
        opener: opener,
      ).run;
      final last = await openTab(tester, 'last');
      final recording = Completer<void>();
      sessions.beforeSaveClosed = recording.future;

      drops.removeMovedTabs(entry.id, bloc, [last]);
      await tester.pump(const Duration(milliseconds: 50));
      expect(entry.tabsSession.slot, isNull);
      final destroyedWhileRecording = windows.stubOf(entry).destroyed;
      recording.complete();
      await tester.pump();
      expect(sessions.closed, hasLength(1));
      expect(destroyedWhileRecording, isTrue);
      await tearDownWindow(tester);
    });

    testWidgets('דור חדש של הסשן מבטל סגירה שביקש הדור הישן', (tester) async {
      await pumpWindow(tester);
      final confirmation = Completer<bool>();
      entry.closeHandler = ViewWindowCloseFlow(
        entry: entry,
        opener: opener,
        confirm: (_, _) => confirmation.future,
      ).run;
      final last = await openTab(tester, 'last');

      drops.removeMovedTabs(entry.id, bloc, [last]);
      await tester.pump();
      entry.tabsSession.beginRuntime();
      confirmation.complete(true);
      await tester.pump(const Duration(milliseconds: 50));

      expect(bloc.isClosed, isFalse);
      expect(windows.stubOf(entry).destroyed, isFalse);
      await tearDownWindow(tester);
    });

    testWidgets('העברה אוטומטית אינה מבקשת יציאה אם יעד ההעברה נסגר', (
      tester,
    ) async {
      await pumpWindow(tester);
      var quitRequests = 0;
      final lastVisibleOpener =
          ViewWindowOpener(
              registry: windows.registry,
              sessions: sessions,
              isMainWindowVisible: () async => false,
              keepsProcessAfterLastWindow: false,
            )
            ..endProcess = () async {
              quitRequests++;
            };
      entry.closeHandler = ViewWindowCloseFlow(
        entry: entry,
        opener: lastVisibleOpener,
      ).run;
      final last = await openTab(tester, 'last');

      drops.removeMovedTabs(entry.id, bloc, [last]);
      await tester.pump(const Duration(milliseconds: 50));

      expect(quitRequests, 0);
      expect(windows.stubOf(entry).destroyed, isFalse);
      final manualClose = entry.controller.close();
      await tester.pump();
      await manualClose;
      expect(quitRequests, 1);
      await tearDownWindow(tester);
    });

    testWidgets('סגירה ידנית נבדקת מחדש אם הסגירה האוטומטית התבטלה', (
      tester,
    ) async {
      await pumpWindow(tester);
      final confirmation = Completer<bool>();
      final confirmedTitles = <List<String>>[];
      entry.closeHandler = ViewWindowCloseFlow(
        entry: entry,
        opener: opener,
        confirm: (_, tabs) {
          confirmedTitles.add([for (final tab in tabs) tab.title]);
          return confirmation.future;
        },
      ).run;
      final last = await openTab(tester, 'last');

      drops.removeMovedTabs(entry.id, bloc, [last]);
      await tester.pump();
      expect(confirmedTitles, [[]]);
      final incoming = ToolTab(toolId: 'builtin.gematria', title: 'incoming');
      expect(await drops.sendTabToWindow(entry.slot, incoming), isTrue);
      final manualClose = entry.controller.close();
      confirmation.complete(true);
      await tester.pump(const Duration(milliseconds: 50));
      await manualClose;

      expect(confirmedTitles, [
        [],
        ['incoming'],
      ]);
      expect(windows.stubOf(entry).destroyed, isTrue);
      incoming.dispose();
      await tearDownWindow(tester);
    });
  });
}
