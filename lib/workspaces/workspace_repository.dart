import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/core/user_state/user_state_slot.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/data/repository/user_state_list_repository.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/workspaces/workspace.dart';

/// שמירה וטעינה של שולחנות העבודה.
///
/// **רשימת השולחנות משותפת** לכל החלונות — במסד מצב המשתמש.
///
/// **השולחן הפעיל הוא מצב פר-חלון**, ונשמר בסשן של החלון
/// (`window_sessions.active_workspace_id`). "על איזה שולחן אני עובד" הוא
/// בדיוק כמו "אילו כרטיסיות פתוחות לי".
class WorkspaceRepository {
  WorkspaceRepository({
    UserStateListStore? store,
    WindowSessionStore? sessions,
    int? Function()? slot,
    PluginTabClosures? closures,
  }) : _injectedClosures = closures,
       _list = UserStateListRepository<Workspace>(
         boxName: boxName,
         key: workspacesKey,
         fromJson: Workspace.fromJson,
         toJson: (workspace) => workspace.toJson(),
         store: store,
       ),
       _sessions = sessions ?? WindowSessionStore.instance,
       _slot = slot ?? (() => UserStateSlot.main);

  static const String boxName = 'workspaces';
  static const String workspacesKey = 'key-workspaces';

  final UserStateListRepository<Workspace> _list;
  final WindowSessionStore _sessions;
  final int? Function() _slot;
  final PluginTabClosures? _injectedClosures;

  /// יומן ההשבתות וההסרות של תוספים (#7883).
  PluginTabClosures get closures =>
      _injectedClosures ?? PluginTabClosures.instance;

  List<PluginTabClosure>? _storedClosures;

  List<PluginTabClosure> get _latestClosures {
    final stored = _storedClosures;
    if (stored != null && (stored.lastOrNull?.seq ?? 0) > closures.latestSeq) {
      return stored;
    }
    return closures.entries;
  }

  /// מסד תוספים שאינו נקרא אינו חוסם את השולחנות: הם נטענים בלי גיזום, כמו
  /// לפני היומן, וכרטיסייה של תוסף מושבת מציגה "התוסף מושבת".
  Future<void> _readStoredClosures() async {
    final List<PluginTabClosure> stored;
    try {
      stored = await closures.readStoredEntries();
    } catch (error, stackTrace) {
      developer.log(
        'Failed to read plugin tab closures',
        error: error,
        stackTrace: stackTrace,
        name: 'WorkspaceRepository',
      );
      return;
    }
    if (_storedClosures == null ||
        (stored.lastOrNull?.seq ?? 0) >=
            (_storedClosures!.lastOrNull?.seq ?? 0)) {
      _storedClosures = stored;
    }
  }

  bool _hasUnappliedClosures = false;

  /// האם בטעינה האחרונה נמצא שולחן שמור שעוד מכיל כרטיסייה של תוסף שהושבת
  /// או הוסר אחרי סימן המים שלו. [loadWorkspaces] מחזיר אותו גזום בזיכרון,
  /// והכתיבה הבאה ([mutateWorkspaces]) שומרת את הגיזום.
  bool get hasUnappliedClosures => _hasUnappliedClosures;

  /// [workspace] בלי כרטיסיות של תוספים שהושבתו או הוסרו אחרי סימן המים שלו.
  /// עם [stamp] סימן המים מתקדם לרשומה האחרונה הידועה — רק כשהיומן נקרא,
  /// אחרת רשומות שעוד לא נקראו היו נחשבות כאילו כבר הוחלו.
  Workspace applyClosures(Workspace workspace, {bool stamp = false}) {
    final seq = workspace.pluginClosureSeq ?? 0;
    final ids = {
      for (final entry in _latestClosures)
        if (entry.closesTabs && entry.seq > seq) entry.pluginId,
    };
    var result = ids.isEmpty
        ? workspace
        : workspace.withoutPanes((pane) => !isPluginPaneOf(pane, ids));
    if (currentClosureSeq case final int seen
        when stamp && seen > (result.pluginClosureSeq ?? -1)) {
      result = result.withPluginClosureSeq(seen);
    }
    return result;
  }

  /// שולחנות משחזור או מייבוא מגיבוי: סימן המים מתקדם לרשומה האחרונה בלי
  /// גיזום — השבתה ישנה אינה מוחקת מהם דבר, כי שחזור אינו החלטה להשבית.
  /// נקרא בתוך צעד הכתיבה עצמו ([replaceWorkspaces], [addRestoredWorkspaces]):
  /// סימן שנלקח לפני קריאה אסינכרונית היה מפספס השבתה שנשמרה בינתיים, וזו
  /// הייתה גוזמת מהגיבוי כרטיסיות שהמשתמש לא אישר לסגור.
  List<Workspace> _stampRestoredNow(List<Workspace> workspaces) {
    final seq = closures.readLatestSeqSync();
    return [for (final w in workspaces) w.withPluginClosureSeq(seq)];
  }

  /// סימן המים לצילום חדש של חלון שאינו יודע את שלו: הרשומה האחרונה הידועה.
  int? get currentClosureSeq => _storedClosures != null || closures.isLoaded
      ? _latestClosures.lastOrNull?.seq ?? 0
      : null;

  /// אות שרשימת השולחנות שונתה בחלון אחר.
  Stream<void> get remoteChanges => _list.remoteChanges;

  /// טוען את השולחנות ואת מזהה השולחן הפעיל של החלון הזה.
  ///
  /// ⚠️ כשל קריאה מתפשט ואינו הופך לרשימה ריקה: גיבוי שכתב `workspaces: []`
  /// בגלל קריאה שלא הצליחה נראה תקין, ושחזור ממנו מוחק את כל השולחנות.
  Future<(List<Workspace>, String?)> loadWorkspaces() async {
    final raw = await readStoredWorkspaces();
    // כתיבה מתהליך אחר אינה שולחת אות מקומי. קוראים אותה לשולחנות בלבד,
    // כדי שלא לסגור כרטיסייה חיה בחלון שלא נכלל באזהרה לתהליך היוזם.
    await _readStoredClosures();
    // הגיזום כאן רק בזיכרון: טעינה אינה כותבת. מי שטען בהצלחה שומר אותו
    // ([hasUnappliedClosures]).
    final workspaces = [for (final w in raw) applyClosures(w)];
    _hasUnappliedClosures = [
      for (var i = 0; i < raw.length; i++) identical(raw[i], workspaces[i]),
    ].contains(false);
    try {
      var currentId = await readActiveWorkspaceId();
      // חלון ללא שולחן פעיל מתחיל על הראשון; חלון חדש מקבל אחד רק כשהמשתמש
      // בוחר — כך שני חלונות אינם נועלים על אותו שולחן בלי כוונה.
      if (currentId != null && !workspaces.any((w) => w.id == currentId)) {
        currentId = workspaces.isEmpty ? null : workspaces.first.id;
      }
      return (workspaces, currentId);
    } catch (e, stackTrace) {
      developer.log(
        'Error resolving active workspace',
        error: e,
        stackTrace: stackTrace,
        name: 'WorkspaceRepository',
      );
      // הרשימה כן נטענה — רק זהות השולחן הפעיל אבדה.
      return (workspaces, null);
    }
  }

  /// מחיל [apply] על רשימת השולחנות **הטרייה** ושומר. מחזיר את מה שנשמר.
  ///
  /// ⚠️ [apply] חייב להיות טהור — חישוב מ-`state` בתוכו מחזיר בדיוק את
  /// הבאג שהוא בא למנוע.
  ///
  /// כל שולחן שנכתב נגזם לפי יומן הסגירות שאחרי סימן המים שלו, וסימן המים
  /// מתקדם. כך צילום שהוקפא לפני השבתה ונכתב אחריה (קיבוע, שמירה, מעבר)
  /// אינו מחזיר את כרטיסיית התוסף, וגם אינו מוחק כרטיסייה שנפתחה אחרי
  /// הפעלה מחדש — היא כבר מעבר לסימן המים של הצילום.
  Future<List<Workspace>> mutateWorkspaces(
    List<Workspace> Function(List<Workspace> current) apply,
  ) async {
    if (_storedClosures == null && !closures.isLoaded) {
      await _readStoredClosures();
    }
    final saved = await writeStoredWorkspaces(
      (current) => [
        for (final w in apply(current)) applyClosures(w, stamp: true),
      ],
    );
    _hasUnappliedClosures = false;
    return saved;
  }

  /// השולחנות כפי שנשמרו, בלי גיזום. מקום ההחלפה של בדיקות.
  @protected
  Future<List<Workspace>> readStoredWorkspaces() => _list.load();

  /// הכתיבה האטומית עצמה, בלי גיזום. מקום ההחלפה של בדיקות.
  @protected
  Future<List<Workspace>> writeStoredWorkspaces(
    List<Workspace> Function(List<Workspace> current) apply,
  ) => _list.mutate(apply);

  /// מזהה השולחן הפעיל השמור של החלון הזה.
  @protected
  Future<String?> readActiveWorkspaceId() async {
    final slot = _slot();
    return slot == null ? null : _sessions.loadActiveWorkspaceId(slot);
  }

  /// שומר את מזהה השולחן הפעיל **של החלון הזה**.
  Future<void> saveActiveWorkspaceId(String? id) async {
    final slot = _slot();
    if (id == null || slot == null) return;
    try {
      await _sessions.saveActiveWorkspace(slot, id);
    } catch (e, stackTrace) {
      developer.log(
        'Error saving active workspace id',
        error: e,
        stackTrace: stackTrace,
        name: 'WorkspaceRepository',
      );
    }
  }

  /// דריסה מוחלטת של רשימת השולחנות. שחזור מגיבוי בלבד.
  ///
  /// שחזור אינו השבתה: סימן המים של השולחנות המשוחזרים מתקדם לרשומה האחרונה
  /// בלי גיזום, ולכן השבתה ישנה אינה מוחקת מהם דבר.
  Future<void> replaceWorkspaces(
    List<Workspace> workspaces,
    String? currentWorkspaceId,
  ) async {
    await closures.ensureLoaded();
    await _list.overwrite(_stampRestoredNow(workspaces));
    await saveActiveWorkspaceId(currentWorkspaceId);
  }

  /// ייבוא ממזג מגיבוי: מוסיף את מה ש-[pick] בוחר מתוך הרשימה הטרייה, עם
  /// סימן מים מתוך צעד הכתיבה ([_stampRestoredNow]). מחזיר כמה נוספו.
  Future<int> addRestoredWorkspaces(
    List<Workspace> Function(List<Workspace> current) pick,
  ) async {
    await closures.ensureLoaded();
    var added = 0;
    await mutateWorkspaces((current) {
      final restored = _stampRestoredNow(pick(current));
      added = restored.length;
      return [...current, ...restored];
    });
    return added;
  }
}

/// האם [pane] היא חלונית של אחד התוספים [pluginIds].
bool isPluginPaneOf(OpenedTab pane, Set<String> pluginIds) =>
    pane is ToolTab && pane.isPlugin && pluginIds.contains(pane.toolId);
