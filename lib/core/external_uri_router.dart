import 'dart:convert' show utf8;
import 'dart:typed_data' show BytesBuilder;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/utils/file/text_encoding.dart'
    show decodeTextBytesSmart;
import 'package:path/path.dart' as p;
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/info/info_topic.dart';
import 'package:otzaria/core/info/personal_folders_info.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/plugins/models/plugin_store_install_request.dart';
import 'package:otzaria/plugins/services/plugin_store_link_parser.dart';
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/settings/view/settings_screen.dart' show SettingsTab;
import 'package:otzaria/tools/measurement_converter/measurement_link.dart';
import 'package:otzaria/tools/tool_query.dart' show ToolQuery;
import 'package:otzaria/utils/book_link_builder.dart';

/// פעולה הנגזרת מקישור `otzaria://...` חיצוני.
sealed class ExternalUriAction {
  const ExternalUriAction();
}

/// פתיחת חלונית הספרייה.
class OpenLibraryAction extends ExternalUriAction {
  const OpenLibraryAction();
}

/// פתיחת מסך עליון.
class OpenScreenAction extends ExternalUriAction {
  final Screen screen;
  const OpenScreenAction(this.screen);
}

/// פתיחת לשונית כלי במסך הכלים לפי מזהה (built-in או תוסף).
///
/// [query] — טקסט לחיפוש מיידי בכלי, רק לכלים שב-[ToolQuery.supportedToolIds].
class OpenToolAction extends ExternalUriAction {
  final String toolId;
  final ToolQuery? query;
  const OpenToolAction(this.toolId, {this.query});
}

/// פתיחת תוסף ישירות לפי מזהה התוסף — גם אם אינו מוצמד ללשוניות.
///
/// בניגוד ל-[OpenToolAction] (שמטפל בכלים מובנים ובתוספים מוצמדים בלבד),
/// פעולה זו פותחת כל תוסף מותקן, כולל תוסף לא-מוצמד, במצב transient.
class OpenPluginAction extends ExternalUriAction {
  final String pluginId;
  const OpenPluginAction(this.pluginId);
}

/// פתיחת ספר בעיון לפי מזהה הספר ב-DB.
///
/// [index] — אינדקס סעיף התחלתי (אופציונלי). מתעלמים מערכים שליליים.
/// [searchQuery] — מחרוזת חיפוש להדגשה (אופציונלי).
/// [markSection] — כאשר `true`, מדגיש את כל תוכן המקטע ב-[index].
/// [markText] — כאשר מוגדר, מדגיש את הטקסט הספציפי הזה בתוך המקטע.
/// [selectLine] — בוחר את הפסקה שב־[index] ומציג את המפרשים שלה.
///
/// סדר עדיפות להדגשה: [markText] > [markSection] > [searchQuery].
class OpenBookAction extends ExternalUriAction {
  final int bookId;
  final BookSource source;
  final int? index;
  final String? searchQuery;
  final bool markSection;
  final String? markText;
  final TextHighlightRange? markRange;
  final bool selectLine;
  const OpenBookAction(
    this.bookId, {
    this.source = BookSource.official,
    this.index,
    this.searchQuery,
    this.markSection = false,
    this.markText,
    this.markRange,
    this.selectLine = false,
  });

  /// `true` אם הקישור מציין במפורש מיקום או הדגשה — index, ?mark או ?m=.
  /// משמש להחלטה האם להזיז טאב קיים למיקום הזה (deep-link "חשוף" ללא
  /// מיקום לא אמור להזיז טאב פתוח).
  bool get hasExplicitPosition =>
      index != null || markSection || markText != null;
}

/// פתיחת ספר PDF לפי מזהה משותף עם ה-TextBook ב-DB.
///
/// [page] — מספר עמוד התחלתי (אופציונלי).
class OpenPdfBookAction extends ExternalUriAction {
  final int bookId;
  final BookSource source;
  final int? page;
  const OpenPdfBookAction(
    this.bookId, {
    this.source = BookSource.official,
    this.page,
  });

  /// `true` אם הקישור מציין במפורש עמוד. ראה [OpenBookAction.hasExplicitPosition].
  bool get hasExplicitPosition => page != null;
}

/// בקשת התקנה של תוסף ממאגר חיצוני.
class InstallPluginAction extends ExternalUriAction {
  final PluginStoreInstallRequest request;
  const InstallPluginAction(this.request);
}

/// בקשת התקנה של תוסף מקובץ מקומי (לחיצה כפולה על קובץ `.otzplugin`).
class InstallLocalPluginAction extends ExternalUriAction {
  final String archivePath;
  const InstallLocalPluginAction(this.archivePath);
}

/// מעבר לכרטיסיה פתוחה לפי מיקומה (0-based) או לפי זהותה בזמן הריצה.
/// פריטי ה-Jump List משתמשים בזהות הכרטיסיה ובחלון שבו היא מופיעה.
class SwitchToTabAction extends ExternalUriAction {
  final int? index;

  /// החלון שהטאב שייך לו; `null` — החלון הפעיל.
  final AppWindowId? window;

  /// מזהה הכרטיסיה החיה; `null` — לפי מיקום בלבד.
  final String? key;
  const SwitchToTabAction(this.index, {this.window, this.key});
}

/// פתיחת דיאלוג ההיסטוריה.
class OpenHistoryAction extends ExternalUriAction {
  const OpenHistoryAction();
}

/// פתיחת דיאלוג הסימניות.
class OpenBookmarksAction extends ExternalUriAction {
  const OpenBookmarksAction();
}

/// פתיחת מסך ההגדרות בלשונית מסוימת.
///
/// [tab] — הלשונית הרצויה. אם null, נפתח מסך ההגדרות בלשונית הנוכחית/ראשונה.
class OpenSettingsTabAction extends ExternalUriAction {
  final SettingsTab? tab;
  final String? cardId;
  const OpenSettingsTabAction({this.tab, this.cardId});
}

/// פתיחת חיפוש כללי בלשונית חדשה והפעלת החיפוש מיידית עם ברירות המחדל
/// (כל הקטגוריות).
///
/// [mode] — מצב החיפוש מהפרמטר `mode=` (מתקדם/מדויק/מקורב). כאשר null
/// (ללא פרמטר או ערך לא מוכר) החיפוש רץ במצב ברירת המחדל (מתקדם).
/// [smart] — `mode=smart`: חיפוש חכם בכרטיסייה חכמה במקום חיפוש מילולי.
class RunSearchAction extends ExternalUriAction {
  final String query;
  final SearchMode? mode;
  final bool smart;
  const RunSearchAction(this.query, {this.mode, this.smart = false});
}

/// פתיחת חלונית איתור מקורות (FindRefPanel) עם טקסט מילוי-מראש.
///
/// [query] — הטקסט שייכתב בשדה החיפוש של החלונית ויפעיל חיפוש מיידית.
/// כאשר [query] ריק (כתובת ללא `q=`), נפתחת החלונית ריקה.
class RunDetectionAction extends ExternalUriAction {
  final String query;
  const RunDetectionAction(this.query);
}

/// פתיחת מסך העיון בספר האחרון שנפתח.
class OpenInspectionAction extends ExternalUriAction {
  const OpenInspectionAction();
}

/// פתיחת מסך ניהול התוספים (הגדרות ← כלים).
class OpenSdkAction extends ExternalUriAction {
  const OpenSdkAction();
}

/// פתיחת פאנל הכלים (רשת הקוביות) — הכלים עצמם נפתחים ככרטיסיות בעיון.
class OpenToolsLauncherAction extends ExternalUriAction {
  const OpenToolsLauncherAction();
}

/// פתיחת טופס הדיווח על התוכנה (תקלה, קריסה, ביצועים או הצעה).
class OpenAppReportAction extends ExternalUriAction {
  const OpenAppReportAction();
}

/// פתיחת חלונית התרומה בנדרים+ (שם הקופה, מספר הקופה וכתובת הדף).
class OpenDonationAction extends ExternalUriAction {
  const OpenDonationAction();
}

/// פתיחת חלון ניהול הדיווחים השמורים (הגדרות ← מערכת), ולא טופס דיווח חדש —
/// ראו [OpenAppReportAction].
class OpenReportsManagementAction extends ExternalUriAction {
  const OpenReportsManagementAction();
}

/// פתיחת הדף היומי — פותח את ספר ה-PDF של התלמוד הבבלי בדף הנכון ליום.
class OpenDailyPageAction extends ExternalUriAction {
  const OpenDailyPageAction();
}

/// רענון הספרייה מהדיסק ועדכון אינדקס החיפוש (ספרים חדשים + ספרים שתוכנם
/// השתנה). מיועד לתוכנה חיצונית שמעדכנת את קבצי הספרייה.
class ReindexLibraryAction extends ExternalUriAction {
  const ReindexLibraryAction();
}

/// עדכון הספרייה מהמראה שהמעדכן הלא-מקוון כתב לכונן, אחרי אישור המשתמש.
///
/// [requestId] — מזהה שהמבקש מצפה למצוא ביומן התוצאות; `null` כשלא נשלח.
class UpdateLibraryFromMirrorAction extends ExternalUriAction {
  final String mirrorPath;
  final String? requestId;
  const UpdateLibraryFromMirrorAction(this.mirrorPath, {this.requestId});
}

/// פתיחת חלון אוצריא חדש וריק (ללא כרטיסיה).
class OpenNewWindowAction extends ExternalUriAction {
  const OpenNewWindowAction();
}

/// שאילתת מידע — אוספת דוח JSON על התוכנה/הספרייה/התוספים/השגיאות ומציגה
/// אותו בפופאפ. בשונה מכל שאר הפעולות אינה מנווטת לשום מקום.
///
/// [errorLimit] — מספר רשומות השגיאה האחרונות שייכללו בדוח.
/// [fileLimit] — מספר קובצי הספרים שיפורטו לכל תיקייה אישית במקטע `folders`.
class ShowInfoAction extends ExternalUriAction {
  final InfoTopic topic;
  final int errorLimit;
  final int fileLimit;
  const ShowInfoAction(
    this.topic, {
    this.errorLimit = ExternalUriRouter.defaultInfoErrorLimit,
    this.fileLimit = PersonalFoldersInfo.defaultFileLimit,
  });
}

/// מפענח קישורי `otzaria://...` לפעולה דומיין.
///
/// סכמות וכתובות נתמכות:
/// * `otzaria://open/calendar`              – לוח שנה
/// * `otzaria://open/gematria`              – גימטריה
/// * `otzaria://open/notes`                 – הערות אישיות
/// * `otzaria://open/shamor_zachor`         – שמור וזכור
/// * `otzaria://open/measurements`          – מדות ושיעורים
///   - `?category=<קטגוריה>&value=<n>&from=<יחידה>&to=<יחידה>&opinion=<שיטה>`
///     שחזור חישוב (opinion אופציונלי)
/// * `otzaria://open/aramaic_dictionary`    – מילון ארמי-עברי
/// * `otzaria://open/acronyms_dictionary`   – ראשי תיבות
/// * `otzaria://open/tikkun_korim`          – תיקון קוראים
/// * `otzaria://open/biographies`           – ביוגרפיות
/// * `?q=<text>` (גם ב-`tool/<id>`)          – חיפוש מיידי בביוגרפיות, בראשי
///   תיבות, במילון ובגימטריה; `&from=hebrew` במילון: מעברית לארמית
/// * `otzaria://open/library`               – ספרייה
/// * `otzaria://open/search`                – פותח את מסך החיפוש (ללא הפעלת חיפוש)
/// * `otzaria://open/search?q=<text>`        – פותח לשונית חיפוש חדשה ומפעיל חיפוש
///   - `&mode=advanced|exact|fuzzy|smart` מצב החיפוש (מתקדם/מדויק/מקורב/חכם);
///     ערך לא מוכר או חסר — מצב ברירת המחדל (מתקדם)
/// * `otzaria://open/settings`              – הגדרות (הלשונית הנוכחית)
/// * `otzaria://open/settings/design`       – הגדרות › מראה
/// * `otzaria://open/settings/text`         – הגדרות › כתב
/// * `otzaria://open/settings/library`      – הגדרות › ספרייה
/// * `otzaria://open/settings/library/attached-databases` – מסדי ספרים אישיים
/// * `otzaria://open/settings/tools`        – הגדרות › כלים
/// * `otzaria://open/settings/shortcuts`    – הגדרות › קיצורים
/// * `otzaria://open/settings/system`       – הגדרות › מערכת
/// * `otzaria://open/settings/about`        – הגדרות › אודות
/// * `otzaria://open/tools`                 – פותח את פאנל הכלים
/// * `otzaria://open/history`               – פותח את דיאלוג ההיסטוריה
/// * `otzaria://open/bookmarks`             – פותח את דיאלוג הסימניות
/// * `otzaria://open/detection`             – פותח חלונית איתור מקורות ריקה
/// * `otzaria://open/detection?q=<text>`    – פותח חלונית איתור מקורות עם טקסט מילוי-מראש
/// * `otzaria://open/inspection`            – פותח מסך עיון בספר האחרון שנפתח
/// * `otzaria://open/sdk`                   – פותח הגדרות ← כלים (ניהול תוספים)
/// * `otzaria://open/daily_page`            – פותח את הדף היומי (PDF תלמוד בבלי בדף הנכון)
/// * `otzaria://open/report`                – פותח את טופס הדיווח על התוכנה
/// * `otzaria://open/reports`               – פותח את חלון ניהול הדיווחים השמורים
/// * `otzaria://open/donate`                – פותח את חלונית התרומה בנדרים+ (גם `nedarim`)
/// * `otzaria://open/tool/<tool-id>`        – כרטיסיית כלי בעיון לפי מזהה מלא
/// * `otzaria://open/plugin/<plugin-id>`    – פתיחת תוסף ישירות לפי מזהה (גם לא-מוצמד)
/// * `otzaria://open/tab/<index>`           – מעבר לטאב פתוח לפי מיקומו (0-based)
///   - `?window=<id>` החלון שהטאב שייך לו (ברירת מחדל: החלון הפעיל)
/// * `otzaria://open/tab?window=<id>&key=<id>` – מעבר לכרטיסיה חיה ב-Jump List
/// * `otzaria://open/book/<id>`             – פתיחת ספר טקסט בעיון לפי מזהה DB
///   - `?index=<n>` קפיצה לסעיף התחלתי (n >= 0)
///   - `?q=<text>`  מחרוזת חיפוש להדגשה
///   - `?mark`      הדגשת כל תוכן המקטע ב-index (דגל ללא ערך)
///   - `?m=<text>`  הדגשת טקסט ספציפי בתוך המקטע (URL-encoded)
///   - סדר עדיפות להדגשה: m > mark > q
/// * `otzaria://open/pdf/<id>`              – פתיחת ספר PDF לפי מזהה DB (משותף עם TextBook)
///   - `?index=<n>` קפיצה לעמוד התחלתי (n >= 0)
/// * `otzaria://plugin/install?url=<download>` – התקנת תוסף
///   - `&overwrite=true|false` דריסת תוסף קיים
///   - `&token=<t>&callback=<url>` דיווח תוצאת ההתקנה חזרה לאתר החנות
///     (ה-callback חייב להיות באותו origin של כתובת ההורדה)
/// * `otzaria://plugin/install-local?path=<abs-path>` – התקנת תוסף מקובץ מקומי
///   (משמש לשיוך קובץ `.otzplugin` במערכת ההפעלה). הנתיב חייב להיות מוחלט,
///   להסתיים ב-`.otzplugin`, ואינו נתיב UNC/התקן (ראה `_untrustedPathRejection`).
/// * `otzaria://window/new`                – פתיחת חלון אוצריא חדש וריק
/// * `otzaria://library/reindex`            – רענון הספרייה מהדיסק ועדכון האינדקס
///   (מיועד לתוכנה חיצונית שמעדכנת את קבצי הספרייה)
/// * `otzaria://library/update-from-mirror?path=<abs-path>` – עדכון הספרייה
///   מהמראה שבתיקייה, אחרי אישור המשתמש. הנתיב נבדק כמו ב-install-local
///   - `&request=<id>` מזהה הבקשה ביומן התוצאות (`[A-Za-z0-9_-]`, עד 64 תווים)
/// * `otzaria://info`                       – דוח JSON מלא (תוכנה + ספרייה + תוספים + שגיאות)
/// * `otzaria://info/app`                   – מידע על התוכנה (גרסה, תאריכי התקנה/עדכון, סוג התקנה)
/// * `otzaria://info/library`               – מידע על הספרייה (גרסה, תאריך עדכון, מספרי ספרים)
/// * `otzaria://info/folders`               – התיקיות שהוגדרו כספרים אישיים וקובצי הספרים שבהן
///   - `?files=<n>` מספר הקבצים המפורטים לכל תיקייה (0..[ExternalUriRouter.maxInfoFileLimit]);
///     `0` = ספירות בלבד
/// * `otzaria://info/plugins`               – מידע על התוספים (גרסת WebView, מזהים וגרסאות)
/// * `otzaria://info/errors`                – השגיאות האחרונות מקובצי הלוג
///   - `?limit=<n>` מספר הרשומות (1..[ExternalUriRouter.maxInfoErrorLimit])
///
/// הסכמה, ה-host והתת-נתיב הראשון אינם רגישים לאותיות גדולות/קטנות.
class ExternalUriRouter {
  /// מספר רשומות השגיאה שנכללות ב-`info` כשלא צוין `limit=`.
  static const int defaultInfoErrorLimit = 5;

  /// תקרה ל-`limit=` — דוח ארוך מזה אינו קריא בפופאפ ומכביד על קריאת הלוג.
  static const int maxInfoErrorLimit = 50;

  /// תקרה ל-`files=` — פירוט ארוך מזה לכל תיקייה הופך את הפופאפ לבלתי-קריא.
  /// ה-CLI אינו כפוף לה: הקורא בשורת הפקודה מהימן ומקבל בדיוק מה שביקש.
  static const int maxInfoFileLimit = 500;

  static const Map<String, String> _toolAliases = {
    'calendar': 'builtin.calendar',
    'gematria': 'builtin.gematria',
    'notes': 'builtin.notes',
    'shamor_zachor': 'builtin.shamor_zachor',
    'measurements': 'builtin.measurements',
    'tikkun_korim': 'builtin.tikkun_korim',
    'aramaic_dictionary': 'builtin.aramaic_dictionary',
    'acronyms_dictionary': 'builtin.acronyms_dictionary',
    'biographies': 'builtin.biographies',
  };

  static const Map<String, Screen> _screenAliases = {
    'search': Screen.search,
  };

  /// מיפוי הפרמטר `mode=` של `open/search` ל-[SearchMode].
  static const Map<String, SearchMode> _searchModeAliases = {
    'advanced': SearchMode.advanced,
    'exact': SearchMode.exact,
    'fuzzy': SearchMode.fuzzy,
  };

  /// מיפוי מחרוזת לשונית (מנתיב URL) ל-[SettingsTab].
  static const Map<String, SettingsTab> _settingsTabAliases = {
    'design': SettingsTab.design,
    'text': SettingsTab.text,
    'library': SettingsTab.library,
    'tools': SettingsTab.tools,
    'shortcuts': SettingsTab.shortcuts,
    'system': SettingsTab.system,
    'about': SettingsTab.about,
  };

  static const String _kitveiHaKodeshScheme = 'kitveihakodeshapp';

  /// האם [text] (כפי שהודבק בשדה חיפוש) הוא קישור נתמך וניתן לפענוח:
  /// `otzaria://`, או קישור ספר של אפליקציה אחרת שמומר בעזרת [normalizeUri].
  /// קישורי `zayit://` אינם נתמכים: מזהי הספרים של זית שונים ממזהי אוצריא (#7316).
  static bool isDeepLinkText(String text) {
    final trimmed = text.trim();
    final lower = trimmed.toLowerCase();
    if (!lower.startsWith('otzaria://') &&
        !lower.startsWith('$_kitveiHaKodeshScheme://')) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    return uri != null && parseUri(uri) != null;
  }

  /// ממיר קישורי ספר של אפליקציות אחרות לפורמט `otzaria://` המקביל.
  /// מחזיר את ה-Uri המקורי אם הוא כבר `otzaria://`, ו-null אם הסכמה לא מוכרת.
  ///
  /// נתמך:
  ///   `kitveihakodeshapp://book/{id}`        → `otzaria://open/book/{id}`
  ///   `kitveihakodeshapp://book/{id}?index=` → `otzaria://open/book/{id}?index={index}`
  ///
  /// מזהה הספר הוא מזהה ה-DB של אוצריא. `index` שאינו מספר שלם אי-שלילי נשמט,
  /// והספר נפתח בלי מיקום.
  static Uri? normalizeUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'otzaria') return uri;
    if (scheme != _kitveiHaKodeshScheme) return null;
    if (uri.host.toLowerCase() != 'book') return null;

    final List<String> segments;
    try {
      segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    } on FormatException {
      return null;
    }
    if (segments.isEmpty) return null;
    final bookId = int.tryParse(segments[0]);
    if (bookId == null || bookId <= 0) return null;

    final index = int.tryParse(_queryParametersOf(uri)['index'] ?? '');

    return Uri(
      scheme: 'otzaria',
      host: 'open',
      pathSegments: ['book', bookId.toString()],
      queryParameters: index != null && index >= 0
          ? {'index': index.toString()}
          : null,
    );
  }

  static ExternalUriAction? parseUri(Uri uri) {
    final normalized = normalizeUri(uri);
    if (normalized == null) return null;
    if (normalized != uri) return parseUri(normalized);
    if (uri.scheme.toLowerCase() != 'otzaria') {
      return null;
    }

    final host = uri.host.toLowerCase();
    if (host == 'open') {
      return _parseOpen(uri);
    }
    if (host == 'library') {
      final segments = uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .toList();
      if (segments.length == 1 && segments.first.toLowerCase() == 'reindex') {
        return const ReindexLibraryAction();
      }
      final mirror = _rawMirrorUpdate(uri);
      if (mirror == null || _mirrorUpdateRejection(mirror) != null) {
        return null;
      }
      return UpdateLibraryFromMirrorAction(
        mirror.path,
        requestId: mirror.requestId,
      );
    }
    if (host == 'window') {
      final segments = uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .toList();
      if (segments.length == 1 && segments.first.toLowerCase() == 'new') {
        return const OpenNewWindowAction();
      }
      return null;
    }
    if (host == 'info') {
      return _parseInfo(uri);
    }
    if (host == 'plugin') {
      final localPath = _parseLocalInstall(uri);
      if (localPath != null) {
        return InstallLocalPluginAction(localPath);
      }
      final request = PluginStoreLinkParser.parseUri(uri);
      if (request == null) return null;
      return InstallPluginAction(request);
    }
    return null;
  }

  /// כמו [Uri.queryParameters], אבל שורד אחוזי-קידוד שאינם UTF-8. מאקרו/VBA
  /// ותיק ב-Windows מקודד עברית ב-Windows-1255 (למשל `?q=%F9%EC%E5%ED`),
  /// ו-[Uri.queryParameters] זורק עליו FormatException שממית את הקישור כולו.
  static Map<String, String> _queryParametersOf(Uri uri) {
    try {
      return uri.queryParameters;
    } on FormatException {
      final params = <String, String>{};
      for (final pair in uri.query.split('&')) {
        if (pair.isEmpty) continue;
        final split = pair.indexOf('=');
        final rawKey = split < 0 ? pair : pair.substring(0, split);
        final rawValue = split < 0 ? '' : pair.substring(split + 1);
        params[_decodeLegacyComponent(rawKey)] = _decodeLegacyComponent(
          rawValue,
        );
      }
      return params;
    }
  }

  /// פענוח רכיב query עם אחוזי-קידוד בקידוד לא ידוע: אוספים את הבייטים
  /// הגולמיים ומזהים את הקידוד (UTF-8 / Windows-1255 / ISO-8859-8 / CP862).
  static String _decodeLegacyComponent(String component) {
    final bytes = BytesBuilder(copy: false);
    for (var i = 0; i < component.length; i++) {
      final char = component[i];
      if (char == '%' && i + 2 < component.length) {
        final code = int.tryParse(component.substring(i + 1, i + 3), radix: 16);
        if (code != null) {
          bytes.addByte(code);
          i += 2;
          continue;
        }
      }
      bytes.add(utf8.encode(char == '+' ? ' ' : char));
    }
    return decodeTextBytesSmart(bytes.takeBytes());
  }

  /// `otzaria://info[/<topic>][?limit=<n>][?files=<n>]`. נתיב ריק שווה ל-`all`.
  static ExternalUriAction? _parseInfo(Uri uri) {
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.length > 1) return null;

    final topic = segments.isEmpty
        ? InfoTopic.all
        : InfoTopic.fromSlug(segments.first);
    if (topic == null) return null;

    final parameters = _queryParametersOf(uri);

    final rawLimit = int.tryParse(parameters['limit']?.trim() ?? '');
    final errorLimit = (rawLimit == null || rawLimit <= 0)
        ? defaultInfoErrorLimit
        : math.min(rawLimit, maxInfoErrorLimit);

    // `files=0` הוא ערך משמעותי — ספירות בלי רשימת קבצים — ולכן רק ערך
    // שלילי או לא-מספרי נופל לברירת המחדל.
    final rawFiles = int.tryParse(parameters['files']?.trim() ?? '');
    final fileLimit = (rawFiles == null || rawFiles < 0)
        ? PersonalFoldersInfo.defaultFileLimit
        : math.min(rawFiles, maxInfoFileLimit);

    return ShowInfoAction(topic, errorLimit: errorLimit, fileLimit: fileLimit);
  }

  /// `q=` לכלי שיודע לקבל אותו; `from=hebrew` הופך את כיוון המילון הארמי.
  static ToolQuery? _toolQueryOf(
    String toolId,
    Map<String, String> parameters,
    Uri uri,
  ) {
    if (!ToolQuery.supportedToolIds.contains(toolId)) return null;
    if (toolId == 'builtin.measurements') {
      final seen = <String>{};
      for (final pair in uri.query.split('&')) {
        final key = _decodeLegacyComponent(pair.split('=').first);
        if (const {
              'category',
              'value',
              'from',
              'to',
              'opinion',
            }.contains(key) &&
            !seen.add(key)) {
          return null;
        }
      }
      final link = MeasurementLink.fromParameters(parameters);
      return link == null ? null : ToolQuery.measurement(link);
    }
    final id = parameters['id']?.trim();
    if (toolId == 'builtin.biographies' && id != null && id.isNotEmpty) {
      return ToolQuery.biography(id);
    }
    final text = parameters['q']?.trim() ?? '';
    if (text.isEmpty) return null;
    final from = parameters['from']?.trim().toLowerCase();
    return ToolQuery(
      text,
      hebrewToAramaic:
          toolId == 'builtin.aramaic_dictionary' && from == 'hebrew',
    );
  }

  static String? _parseLocalInstall(Uri uri) {
    final rawPath = _rawLocalInstallPath(uri);
    if (rawPath == null || _localPluginPathRejection(rawPath) != null) {
      return null;
    }
    return rawPath;
  }

  static String? _rawLocalInstallPath(Uri uri) {
    if (uri.scheme.toLowerCase() != 'otzaria' ||
        uri.host.toLowerCase() != 'plugin') {
      return null;
    }
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .map((segment) => segment.toLowerCase())
        .toList();
    final isLocalInstall =
        segments.length == 1 && segments.first == 'install-local';
    if (!isLocalInstall) return null;

    final rawPath = _queryParametersOf(uri)['path']?.trim();
    return rawPath == null || rawPath.isEmpty ? null : rawPath;
  }

  /// קישור install-local שהנתיב בו נדחה: הנתיב שהתקבל והסיבה, או `null`.
  static ({String path, String reason})? rejectedLocalInstall(Uri uri) {
    final rawPath = _rawLocalInstallPath(uri);
    if (rawPath == null) return null;
    final reason = _localPluginPathRejection(rawPath);
    return reason == null ? null : (path: rawPath, reason: reason);
  }

  static ({String path, String? requestId})? _rawMirrorUpdate(Uri uri) {
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.length != 1 ||
        segments.first.toLowerCase() != 'update-from-mirror') {
      return null;
    }
    final parameters = _queryParametersOf(uri);
    final path = parameters['path']?.trim();
    if (path == null || path.isEmpty) return null;
    final requestId = parameters['request']?.trim();
    return (
      path: path,
      requestId: requestId == null || requestId.isEmpty ? null : requestId,
    );
  }

  static final _requestIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static String? _mirrorUpdateRejection(
    ({String path, String? requestId}) request,
  ) {
    final requestId = request.requestId;
    if (requestId != null && !_requestIdPattern.hasMatch(requestId)) {
      return 'invalid request id';
    }
    return _untrustedPathRejection(request.path);
  }

  /// קישור update-from-mirror שנדחה: הנתיב, מזהה הבקשה כשהוא תקין, והסיבה.
  static ({String path, String? requestId, String reason})?
  rejectedMirrorUpdate(Uri uri) {
    if (uri.scheme.toLowerCase() != 'otzaria' ||
        uri.host.toLowerCase() != 'library') {
      return null;
    }
    final request = _rawMirrorUpdate(uri);
    if (request == null) return null;
    final reason = _mirrorUpdateRejection(request);
    if (reason == null) return null;
    final requestId = request.requestId;
    return (
      path: request.path,
      // מזהה פגום לא נכתב ליומן: הקורא אינו יכול להתאים אותו ממילא.
      requestId: requestId != null && _requestIdPattern.hasMatch(requestId)
          ? requestId
          : null,
      reason: reason,
    );
  }

  /// הקשר הנתיבים לאימות נתיבים מקישור — סמנטיקת הפלטפורמה הנוכחית.
  /// ניתן להחלפה בבדיקות כדי לאמת התנהגות Windows/POSIX מכל פלטפורמה.
  @visibleForTesting
  static p.Context pathContext = p.context;

  /// הסיבה לדחיית נתיב מקומי להתקנת תוסף, או `null` כשהוא בטוח. מעבר
  /// ל-[_untrustedPathRejection], חובה סיומת `.otzplugin` כדי לא לקרוא קובץ
  /// שרירותי מהדיסק.
  static String? _localPluginPathRejection(String path) =>
      _untrustedPathRejection(path) ??
      (path.toLowerCase().endsWith('.otzplugin')
          ? null
          : 'not a .otzplugin file');

  /// הסיבה לדחיית נתיב מקישור, או `null` כשהוא בטוח. קישור `otzaria://` ניתן
  /// להפעלה מדף אינטרנט, ולכן הנתיב אינו מהימן:
  /// - נתיב UNC/התקן (`\\server\share`, `\\.\`, `\\?\`, `//host`) נדחה —
  ///   עצם קריאתו גורמת ל-Windows לפתוח חיבור SMB ולדלוף אישורי NTLM לתוקף.
  /// - חובה נתיב מוחלט בסמנטיקת הפלטפורמה הנוכחית (החוזה הוא `<abs-path>`);
  ///   נתיב יחסי נפתר מול תיקיית העבודה ולכן אינו מהימן מקישור חיצוני.
  static String? _untrustedPathRejection(String path) {
    if (path.startsWith(r'\\') || path.startsWith('//')) {
      return 'UNC or device paths are not allowed';
    }
    if (!pathContext.isAbsolute(path)) return 'path is not absolute';
    // ב-Windows נתיב כמו `\foo` נחשב rooted אך יחסי-לכונן הנוכחי — נדרש
    // כונן מפורש כדי שהנתיב יהיה מוחלט באמת.
    if (pathContext.style == p.Style.windows &&
        !RegExp(r'^[A-Za-z]:').hasMatch(path)) {
      return 'path has no drive letter';
    }
    return null;
  }

  static ExternalUriAction? _parseOpen(Uri uri) {
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) {
      return null;
    }

    final queryParameters = _queryParametersOf(uri);

    final firstLower = segments.first.toLowerCase();

    if (firstLower == 'tab' && segments.length <= 2) {
      return _parseTab(segments, queryParameters);
    }

    if (segments.length == 1) {
      return _parseSingleSegment(firstLower, queryParameters, uri);
    }

    if (segments.length == 3 &&
        firstLower == 'settings' &&
        segments[1].toLowerCase() == 'library' &&
        segments[2].toLowerCase() == 'attached-databases') {
      return const OpenSettingsTabAction(
        tab: SettingsTab.library,
        cardId: 'library.attached_libraries',
      );
    }

    // settings/<tab> — פותח הגדרות ומנווט ללשונית הרצויה.
    if (segments.length == 2 && firstLower == 'settings') {
      final tabKey = segments[1].toLowerCase();
      final tab = _settingsTabAliases[tabKey];
      // לשונית לא מוכרת — מתעלמים (מחזירים null, לא OpenSettingsTabAction ריק)
      if (tab == null) return null;
      return OpenSettingsTabAction(tab: tab);
    }

    if (segments.length == 2 && firstLower == 'tool') {
      final rawId = segments[1].trim();
      if (rawId.isEmpty) {
        return null;
      }
      return OpenToolAction(
        rawId,
        query: _toolQueryOf(rawId, queryParameters, uri),
      );
    }

    if (segments.length == 2 && firstLower == 'plugin') {
      final rawId = segments[1].trim();
      if (rawId.isEmpty) {
        return null;
      }
      return OpenPluginAction(rawId);
    }

    if (segments.length == 2 && firstLower == 'book') {
      return _parseBook(segments, queryParameters);
    }

    if (segments.length == 2 && firstLower == 'pdf') {
      return _parsePdf(segments, queryParameters);
    }

    return null;
  }

  /// `tab/<index>` או `tab?window=&key=`: מעבר ללשונית.
  static ExternalUriAction? _parseTab(
    List<String> segments,
    Map<String, String> queryParameters,
  ) {
    final window = queryParameters['window']?.trim();
    final rawKey = queryParameters['key']?.trim();
    final key = rawKey == null || rawKey.isEmpty ? null : rawKey;
    final windowId = window == null || window.isEmpty
        ? null
        : AppWindowId(window);
    if (segments.length == 1) {
      return windowId == null || key == null
          ? null
          : SwitchToTabAction(null, window: windowId, key: key);
    }
    final index = int.tryParse(segments[1].trim());
    return index == null || index < 0
        ? null
        : SwitchToTabAction(index, window: windowId, key: key);
  }

  /// כתובת של מקטע אחד: חיפוש, איתור, מסכים, כלים ודיאלוגים.
  static ExternalUriAction? _parseSingleSegment(
    String firstLower,
    Map<String, String> queryParameters,
    Uri uri,
  ) {
    // search?q=<text> מקבל טיפול מיוחד — יוצר לשונית ומפעיל חיפוש.
    if (firstLower == 'search') {
      final rawQuery = queryParameters['q']?.trim();
      if (rawQuery != null && rawQuery.isNotEmpty) {
        final rawMode = queryParameters['mode']?.trim().toLowerCase();
        return RunSearchAction(
          rawQuery,
          mode: _searchModeAliases[rawMode],
          smart: rawMode == 'smart',
        );
      }
    }

    // detection?q=<text> — פותח חלונית איתור מקורות עם טקסט מילוי-מראש.
    // ללא q — פותח חלונית איתור ריקה.
    if (firstLower == 'detection') {
      final rawQuery = queryParameters['q']?.trim() ?? '';
      return RunDetectionAction(rawQuery);
    }

    // inspection — פותח מסך עיון בספר האחרון.
    if (firstLower == 'inspection') {
      return const OpenInspectionAction();
    }

    // sdk — פותח דיאלוג ניהול תוספים.
    if (firstLower == 'sdk') {
      return const OpenSdkAction();
    }

    // daily_page — פותח את ספר ה-PDF של התלמוד בדף הנכון ליום.
    if (firstLower == 'daily_page') {
      return const OpenDailyPageAction();
    }

    if (firstLower == 'report') {
      return const OpenAppReportAction();
    }

    if (firstLower == 'reports') {
      return const OpenReportsManagementAction();
    }

    if (firstLower == 'donate' || firstLower == 'nedarim') {
      return const OpenDonationAction();
    }

    // settings בלי sub-tab — פותח הגדרות ללא ניווט לטאב ספציפי.
    if (firstLower == 'settings') {
      return const OpenSettingsTabAction();
    }

    // history — פותח דיאלוג היסטוריה.
    if (firstLower == 'history') {
      return const OpenHistoryAction();
    }

    // bookmarks — פותח דיאלוג סימניות.
    if (firstLower == 'bookmarks') {
      return const OpenBookmarksAction();
    }

    final toolId = _toolAliases[firstLower];
    if (toolId != null) {
      return OpenToolAction(
        toolId,
        query: _toolQueryOf(toolId, queryParameters, uri),
      );
    }
    if (firstLower == 'tools') {
      return const OpenToolsLauncherAction();
    }
    if (firstLower == 'library') {
      return const OpenLibraryAction();
    }
    final screen = _screenAliases[firstLower];
    if (screen != null) {
      return OpenScreenAction(screen);
    }
    return null;
  }

  /// `book/<id>`: פתיחת ספר טקסט, עם מיקום, חיפוש וסימון.
  static ExternalUriAction? _parseBook(
    List<String> segments,
    Map<String, String> queryParameters,
  ) {
    final bookId = int.tryParse(segments[1].trim());
    if (bookId == null || bookId <= 0) {
      return null;
    }

    // מסד מצורף שאינו מוכר עדיין נפתח כ"לא נמצא" בשלב האיתור.
    final source = parseBookLinkSourceParam(queryParameters['source']);
    if (source == null) return null;

    final indexParam = queryParameters['index']?.trim();
    final parsedIndex = indexParam == null || indexParam.isEmpty
        ? null
        : int.tryParse(indexParam);
    final index = (parsedIndex != null && parsedIndex >= 0)
        ? parsedIndex
        : null;

    final rawQuery = queryParameters['q']?.trim();
    final rawSearchQuery = (rawQuery == null || rawQuery.isEmpty)
        ? null
        : rawQuery;

    // mark — דגל בוליאני: קיים ב-queryParameters גם ללא ערך (?mark) וגם עם ערך ריק (?mark=)
    final markSection = queryParameters.containsKey('mark');

    // m — טקסט ספציפי לסימון; מתעלמים מערך ריק או רווחים בלבד
    final rawMark = queryParameters['m']?.trim();
    final markText = (rawMark == null || rawMark.isEmpty) ? null : rawMark;

    final selectLine = index != null && queryParameters.containsKey('select');

    // אכיפת עדיפות m > mark > q: אם יש סימון מקומי (m או mark), q מתעלם
    // לחלוטין כדי שלא תיפתח לשונית חיפוש כללית במקביל. כך הקישור מתנהג
    // כפי שמתואר בתיעוד והקריאה ל-API חד-משמעית.
    final searchQuery = (markText != null || markSection)
        ? null
        : rawSearchQuery;

    return OpenBookAction(
      bookId,
      source: source,
      index: index,
      searchQuery: searchQuery,
      markSection: markSection,
      markText: markText,
      markRange: markText == null
          ? null
          : TextHighlightRange.fromQueryParameters(queryParameters),
      selectLine: selectLine,
    );
  }

  /// `pdf/<id>`: פתיחת ספר PDF בעמוד.
  static ExternalUriAction? _parsePdf(
    List<String> segments,
    Map<String, String> queryParameters,
  ) {
    final bookId = int.tryParse(segments[1].trim());
    if (bookId == null || bookId <= 0) {
      return null;
    }

    // מסד מצורף שאינו מוכר עדיין נפתח כ"לא נמצא" בשלב האיתור.
    final source = parseBookLinkSourceParam(queryParameters['source']);
    if (source == null) return null;

    final indexParam = queryParameters['index']?.trim();
    final parsedIndex = int.tryParse(indexParam ?? '');
    final page = (parsedIndex != null && parsedIndex >= 1) ? parsedIndex : null;

    return OpenPdfBookAction(bookId, source: source, page: page);
  }
}
