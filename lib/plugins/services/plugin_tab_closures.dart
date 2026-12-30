import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/data/repository/user_state_list_repository.dart';

/// מה המשתמש עשה בתוסף. רק [disable] ו-[remove] סוגרים כרטיסיות; [enable]
/// רק מודיע לחלונות האחרים לטעון את רשימת התוספים מחדש.
enum PluginTabClosureKind { disable, remove, enable }

/// רשומה ביומן [PluginTabClosures]: החלטה מפורשת של המשתמש על תוסף, אחרי
/// שנשמרה במסד התוספים. [seq] עולה ממש ונקבע בכתיבה האטומית ליומן.
@immutable
class PluginTabClosure {
  const PluginTabClosure({
    required this.seq,
    required this.pluginId,
    required this.kind,
  });

  final int seq;
  final String pluginId;
  final PluginTabClosureKind kind;

  /// האם הרשומה סוגרת את כרטיסיות התוסף.
  bool get closesTabs => kind != PluginTabClosureKind.enable;

  factory PluginTabClosure.fromJson(Map<String, dynamic> json) =>
      PluginTabClosure(
        seq: json['seq'] as int,
        pluginId: json['pluginId'] as String,
        kind: PluginTabClosureKind.values.byName(json['kind'] as String),
      );

  Map<String, dynamic> toJson() => {
    'seq': seq,
    'pluginId': pluginId,
    'kind': kind.name,
  };
}

/// יומן מתמיד של השבתה, הסרה והפעלה של תוספים (#7883).
///
/// ## למה יומן ולא השוואת רשימות
///
/// רשימת התוספים משתנה גם בלי החלטת משתמש (סדר טעינה, רענון מאוחר בחלון
/// אחר, שחזור מגיבוי, מצב בטוח), והשבתה והפעלה מהירות יכולות לא להופיע בה
/// אף פעם בחלון אחר. לכן סגירת כרטיסיות נגזרת רק מרשומה כאן, שנכתבת מיד אחרי
/// שהבחירה נשמרה במסד התוספים — ורק במסלולי ההשבתה וההסרה המפורשים. שחזור
/// מגיבוי, מצב בטוח, עלייה ורענון אינם כותבים כאן דבר.
///
/// ## מי צורך את היומן
///
/// - **כל חלון** ([addListener]) סוגר אצלו את הכרטיסיות החיות של רשומה שעוד
///   לא ראה. ההודעה סינכרונית, באותו צעד שבו [entries] מתעדכן, כדי ששולחן
///   שנטען באמצע (מעבר שולחן) ייגזם לפי אותו מצב.
/// - **מאגר השולחנות** גוזם כל שולחן לפי הרשומות שאחרי סימן המים שלו
///   (`Workspace.pluginClosureSeq`), בכל טעינה מוצלחת ובכל כתיבה. כך גם
///   צילום שהוקפא לפני ההשבתה ונכתב אחריה אינו מחזיר את הכרטיסייה.
class PluginTabClosures extends ChangeNotifier {
  PluginTabClosures({UserStateListStore? store})
    : _list = UserStateListRepository<PluginTabClosure>(
        boxName: boxName,
        key: listKey,
        fromJson: PluginTabClosure.fromJson,
        toJson: (entry) => entry.toJson(),
        store: store,
      ) {
    _changes = _list!.remoteChanges.listen((_) => unawaited(refresh()));
  }

  /// יומן בזיכרון בלבד, בלי מסד — לבדיקות.
  @visibleForTesting
  PluginTabClosures.memory() : _list = null {
    _changes = null;
    _loaded = true;
  }

  static PluginTabClosures? _instance;
  static PluginTabClosures get instance => _instance ??= PluginTabClosures();

  @visibleForTesting
  static set instanceForTesting(PluginTabClosures? value) {
    _instance?.dispose();
    _instance = value;
  }

  static const String boxName = 'plugin_tab_closures';
  static const String listKey = 'key-plugin-tab-closures';

  /// הרשומות הישנות נמחקות מעבר לגודל הזה. שולחן שסימן המים שלו ישן מהרשומה
  /// העתיקה שנשארה אינו נגזם עוד לפי מה שנמחק — מקרה של מאות השבתות בלי
  /// שהשולחן נטען אפילו פעם אחת.
  static const int maxEntries = 500;

  final UserStateListRepository<PluginTabClosure>? _list;
  late final StreamSubscription<void>? _changes;

  List<PluginTabClosure> _entries = const [];
  bool _loaded = false;
  int _baselineSeq = 0;
  Future<void>? _loading;

  /// הרשומות הידועות לתהליך, מהישנה לחדשה.
  List<PluginTabClosure> get entries => _entries;

  /// האם היומן נקרא לפחות פעם אחת בהצלחה.
  bool get isLoaded => _loaded;

  /// הרשומה האחרונה מהטעינה הראשונה, לפני החלטות נוספות בתהליך.
  int get baselineSeq => _baselineSeq;

  /// ה-seq האחרון הידוע; 0 כשהיומן ריק.
  int get latestSeq => _entries.isEmpty ? 0 : _entries.last.seq;

  /// קורא את היומן פעם אחת, אם עוד לא נקרא.
  Future<void> ensureLoaded() => _loaded ? Future.value() : refresh();

  /// קורא את היומן מהמסד ומודיע למאזינים כשנוספו רשומות.
  Future<void> refresh() {
    final pending = _loading;
    if (pending != null) {
      // קריאה שכבר רצה אולי התחילה לפני הכתיבה האחרונה: קוראים שוב אחריה.
      return _loading = pending.then((_) => _read());
    }
    return _loading = _read();
  }

  /// צילום מהמסד לצורך שמירת שולחנות, ללא הודעת סגירה לחלונות החיים.
  Future<List<PluginTabClosure>> readStoredEntries() async {
    final list = _list;
    if (list == null) return _entries;
    return (await list.load())..sort((a, b) => a.seq.compareTo(b.seq));
  }

  Future<void> _read() async {
    if (_list == null) return;
    try {
      _apply(await readStoredEntries());
    } catch (error, stackTrace) {
      developer.log(
        'Failed to read plugin tab closures',
        error: error,
        stackTrace: stackTrace,
        name: 'PluginTabClosures',
      );
    } finally {
      _loading = null;
    }
  }

  void _apply(List<PluginTabClosure> loaded) {
    final incomingSeq = loaded.isEmpty ? 0 : loaded.last.seq;
    // רענון מאוחר עשוי להחזיר צילום שקדם לרישום שכבר הוחל.
    if (incomingSeq < latestSeq) return;
    final grew = incomingSeq > latestSeq;
    if (!_loaded) _baselineSeq = incomingSeq;
    _entries = List.unmodifiable(loaded);
    _loaded = true;
    if (grew) notifyListeners();
  }

  /// רושם החלטה של המשתמש. נקרא **אחרי** שהבחירה נשמרה במסד התוספים, ולפני
  /// כל ניקוי שעלול להיכשל — כדי שכשל בניקוי לא יבלע את האירוע.
  ///
  /// [origin] — מי שרשם (מאגר התוספים של החלון היוזם), כדי שהחלון הזה לא
  /// יטען את רשימת התוספים פעם נוספת ([originOf]).
  Future<PluginTabClosure> record(
    String pluginId,
    PluginTabClosureKind kind, {
    Object? origin,
  }) async {
    // הקריאה הראשונה קודמת לרשומה, כדי שחלון שזה עתה עלה יראה בה רשומה חדשה
    // ולא את קו הבסיס שלו.
    await ensureLoaded();
    late PluginTabClosure entry;
    List<PluginTabClosure> append(List<PluginTabClosure> current) {
      final last = current.fold<int>(0, (max, e) => e.seq > max ? e.seq : max);
      entry = PluginTabClosure(seq: last + 1, pluginId: pluginId, kind: kind);
      final next = [...current, entry]..sort((a, b) => a.seq.compareTo(b.seq));
      return next.length > maxEntries
          ? next.sublist(next.length - maxEntries)
          : next;
    }

    final list = _list;
    final saved = list == null
        ? append(List.of(_entries))
        : await list.mutate(append);
    if (origin != null) _origins[entry.seq] = origin;
    _apply(saved);
    return entry;
  }

  final Map<int, Object> _origins = {};

  /// מי שרשם את [seq] בתהליך הזה; null — חלון אחר או תהליך אחר.
  Object? originOf(int seq) => _origins[seq];

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }
}
