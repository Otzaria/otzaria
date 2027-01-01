// החלטות הגרירה נבדקות בכל פלטפורמה, עם חלון וערוץ runner מדומים.
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart' as services;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/cross_window_tab_drag.dart';
import 'package:otzaria/core/windowing/drag_preview_colors.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/tab_drag_preview.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/plugins/repository/plugin_correction_draft_repository.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/utils/confirm_close_tabs.dart';

import '../../test_helpers/controllable_correction_draft_repository.dart';
import '../../test_helpers/memory_cache_provider.dart';

part 'cross_window_drag_handoff_cases.dart';
part 'cross_window_drag_release_cases.dart';
part 'cross_window_drag_snapshot_cases.dart';

/// מסלול הגרירה בין חלונות נבדק עד כה **ידנית בלבד**, וזה הפער שהדוח סימן.
/// כאן נבדקת ההחלטה עצמה: מה קורה לכרטיסיה בכל אחת מארבע התוצאות.
/// [atLeast] לפחות, ועוד עד ש-[done] מתקיים: בעומס הטיימר התקופתי של
/// המסירה מתעכב, והמתנה קבועה בלבד נכשלת.
Future<void> _waitAtLeastUntil(Duration atLeast, bool Function() done) async {
  await Future<void>.delayed(atLeast);
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

// ignore: library_private_types_in_public_api
late _FakeRunner runner;
// ignore: library_private_types_in_public_api
late _RecordingTabsBloc tabsBloc;
late CrossWindowTabDrag drag;
late Object session;

OpenedTab firstTab() => tabsBloc.state.tabs.first;

Future<TestGesture> startStripDrag(
  WidgetTester tester,
  void Function(OpenedTab, int) onReorder,
) async {
  runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);
  const colors = DragPreviewColors(
    tab: Color(0xFF202020),
    border: Color(0xFF404040),
    text: Color(0xFFF0F0F0),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            height: 40,
            child: ReadingTabStrip(
              tabs: tabsBloc.state.tabs,
              widths: const [100, 100],
              stripColor: colors.tab,
              tabBuilder: (tab, _, width) => SizedBox(
                width: width,
                child: Center(child: Text(tab.title)),
              ),
              onReorder: onReorder,
              onDragStarted: (tab, cancel, session) => drag.begin(
                tab,
                colors,
                tabsBloc: tabsBloc,
                cancelDrag: cancel,
                session: session,
              ),
              onTearOutChanged: drag.setPointerLeftStrip,
              onDragFinishedAnywhere: drag.end,
              onDroppedOutside: (tab, session) =>
                  unawaited(drag.handleDroppedOutside(tab, tabsBloc, session)),
            ),
          ),
        ),
      ),
    ),
  );

  final gesture = await tester.startGesture(
    tester.getCenter(find.text(firstTab().title)),
    kind: PointerDeviceKind.mouse,
  );
  await gesture.moveTo(const Offset(175, 20));
  await tester.pump(const Duration(milliseconds: 480));
  return gesture;
}

/// תמונה אטומה קטנה — `_sendSnapshot` דוחה צילום שקוף.
Future<ui.Image> opaqueImage() {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    Uint8List.fromList(List<int>.filled(4 * 4 * 4, 0xFF)),
    4,
    4,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// מוסר לגרירה מוק חלון, כמו שהרצועה עושה כשהצילום מוכן.
Future<void> applyMock(CrossWindowTabDrag drag) async {
  drag.applySnapshot(
    TabWindowPreview(
      image: await opaqueImage(),
      targetWidth: 1100,
      targetHeight: 760,
    ),
    session,
  );
  // השליחה אסינכרונית, ו-`_snapshotSent` נדלק רק בסופה.
  await Future<void>.delayed(const Duration(milliseconds: 40));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    RunnerWindowChannel.debugSupportedOverride = true;
    _drops = _FakeDrops();
    runner = _FakeRunner()..install();
    tabsBloc = _RecordingTabsBloc(
      TabsState(
        tabs: [
          ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה'),
          ToolTab(toolId: 'builtin.gematria', title: 'גימטריה'),
        ],
        currentTabIndex: 0,
      ),
    );
    drag = CrossWindowTabDrag(inProcess: _drops);
  });

  tearDown(() async {
    RunnerWindowChannel.debugSupportedOverride = null;
    drag.dispose();
    runner.uninstall();
    await tabsBloc.close();
  });

  _releaseTests();

  _nativeHandoffTests();

  _snapshotAndTransferTests();
}

/// ה-runner המדומה — עונה על ערוץ `otzaria/multiwindow`.
class _FakeRunner {
  ({int? slot, bool isSelf, bool isShellTray}) cursorTarget = (
    slot: null,
    isSelf: false,
    isShellTray: false,
  );
  bool openWindowResult = true;
  int openWindowCalls = 0;

  /// התקרבות לראש הצג, ומיקום הסמן שמדווח בכל פעימה.
  ///
  /// ⚠️ שדות נפרדים ולא הרחבה של [cursorTarget]: הוא נבנה בעשרים מקומות
  /// בקובץ, וברירות המחדל כאן משאירות את כולם על ההתנהגות הקודמת —
  /// כלומר אף בדיקה קיימת אינה נכנסת בטעות למסלול המסירה המוקדמת.
  bool approachingTop = false;
  int cursorX = 100;
  int cursorY = 200;

  /// סף הנסיעה מעלה, כפי שהנייטיב מחשב אותו לפי ה-DPI של הצג.
  int minUpwardTravel = 24;

  /// כמה פעימות של המעקב יצאו לנייטיב — מודד שהלולאה נעצרה.
  int cursorQueries = 0;
  Completer<void>? cursorGate;

  /// כמה פעמים נשלח צילום הכרטיסיה, והאם הוא הגיע **אחרי** המסירה למערכת.
  int setImageCalls = 0;
  services.PlatformException? imageError;
  Completer<void>? imageGate;
  bool imageArrivedAfterHandOff = false;
  Map<Object?, Object?>? lastOpenArgs;

  /// היעד שהמערכת מדווחת עליו **בשחרור**, אם הוא שונה מזה שבזמן הגרירה.
  ///
  /// ⚠️ ההפרדה היא כל הנקודה: הגרירה עוברת מעל שולחן העבודה, וההחלטה
  /// נופלת לפי מה שתחת הסמן ברגע השחרור.
  ({int? slot, bool isSelf, bool isShellTray})? systemDragTarget;
  int systemDragCalls = 0;

  /// הארגומנטים של כל `dragOutToSystem`, ושדות נוספים לתשובה.
  final List<Object?> systemDragArgs = [];
  Map<String, Object?> systemDragExtra = const {};

  /// שער שמדמה את **החסימה** האמיתית: `dragOutToSystem` נענה רק כשהמשתמש
  /// שחרר, כי התשובה היא המסגרת הסופית. בלי השער המדומה עונה מיד, וכל
  /// המסלול היה מסתיים באותה מיקרו-משימה — כלומר "לא נפתח חלון בזמן
  /// הגרירה" היה עובר גם אם כן נפתח.
  Completer<void>? systemDragGate;
  ({bool ran, bool snapped, int left, int top, int width, int height})
  systemDragResult = (
    ran: true,
    snapped: false,
    left: 0,
    top: 0,
    width: 176,
    height: 40,
  );

  /// ⚠️ שני מונים נפרדים, כי ההבחנה ביניהם היא כל התיקון: `freeze` משאיר
  /// את הרוח במקום השחרור עד שהחלון האמיתי מחליף אותה, ו-`end` מסתיר.
  final outsideStripChanges = <bool>[];
  int freezeCalls = 0;
  int endCalls = 0;

  void install() {
    WindowOpener.debugOverride = _RunnerOpener(this);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(RunnerWindowChannel.channel, (call) async {
          switch (call.method) {
            case 'windowAtCursor':
              cursorQueries++;
              final target = cursorTarget;
              final isApproachingTop = approachingTop;
              final minTravel = minUpwardTravel;
              final x = cursorX;
              final y = cursorY;
              await cursorGate?.future;
              return {
                'slot': target.slot,
                'isSelf': target.isSelf,
                'isShellTray': target.isShellTray,
                'approachingTop': isApproachingTop,
                'minUpwardTravel': minTravel,
                'x': x,
                'y': y,
              };
            case 'setTabDragImage':
              setImageCalls++;
              if (systemDragCalls > 0) imageArrivedAfterHandOff = true;
              await imageGate?.future;
              if (imageError case final error?) throw error;
              return null;
            case 'dragOutToSystem':
              systemDragCalls++;
              systemDragArgs.add(call.arguments);
              await systemDragGate?.future;
              final target = systemDragTarget ?? cursorTarget;
              return {
                'ran': systemDragResult.ran,
                'snapped': systemDragResult.snapped,
                'left': systemDragResult.left,
                'top': systemDragResult.top,
                'width': systemDragResult.width,
                'height': systemDragResult.height,
                'slot': target.slot,
                'isSelf': target.isSelf,
                'isShellTray': target.isShellTray,
                'x': 100,
                'y': 200,
                ...systemDragExtra,
              };
            case 'setTabDragOutsideStrip':
              outsideStripChanges.add(call.arguments as bool);
              return null;
            case 'freezeTabDrag':
              freezeCalls++;
              return null;
            case 'endTabDrag':
              endCalls++;
              return null;
            default:
              return null;
          }
        });
  }

  void uninstall() {
    WindowOpener.debugOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(RunnerWindowChannel.channel, null);
  }
}

/// פתיחת חלון דרך [WindowOpener.current], מתועדת ב-[_FakeRunner].
class _RunnerOpener implements WindowOpener {
  _RunnerOpener(this.runner);

  final _FakeRunner runner;

  @override
  Future<bool> openWindow({
    OpenedTab? tab,
    List<OpenedTab> tabs = const [],
    ({int x, int y})? origin,
    ({int left, int top, int width, int height})? bounds,
    bool inheritPlacement = true,
  }) async {
    runner.openWindowCalls++;
    runner.lastOpenArgs = {
      if (origin != null) 'originX': origin.x,
      if (origin != null) 'originY': origin.y,
      if (bounds != null)
        'bounds': {
          'left': bounds.left,
          'top': bounds.top,
          'width': bounds.width,
          'height': bounds.height,
        },
    };
    return runner.openWindowResult;
  }

  @override
  Future<bool> openEmptyWindow() => openWindow();

  @override
  Future<bool> restoreLastClosedWindow() async => false;

  @override
  Future<bool> canOpenAnotherWindow() async => true;

  @override
  Future<({int count, int max})?> windowCount() async => (count: 1, max: 8);

  @override
  Future<void> reportOpenWindowFailure() async {}
}

late _FakeDrops _drops;

/// חלונות התהליך המדומים: [resolve] מחזיר את המשבצת שה-runner המדומה דיווח.
class _FakeDrops extends InProcessTabDrops {
  _FakeDrops() : super(screenToClient: _noScreenToClient);

  static Future<Offset?> _noScreenToClient(
    int x,
    int y,
    double devicePixelRatio, {
    int? hwnd,
  }) async => null;

  final Map<int, _FakePeer> receivers = {};

  @override
  int? resolve({int? hwnd, int? runnerSlot}) => runnerSlot;

  @override
  int? slotOf(AppWindowId id) => null;

  @override
  int? hwndOf(AppWindowId id) => null;

  @override
  Future<int?> notifyDragOver(int slot, int x, int y, String title) async =>
      null;

  @override
  void notifyDragLeave(int slot) {}

  /// כמו חלון שאינו עונה: לא ידוע אם קלט (null).
  @override
  Future<bool?> sendTabToWindow(int slot, OpenedTab tab, {int? index}) async {
    final peer = receivers[slot];
    if (peer == null) return null;
    peer.receivedTabs++;
    return peer.accept;
  }
}

/// חלון יעד מדומה בתהליך.
class _FakePeer {
  _FakePeer(this.slot, {required this.accept});

  final int slot;
  final bool accept;
  int receivedTabs = 0;

  void register() => _drops.receivers[slot] = this;

  void dispose() => _drops.receivers.remove(slot);
}

class _RecordingTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _RecordingTabsBloc(super.initialState);

  final List<TabsEvent> events = [];

  void emitState(TabsState state) => emit(state);

  @override
  void add(TabsEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnserializableTab extends OpenedTab {
  _UnserializableTab() : super('כרטיסיה שבורה');

  @override
  Map<String, dynamic> toJson() => {'type': 'DefinitelyNotATabType'};

  @override
  OpenedTab clone() => _UnserializableTab();
}
