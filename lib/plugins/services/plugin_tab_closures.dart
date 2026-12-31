import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';

/// מה המשתמש עשה בתוסף. רק [disable] ו-[remove] סוגרים כרטיסיות; [enable]
/// רק מודיע לחלונות האחרים לטעון את רשימת התוספים מחדש.
enum PluginTabClosureKind { disable, remove, enable }

/// רשומה ביומן [PluginTabClosures]: החלטה מפורשת של המשתמש על תוסף, שנשמרה
/// במסד התוספים באותה טרנזקציה (`plugin_tab_closure`). [seq] עולה ממש.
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
/// אף פעם בחלון אחר. לכן סגירת כרטיסיות נגזרת רק מרשומה ביומן, שנכתבת במסד
/// התוספים **באותה טרנזקציה** של ההחלטה — ורק במסלולי ההשבתה, ההסרה וההפעלה
/// המפורשים. כשל ברישום מבטל גם את ההחלטה, ולכן אין תוסף מושבת בלי רשומה.
/// שחזור מגיבוי, מצב בטוח, עלייה ורענון אינם כותבים כאן דבר.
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
  /// [read] — קריאת היומן; ברירת המחדל: `plugin_tab_closure` במסד התוספים.
  /// [readSync] — אותה קריאה בלי המתנה, למסד שכבר נפתח ([readLatestSeqSync]).
  PluginTabClosures({
    Future<List<PluginTabClosure>> Function()? read,
    List<PluginTabClosure> Function()? readSync,
  }) : _read = read ?? PluginSystemDatabase.instance.readTabClosures,
       _readSync =
           readSync ??
           (read == null
               ? PluginSystemDatabase.instance.readTabClosuresSync
               : null);

  /// יומן בזיכרון בלבד, בלי מסד — לבדיקות.
  @visibleForTesting
  PluginTabClosures.memory() : _read = null, _readSync = null {
    _loaded = true;
  }

  static PluginTabClosures? _instance;
  static PluginTabClosures get instance => _instance ??= PluginTabClosures();

  @visibleForTesting
  static set instanceForTesting(PluginTabClosures? value) {
    _instance?.dispose();
    _instance = value;
  }

  final Future<List<PluginTabClosure>> Function()? _read;
  final List<PluginTabClosure> Function()? _readSync;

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

  /// ה-seq האחרון שנשמר, בקריאה סינכרונית מהמסד: אפשר לקרוא אותו בתוך צעד
  /// הכתיבה עצמו, כך שהחלטה שנשמרה לפני הכתיבה כבר נכללת בו. בלי קריאה
  /// סינכרונית (או לפני שהמסד נפתח: [ensureLoaded]) — [latestSeq].
  int readLatestSeqSync() {
    final List<PluginTabClosure> stored;
    try {
      stored = _readSync?.call() ?? const [];
    } catch (error, stackTrace) {
      developer.log(
        'Failed to read plugin tab closures',
        error: error,
        stackTrace: stackTrace,
        name: 'PluginTabClosures',
      );
      return latestSeq;
    }
    final seq = stored.isEmpty ? 0 : stored.last.seq;
    return seq > latestSeq ? seq : latestSeq;
  }

  /// קורא את היומן פעם אחת, אם עוד לא נקרא.
  Future<void> ensureLoaded() => _loaded ? Future.value() : refresh();

  /// קורא את היומן מהמסד ומודיע למאזינים כשנוספו רשומות. [origin] — מי שרשם
  /// את הרשומות החדשות שנמצאות כאן (המאגר של החלון היוזם, [originOf]).
  Future<void> refresh({Object? origin}) {
    final pending = _loading;
    if (pending != null) {
      // קריאה שכבר רצה אולי התחילה לפני הכתיבה האחרונה: קוראים שוב אחריה.
      return _loading = pending.then((_) => _readAndApply(origin));
    }
    return _loading = _readAndApply(origin);
  }

  /// צילום מהמסד לצורך שמירת שולחנות, ללא הודעת סגירה לחלונות החיים.
  Future<List<PluginTabClosure>> readStoredEntries() async {
    final read = _read;
    if (read == null) return _entries;
    return (await read())..sort((a, b) => a.seq.compareTo(b.seq));
  }

  Future<void> _readAndApply(Object? origin) async {
    if (_read == null) return;
    try {
      _apply(await readStoredEntries(), origin: origin);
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

  void _apply(List<PluginTabClosure> loaded, {Object? origin}) {
    final incomingSeq = loaded.isEmpty ? 0 : loaded.last.seq;
    // רענון מאוחר עשוי להחזיר צילום שקדם לרישום שכבר הוחל.
    if (incomingSeq < latestSeq) return;
    final previous = latestSeq;
    final grew = incomingSeq > previous;
    if (!_loaded) _baselineSeq = incomingSeq;
    if (origin != null && _loaded) {
      for (final entry in loaded) {
        if (entry.seq > previous) _origins[entry.seq] = origin;
      }
    }
    _entries = List.unmodifiable(loaded);
    _loaded = true;
    if (grew) notifyListeners();
  }

  /// רישום בזיכרון בלבד ([PluginTabClosures.memory]). במסד, ההחלטה עצמה
  /// כותבת את הרשומה (`PluginSystemDatabase.updatePluginEnabled` ודומיו).
  @visibleForTesting
  Future<PluginTabClosure> record(
    String pluginId,
    PluginTabClosureKind kind, {
    Object? origin,
  }) async {
    assert(_read == null, 'record() is for PluginTabClosures.memory()');
    final entry = PluginTabClosure(
      seq: latestSeq + 1,
      pluginId: pluginId,
      kind: kind,
    );
    if (origin != null) _origins[entry.seq] = origin;
    _apply([..._entries, entry]);
    return entry;
  }

  final Map<int, Object> _origins = {};

  /// מי שרשם את [seq] בתהליך הזה; null — חלון אחר או תהליך אחר.
  Object? originOf(int seq) => _origins[seq];
}
