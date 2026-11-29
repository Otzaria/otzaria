// לתחזוקת טיפים חיים ראו: docs/guided_tour_developer_guide.md

import 'package:equatable/equatable.dart';
import 'package:otzaria/tour/models/tour_step.dart';

enum LiveTipId {
  sideBySideSuggestion,
  dictionaryContextMenuHint,
  commentaryHint,
  customFoldersHint,
  bookSourceHint,
  shortcutsHint,
  printHint,
  backupHint,
  linkHighlightHint,
  offlineReportsHint,
  libraryShortcutHint,
  findRefShortcutHint,
  readingShortcutHint,
  searchShortcutHint,
  toolsShortcutHint,
  settingsShortcutHint,
}

class LiveTipStorage {
  static const String resolvedTipsKey = 'live_tips_resolved';

  /// מונה כמה פעמים נפתחה התוכנה, לתזמון טיפים מבוססי-ותק שימוש.
  static const String launchCountKey = 'live_tips_launch_count';

  static const _versionMarker = 'v2';
  static const _disabledMarker = '*';
  static const _legacyTips = {
    LiveTipId.sideBySideSuggestion,
    LiveTipId.dictionaryContextMenuHint,
    LiveTipId.commentaryHint,
    LiveTipId.customFoldersHint,
    LiveTipId.bookSourceHint,
    LiveTipId.shortcutsHint,
    LiveTipId.printHint,
    LiveTipId.backupHint,
    LiveTipId.linkHighlightHint,
  };

  static String encode(Set<LiveTipId> tips, {bool allDisabled = false}) {
    final names = tips.map((tip) => tip.name).toList()..sort();
    return [allDisabled ? _disabledMarker : _versionMarker, ...names].join(',');
  }

  static Set<LiveTipId> decode(String? raw) {
    if (raw == null || raw.isEmpty) {
      return <LiveTipId>{};
    }
    final names = raw.split(',').map((name) => name.trim()).toSet();
    if (names.contains(_disabledMarker)) return LiveTipId.values.toSet();
    final result = <LiveTipId>{};
    for (final trimmed in names) {
      if (trimmed.isEmpty) continue;
      for (final tip in LiveTipId.values) {
        if (tip.name == trimmed) {
          result.add(tip);
          break;
        }
      }
    }
    // רשימה ישנה מלאה אינה מבחינה בין ביטול כולל לסגירת כל טיפ בנפרד.
    // שומרים על השקט בשני המקרים; v2 מבחין ביניהם בשמירות חדשות.
    if (!names.contains(_versionMarker) && result.containsAll(_legacyTips)) {
      return LiveTipId.values.toSet();
    }
    return result;
  }
}

enum TourInteractionType {
  currentTabChanged,
  openedTextBook,
  readerPositionChanged,
  sideBySideEnabled,
  textSelected,
  dictionaryUsed,
  commentaryAvailable,
  commentaryUsed,
  bookSourceViewed,
  printUsed,
  shortcutsSettingsOpened,
  systemSettingsOpened,
  linkHighlightShown,
  linkHighlightCleared,
}

class TourInteraction extends Equatable {
  final TourInteractionType type;
  final DateTime timestamp;
  final String? primaryValue;

  TourInteraction({
    required this.type,
    DateTime? timestamp,
    this.primaryValue,
  }) : timestamp = timestamp ?? DateTime.now();

  @override
  List<Object?> get props => [
    type,
    timestamp.millisecondsSinceEpoch,
    primaryValue,
  ];
}

/// קהל היעד של טיפ: [desktopOnly] מסנן טיפ שמפנה לפעולה שאינה קיימת במובייל.
enum LiveTipAudience { all, desktopOnly }

class LiveTipSpec extends Equatable {
  final LiveTipId id;
  final TourSpotlightArea area;
  final String title;
  final String description;
  final LiveTipAudience audience;
  final String? shortcutSettingKey;
  final String? shortcutActionLabel;

  const LiveTipSpec({
    required this.id,
    required this.area,
    required this.title,
    required this.description,
    this.audience = LiveTipAudience.all,
  }) : shortcutSettingKey = null,
       shortcutActionLabel = null;

  const LiveTipSpec.shortcut({
    required this.id,
    required String this.shortcutSettingKey,
    required String this.shortcutActionLabel,
  }) : area = TourSpotlightArea.navigation,
       title = 'קיצור מקשים לפעולה הזאת',
       description =
           'לפעולה ״{action}״ מוגדר הקיצור {shortcut}. אפשר לשנות אותו '
           'בהגדרות ← קיצורי מקלדת.',
       audience = LiveTipAudience.desktopOnly;

  @override
  List<Object?> get props => [
    id,
    area,
    title,
    description,
    audience,
    shortcutSettingKey,
    shortcutActionLabel,
  ];
}

const List<LiveTipSpec> liveTipSpecs = [
  LiveTipSpec.shortcut(
    id: LiveTipId.libraryShortcutHint,
    shortcutSettingKey: 'key-shortcut-open-library-browser',
    shortcutActionLabel: 'ספרייה',
  ),
  LiveTipSpec.shortcut(
    id: LiveTipId.findRefShortcutHint,
    shortcutSettingKey: 'key-shortcut-open-find-ref',
    shortcutActionLabel: 'איתור',
  ),
  LiveTipSpec.shortcut(
    id: LiveTipId.readingShortcutHint,
    shortcutSettingKey: 'key-shortcut-open-reading-screen',
    shortcutActionLabel: 'עיון',
  ),
  LiveTipSpec.shortcut(
    id: LiveTipId.searchShortcutHint,
    shortcutSettingKey: 'key-shortcut-open-new-search',
    shortcutActionLabel: 'חיפוש',
  ),
  LiveTipSpec.shortcut(
    id: LiveTipId.toolsShortcutHint,
    shortcutSettingKey: 'key-shortcut-open-more',
    shortcutActionLabel: 'כלים',
  ),
  LiveTipSpec.shortcut(
    id: LiveTipId.settingsShortcutHint,
    shortcutSettingKey: 'key-shortcut-open-settings',
    shortcutActionLabel: 'הגדרות',
  ),
  LiveTipSpec(
    id: LiveTipId.sideBySideSuggestion,
    area: TourSpotlightArea.tabs,
    title: 'תצוגה מפוצלת',
    description: 'נראה שאתה מדלג שוב ושוב בין אותן שתי לשוניות. גרור אחת מהן כאן אל צד אזור הקריאה, או לחץ עליה לחיצה ימנית ובחר "הצג לצד". לביטול — גרור את ידית ⋮⋮ שבסרגל החלונית חזרה לשורת הכרטיסיות.',
  ),
  LiveTipSpec(
    id: LiveTipId.dictionaryContextMenuHint,
    area: TourSpotlightArea.reading,
    title: 'יש כאן פירוש זמין למילה שסימנת',
    description: 'למילה המסומנת יש כאן פתיחת ראשי תיבות או פירוש מארמית. לחץ עליה בלחיצה ימנית כדי לראות את האפשרות עצמה.',
  ),
  LiveTipSpec(
    id: LiveTipId.commentaryHint,
    area: TourSpotlightArea.commentators,
    title: 'כדאי לפתוח מפרשים',
    description: 'לספר הזה יש מפרשים זמינים. אפשר לפתוח את סרגל הצד בלחצן הסמוך ולעיין יותר.',
  ),
  LiveTipSpec(
    id: LiveTipId.customFoldersHint,
    area: TourSpotlightArea.navigation,
    title: 'הידעת?',
    description:
        'כותבים חידושי תורה? אפשר להציג אותם בתוך אוצריא ואף לחפש בהם. היכנסו '
        'להגדרות ← ספרייה: במחשב דרך "תיקיות מותאמות אישית" (תיקיה שלמה), '
        'ובנייד דרך "ספרים אישיים" (בחירת קבצים). הקבצים (כולל Word ו-TXT) '
        'יתווספו ל"ספרים אישיים", והחיפוש יסרוק אותם אוטומטית. כדי לאתר אותם '
        'באיתור — סמנו "כלול ספרים אישיים".',
  ),
  LiveTipSpec(
    id: LiveTipId.bookSourceHint,
    area: TourSpotlightArea.reading,
    title: 'הידעת?',
    description:
        'בכל ספר פתוח אפשר ללחוץ על "אודות הספר" שבסרגל הכלים ולראות מהיכן הגיע '
        'הטקסט. כך תדעו למי לפנות אם מצאתם טעות בספר.',
  ),
  LiveTipSpec(
    id: LiveTipId.shortcutsHint,
    area: TourSpotlightArea.settings,
    title: 'הידעת?',
    description:
        'כמעט לכל פעולה באוצריא יש קיצור מקלדת, ואפשר גם להתאים אותו אישית. '
        'היכנסו להגדרות ← קיצורי מקלדת כדי לצפות בכל הקיצורים ולשנות אותם '
        'להרגלי העבודה שלכם.',
    audience: LiveTipAudience.desktopOnly,
  ),
  LiveTipSpec(
    id: LiveTipId.printHint,
    area: TourSpotlightArea.print,
    title: 'הידעת?',
    description:
        'אפשר להדפיס את הפרק הנוכחי ישירות מסרגל הכלים של הספר — כולל '
        'המפרשים המוצגים. לחצו על כפתור ההדפסה ובחרו את הפורמט המתאים.',
  ),
  LiveTipSpec(
    id: LiveTipId.backupHint,
    area: TourSpotlightArea.settings,
    title: 'הידעת?',
    description:
        'אוצריא מגבה אוטומטית את הסימניות, ההיסטוריה וההערות שלך. '
        'בהגדרות ← מערכת אפשר לייצא את הגיבוי לקובץ ולשחזר אותו בכל עת — '
        'גם לאחר התקנה מחדש.',
  ),
  LiveTipSpec(
    id: LiveTipId.offlineReportsHint,
    area: TourSpotlightArea.settings,
    title: 'הידעת?',
    description:
        'אפשר לדווח על טעות בספר גם בלי אינטרנט: מלאו את הטופס ושמרו '
        'לשליחה מאוחרת (במצב מנותק: "שמור בתור"). בהגדרות ← מערכת ← '
        'דיווחים, פתחו את הדיווחים השמורים ובחרו "הורד לשליחה במחשב מחובר". '
        'שמרו את הקובץ בכונן נייד והפעילו אותו במחשב מחובר. גם גרסה תואמת '
        'של "עדכוני אוצריא" יכולה לאסוף את הדיווחים השמורים.',
  ),
  LiveTipSpec(
    id: LiveTipId.linkHighlightHint,
    area: TourSpotlightArea.reading,
    title: 'הידעת?',
    description: 'הסימון הצהוב מגיע מהקישור שפתחת. לחיצה על Esc מסירה אותו.',
    audience: LiveTipAudience.desktopOnly,
  ),
];

LiveTipSpec liveTipSpecById(LiveTipId id) {
  return liveTipSpecs.firstWhere((tip) => tip.id == id);
}

LiveTipSpec? liveTipSpecForShortcut(String settingKey) {
  for (final tip in liveTipSpecs) {
    if (tip.shortcutSettingKey == settingKey) return tip;
  }
  return null;
}
