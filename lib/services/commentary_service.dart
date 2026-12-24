import 'package:flutter/foundation.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

import 'dart:isolate';

/// מייצג קבוצת קטעי פירוש רצופים מאותו ספר
///
/// הערה: שונה מ-CommentatorGroup שמייצג קבוצת מפרשים לפי תקופה.
/// LinkGroup מייצג קבוצה של קישורים (Links) שכולם מאותו ספר.
class LinkGroup {
  final String bookTitle;
  final List<Link> links;

  const LinkGroup({required this.bookTitle, required this.links});
}

/// סדר הדורות למיון
enum CommentaryEra {
  torahShebichtav(0, 'תורה שבכתב'),
  chazal(1, 'חז"ל'),
  geonim(2, 'גאונים'),
  rishonim(3, 'ראשונים'),
  acharonim(4, 'אחרונים'),
  modern(5, 'מחברי זמננו'),
  other(6, 'שאר מפרשים');

  final int order;
  final String hebrewName;

  const CommentaryEra(this.order, this.hebrewName);

  /// הדור ששמו בעברית [name]; 'מפרשים נוספים' וכל שם לא מוכר -> [other].
  static CommentaryEra fromHebrewName(String name) {
    for (final era in values) {
      if (era.hebrewName == name) return era;
    }
    return other;
  }

  /// התווית בפאנל הקישורים, שבו היעדים אינם בהכרח מפרשים (דף גמרא, פסוק,
  /// סימן בשו"ע) ולכן "שאר מפרשים" שגוי שם.
  String get linkPanelName =>
      this == CommentaryEra.other ? 'ספרים נוספים' : hebrewName;
}

/// שירות מרכזי לטיפול בלוגיקת המפרשים
///
/// מרכז את כל הפעולות הנפוצות על מפרשים וקישורים:
/// - קיבוץ קישורים לפי ספר
/// - מיון לפי דורות
/// - סינון לפי מפרשים פעילים
class CommentaryService {
  static const int _asyncGroupingThreshold = 80;

  /// מטמון דורות לפי שם ספר - ממולא ע"י [preloadEras]
  ///
  /// מאפשר מיון סינכרוני (כמו בתפריט ההקשר) לאחר שהדורות נטענו פעם אחת
  static final Map<String, CommentaryEra> _eraCache = {};

  static int _eraCacheVersion = 0;

  /// גרסת מטמון הדורות. עולה בכל ניקוי, כדי שצרכנים שמזכירים "כבר טענתי"
  /// יידעו שעליהם לטעון מחדש.
  static int get eraCacheVersion => _eraCacheVersion;

  /// מנקה את מטמון הדורות
  ///
  /// יש לקרוא בעת רענון/איפוס הספרייה, כדי שסיווגי דורות ישנים לא יישארו
  /// בזיכרון לאחר החלפת נתונים.
  static void clearEraCache() {
    // המטמון כאן נגזר מ-_csvCache שב-text_manipulation; ניקוי שלו בלבד מותיר
    // את המקור המיושן וממלא את המטמון מחדש מאותם נתונים.
    utils.clearCommentatorOrderCache();
    _eraCache.clear();
    _eraCacheVersion++;
  }

  /// מזין דורות ישירות למטמון, לטסטים שאין בהם DB.
  @visibleForTesting
  static void seedEraCache(Map<String, CommentaryEra> eras) =>
      _eraCache.addAll(eras);

  /// מפתח צ׳יפ יציב לדור, במרחב מפתחות נפרד מסוגי הקישור.
  static String eraChipKey(CommentaryEra era) =>
      '${LinkTypes.eraKeyPrefix}${era.name.toUpperCase()}';

  /// הדור שמאחורי מפתח צ׳יפ, או null אם אין זה מפתח דור מוכר.
  static CommentaryEra? eraFromChipKey(String key) {
    if (!LinkTypes.isEraKey(key)) return null;
    final name = key.substring(LinkTypes.eraKeyPrefix.length);
    for (final era in CommentaryEra.values) {
      if (era.name.toUpperCase() == name) return era;
    }
    return null;
  }

  /// מפתח הצ׳יפ של קישור: סוג הקישור הקנוני, או מפתח דור ספר היעד עבור
  /// סוגים שתווית הסוג שלהם חסרת משמעות ([LinkTypes.eraGroupedTypes]).
  static String linkChipKey(Link link) {
    final type = LinkTypes.canonicalType(link.connectionType);
    if (!LinkTypes.eraGroupedTypes.contains(type)) return type;
    return eraChipKey(
      getCachedBookEra(
        utils.getTitleFromPath(link.path2),
        source: link.targetSource,
      ),
    );
  }

  /// כל מפתחות הצ׳יפ שקישור משתייך אליהם: [linkChipKey], ובנוסף
  /// [LinkTypes.onBookKey] כשספר היעד הוא ספר "על [openBookTitle]".
  /// קישור יכול להשתייך לכמה צ׳יפים, והסינון ביניהם הוא איחוד.
  static Set<String> linkChipKeys(Link link, {String? openBookTitle}) {
    final keys = {linkChipKey(link)};
    if (isLinkOnBook(link, openBookTitle)) keys.add(LinkTypes.onBookKey);
    return keys;
  }

  /// האם ספר היעד של [link] הוא ספר "על [openBookTitle]" (כמו "רש״י על ברכות").
  /// מחקה את בדיקת הנושא בפאנל המפרשים (`utils.hasTopic`).
  static bool isLinkOnBook(Link link, String? openBookTitle) {
    final bookTitle = openBookTitle?.trim() ?? '';
    if (bookTitle.isEmpty) return false;
    return utils.getTitleFromPath(link.path2).contains('על $bookTitle');
  }

  /// התווית של מפתח צ׳יפ — לדורות, לסוגי קישור ולצ׳יפ "על <הספר הפתוח>".
  static String chipKeyLabel(String key, {String? openBookTitle}) {
    if (key == LinkTypes.onBookKey) return 'על ${openBookTitle ?? ''}'.trim();
    final era = eraFromChipKey(key);
    if (era != null) return era.linkPanelName;
    return LinkTypes.hebrewLabel(key);
  }

  /// מקבץ רשימת קישורים לקבוצות לפי שם הספר (רק קטעים רצופים)
  ///
  /// [links] - רשימת הקישורים לקיבוץ
  ///
  /// מחזיר רשימת קבוצות כאשר כל קבוצה מכילה קישורים רצופים מאותו ספר
  static List<LinkGroup> groupConsecutiveLinks(List<Link> links) {
    if (links.isEmpty) return [];

    final groups = <LinkGroup>[];
    String? currentTitle;
    List<Link> currentGroup = [];
    String? lastPath;

    for (final link in links) {
      final String title;
      if (link.path2 == lastPath) {
        title = currentTitle!;
      } else {
        title = utils.getTitleFromPath(link.path2);
      }

      if (currentTitle == null || currentTitle != title) {
        // ספר חדש - שומר את הקבוצה הקודמת ומתחיל קבוצה חדשה
        if (currentGroup.isNotEmpty) {
          groups.add(
            LinkGroup(
              bookTitle: currentTitle!,
              links: List.unmodifiable(currentGroup),
            ),
          );
        }
        currentTitle = title;
        lastPath = link.path2;
        currentGroup = [link];
      } else {
        // אותו ספר - מוסיף לקבוצה הנוכחית
        currentGroup.add(link);
      }
    }

    // מוסיף את הקבוצה האחרונה
    if (currentGroup.isNotEmpty) {
      groups.add(
        LinkGroup(
          bookTitle: currentTitle!,
          links: List.unmodifiable(currentGroup),
        ),
      );
    }

    return groups;
  }

  /// מקבץ רשימת קישורים לקבוצות בצורה אסינכרונית כדי לא לחסום את ה-UI
  static Future<List<LinkGroup>> groupConsecutiveLinksAsync(
    List<Link> links,
  ) async {
    if (links.isEmpty) {
      return const [];
    }

    if (links.length <= _asyncGroupingThreshold) {
      return groupConsecutiveLinks(links);
    }

    return Isolate.run(() => groupConsecutiveLinks(links));
  }

  /// מחזיר את הדור של ספר מפרש לפי שמו (מתוך טבלת המחברים ב-DB)
  ///
  /// [bookTitle] - שם הספר
  ///
  /// מחזיר את הדור המתאים, או [CommentaryEra.other] אם לא נמצא.
  ///
  /// שאילתה חיה לספר בודד, ל-fallback של FindRef בלבד. לכל מיון יש להשתמש
  /// ב-[preloadEras] + [getCachedBookEra] — שאילתה מרוכזת אחת לכל הספרייה.
  static Future<CommentaryEra> getBookEra(String bookTitle) async {
    try {
      final repo = SqliteDataProvider.instance.repository;
      if (repo == null) return CommentaryEra.other;
      final generationInfo = await repo.getBookGenerationInfoByTitle(bookTitle);
      if (generationInfo == null) return CommentaryEra.other;
      return CommentaryEra.fromHebrewName(generationInfo.generationName);
    } catch (e) {
      return CommentaryEra.other;
    }
  }

  /// מחזיר את הדור של ספר מהמטמון בלבד (סינכרוני)
  ///
  /// מחזיר [CommentaryEra.other] אם הדור עדיין לא נטען.
  /// יש להפעיל [preloadEras] מראש כדי למלא את המטמון.
  ///
  /// [source] — המסד של הספר: ספר ממסד מצורף מסווג לפי הדורות של המסד שלו.
  static CommentaryEra getCachedBookEra(
    String bookTitle, {
    BookSource source = BookSource.official,
  }) => _eraCache[_eraKey(bookTitle, source)] ?? CommentaryEra.other;

  /// מפתח המטמון: הכותרת, ולמסד מצורף — גם המקור (כותרת זהה, מסד אחר).
  static String _eraKey(String title, BookSource source) =>
      source is AttachedBookSource ? '${source.wireKey}\u0000$title' : title;

  /// טוען מראש את דורות הקישורים אל המטמון (לשימוש [sortLinksByEraSync])
  ///
  /// הדור נלקח מ-[utils.splitByEra] (טבלת book_generation ב-DB). ספר שאינו
  /// מתויג ב-DB מסווג כ"שאר מפרשים".
  ///
  /// [bookTitles] - שמות הספרים לטעינה (כפילויות מסוננות אוטומטית)
  static Future<void> preloadEras(
    Iterable<String> bookTitles, {
    BookSource source = BookSource.official,
  }) async {
    final missing = bookTitles
        .toSet()
        .where((t) => !_eraCache.containsKey(_eraKey(t, source)))
        .toList();
    if (missing.isEmpty) return;

    final version = _eraCacheVersion;
    final result = await utils.splitByEraWithStatus(missing, source: source);
    if (!result.cacheable || version != _eraCacheVersion) return;

    for (final entry in result.byEra.entries) {
      final era = CommentaryEra.fromHebrewName(entry.key);
      for (final title in entry.value) {
        _eraCache[_eraKey(title, source)] = era;
      }
    }
  }

  /// [preloadEras] לספרי היעד של [links], כל אחד לפי המסד שלו.
  static Future<void> preloadErasForLinks(Iterable<Link> links) async {
    final titlesBySource = <BookSource, Set<String>>{};
    for (final link in links) {
      titlesBySource
          .putIfAbsent(link.targetSource, () => {})
          .add(utils.getTitleFromPath(link.path2));
    }
    for (final entry in titlesBySource.entries) {
      await preloadEras(entry.value, source: entry.key);
    }
  }

  @visibleForTesting
  static int? Function(int bookId) deathYearOfBookId =
      BookChronologyRepository.instance.cachedDeathYearById;

  @visibleForTesting
  static Future<void> Function() warmUpDeathYears =
      BookChronologyRepository.instance.warmUpDeathYearsById;

  /// האם דורות כל יעדי הקישורים נטענו, גם אם סווגו כ"שאר מפרשים".
  static bool hasCachedErasForLinks(Iterable<Link> links) => links.every(
    (link) => _eraCache.containsKey(
      _eraKey(utils.getTitleFromPath(link.path2), link.targetSource),
    ),
  );

  /// ממיין קבוצות מפרשים לפי דורות מתוך המטמון בלבד (סינכרוני)
  ///
  /// יש לקרוא ל-[preloadEras] מראש; ספר שאינו במטמון ימוין כ"שאר מפרשים".
  static List<LinkGroup> sortGroupsByEraSync(List<LinkGroup> groups) {
    if (groups.length <= 1) return groups;

    final present = groups.map((g) => g.bookTitle).toSet();
    final baseByTitle = {
      for (final g in groups)
        g.bookTitle: _notesBaseInSet(g.bookTitle, present),
    };

    // מיון הקבוצות לפי הדור, כשספר "הערות על XX" מעוגן לדור ולמיקום של XX
    final sortedGroups = List<LinkGroup>.from(groups);
    sortedGroups.sort((a, b) {
      final anchorA = baseByTitle[a.bookTitle] ?? a.bookTitle;
      final anchorB = baseByTitle[b.bookTitle] ?? b.bookTitle;
      final eraA = getCachedBookEra(anchorA);
      final eraB = getCachedBookEra(anchorB);

      if (eraA.order != eraB.order) {
        return eraA.order.compareTo(eraB.order);
      }
      final anchorCompare = anchorA.compareTo(anchorB);
      if (anchorCompare != 0) return anchorCompare;

      // באותו עוגן - הבסיס לפני ההערות עליו
      final noteA = baseByTitle[a.bookTitle] != null ? 1 : 0;
      final noteB = baseByTitle[b.bookTitle] != null ? 1 : 0;
      if (noteA != noteB) return noteA.compareTo(noteB);

      return a.bookTitle.compareTo(b.bookTitle);
    });

    return sortedGroups;
  }

  /// מחזיר את ספר-הבסיס של "הערות על XX" רק אם XX נמצא ב-[present], אחרת null.
  static String? _notesBaseInSet(String title, Set<String> present) {
    final base = utils.notesBookBaseTitle(title);
    return (base != null && present.contains(base)) ? base : null;
  }

  /// הדור שלפיו [sortLinksByEraSync] מציב את [link] בתוך [presentTitles].
  ///
  /// ספר "הערות על XX" מעוגן לדור של XX, ולכן מי שמקבץ את הרשימה הממוינת
  /// (למשל פס מבדיל בין דורות) חייב את אותה נוסחה — [getCachedBookEra] על
  /// כותרת הפריט עצמו היה מחזיר "שאר מפרשים" ושובר את הקיבוץ.
  static CommentaryEra sortingEraForLink(Link link, Set<String> presentTitles) {
    final title = utils.getTitleFromPath(link.path2);
    return getCachedBookEra(
      _notesBaseInSet(title, presentTitles) ?? title,
      source: link.targetSource,
    );
  }

  /// ממיין רשימת קישורים שטוחה לפי סדר הדורות
  ///
  /// [links] - רשימת הקישורים למיון
  ///
  /// מחזיר רשימה ממוינת לפי: ספר הבסיס של המפרש -> תורה שבכתב -> חז"ל -> גאונים -> ראשונים -> אחרונים -> מחברי זמננו -> שאר מפרשים
  /// בתוך כל דור (גאונים ואילך) המיון הוא לפי שנת פטירת המחבר, ספר בלי שנה
  /// אחריהם לפי שם הספר, ובתוך אותו ספר לפי מיקום הקטע
  static Future<List<Link>> sortLinksByEra(
    List<Link> links, {
    bool chronological = true,
  }) async {
    if (links.length <= 1) return links;

    await preloadErasForLinks(links);
    if (chronological &&
        links.any(
          (link) =>
              link.targetSource.isOfficial &&
              link.targetBookId != null &&
              _erasByDeathYear.contains(
                getCachedBookEra(
                  utils.getTitleFromPath(link.path2),
                  source: link.targetSource,
                ),
              ),
        )) {
      try {
        await warmUpDeathYears();
      } catch (error) {
        debugPrint('[CommentaryService] death years unavailable: $error');
        return sortLinksByEraSync(links);
      }
    }
    return _sortLinksByEra(links, chronological: chronological);
  }

  /// ממיין רשימת קישורים לפי דורות באופן סינכרוני מתוך המטמון
  ///
  /// משמש בהקשרים סינכרוניים (כמו תפריט הקשר) שבהם אי אפשר להמתין ל-DB.
  /// ספרים שדורם עדיין לא במטמון יטופלו כ"שאר מפרשים".
  /// יש לקרוא ל-[preloadEras] מראש כדי לוודא שהמטמון מלא.
  static List<Link> sortLinksByEraSync(List<Link> links) =>
      _sortLinksByEra(links, chronological: false);

  static List<Link> _sortLinksByEra(
    List<Link> links, {
    required bool chronological,
  }) {
    if (links.length <= 1) return links;

    final titlesByPath = <String, String>{};
    final sourceByTitle = <String, BookSource>{};
    for (final link in links) {
      final title = titlesByPath.putIfAbsent(
        link.path2,
        () => utils.getTitleFromPath(link.path2),
      );
      sourceByTitle.putIfAbsent(title, () => link.targetSource);
    }

    final present = titlesByPath.values.toSet();
    final eraMap = <String, CommentaryEra>{
      for (final title in present)
        title: getCachedBookEra(title, source: sourceByTitle[title]!),
    };
    final yearByTitle = <String, int>{};
    final identityByTitle = <String, String?>{};
    if (chronological) {
      final officialIds = <String, int>{};
      for (final link in links) {
        final title = titlesByPath[link.path2]!;
        final identity = link.targetIdentityKey;
        if (identityByTitle.containsKey(title) &&
            identityByTitle[title] != identity) {
          identityByTitle[title] = null;
        } else {
          identityByTitle[title] = identity;
        }
        final id = link.targetBookId;
        if (id != null && link.targetSource.isOfficial) {
          officialIds[title] = id;
        }
      }
      for (final entry in officialIds.entries) {
        if (identityByTitle[entry.key] == null ||
            !_erasByDeathYear.contains(eraMap[entry.key])) {
          continue;
        }
        if (deathYearOfBookId(entry.value) case final int year) {
          yearByTitle[entry.key] = year;
        }
      }
    }
    final baseByTitle = <String, String?>{
      for (final title in present)
        title:
            _notesBaseInSet(title, present) ??
            (chronological && identityByTitle[title] != null
                ? _namedBaseInSet(
                    title,
                    eraMap,
                    yearByTitle,
                    sourceByTitle,
                    identityByTitle,
                  )
                : null),
    };

    final sorted = List<Link>.from(links);
    sorted.sort(
      (a, b) => _compareLinksByEra(
        a,
        b,
        titlesByPath,
        eraMap,
        baseByTitle,
        yearByTitle,
      ),
    );
    return sorted;
  }

  /// ספר בלי שנה ששמו הוא שם ספר אחר ברשימה עם "פסקי" לפניו ("פסקי תוספות
  /// על ברכות" ← "תוספות על ברכות") מוצב מיד אחרי אותו ספר, באותו דור.
  static String? _namedBaseInSet(
    String title,
    Map<String, CommentaryEra> eraMap,
    Map<String, int> yearByTitle,
    Map<String, BookSource> sourceByTitle,
    Map<String, String?> identityByTitle,
  ) {
    const prefix = 'פסקי ';
    if (!title.startsWith(prefix) ||
        yearByTitle.containsKey(title) ||
        !_erasByDeathYear.contains(eraMap[title])) {
      return null;
    }
    final base = title.substring(prefix.length);
    return identityByTitle[base] != null &&
            sourceByTitle[base] == sourceByTitle[title] &&
            eraMap[base] == eraMap[title]
        ? base
        : null;
  }

  /// דורות שבהם הסדר בתוך הדור הוא לפי שנת הפטירה (issue #8012). בתורה
  /// שבכתב ובחז"ל הסדר נשאר כמו שהיה.
  static const _erasByDeathYear = {
    CommentaryEra.geonim,
    CommentaryEra.rishonim,
    CommentaryEra.acharonim,
    CommentaryEra.modern,
  };

  /// משווה לפי SOURCE ומהימנותו -> דור -> שנת פטירה -> שם ספר -> מיקום קטע.
  /// ספר "הערות על XX" מעוגן לדור ולשם של XX, ומוצב מיד אחריו.
  static int _compareLinksByEra(
    Link a,
    Link b,
    Map<String, String> titlesByPath,
    Map<String, CommentaryEra> eraMap,
    Map<String, String?> baseByTitle,
    Map<String, int> yearByTitle,
  ) {
    final baseA = LinkTypes.normalize(a.connectionType) == LinkTypes.source;
    final baseB = LinkTypes.normalize(b.connectionType) == LinkTypes.source;
    if (baseA != baseB) return baseA ? -1 : 1;
    if (baseA && a.baseProvenance != b.baseProvenance) {
      return b.baseProvenance.compareTo(a.baseProvenance);
    }

    final titleA = titlesByPath[a.path2]!;
    final titleB = titlesByPath[b.path2]!;
    final anchorA = baseByTitle[titleA] ?? titleA;
    final anchorB = baseByTitle[titleB] ?? titleB;
    final eraA = eraMap[anchorA] ?? CommentaryEra.other;
    final eraB = eraMap[anchorB] ?? CommentaryEra.other;

    if (eraA.order != eraB.order) {
      return eraA.order.compareTo(eraB.order);
    }

    // באותו דור - לפי שנת הפטירה של העוגן, וספר בלי שנה אחריהם
    if (_erasByDeathYear.contains(eraA)) {
      final yearA = yearByTitle[anchorA];
      final yearB = yearByTitle[anchorB];
      if (yearA != yearB) {
        if (yearA == null) return 1;
        if (yearB == null) return -1;
        return yearA.compareTo(yearB);
      }
    }

    // אותה שנה, או בלי שנה - מיון אלפביתי לפי שם העוגן
    final anchorCompare = anchorA.compareTo(anchorB);
    if (anchorCompare != 0) return anchorCompare;

    // באותו עוגן - הבסיס לפני ההערות עליו
    final noteA = baseByTitle[titleA] != null ? 1 : 0;
    final noteB = baseByTitle[titleB] != null ? 1 : 0;
    if (noteA != noteB) return noteA.compareTo(noteB);

    // שני ספרי הערות שונים על אותו בסיס - לפי שמם
    final titleCompare = titleA.compareTo(titleB);
    if (titleCompare != 0) return titleCompare;

    // באותו ספר - שמירת סדר הקטעים
    return a.index2.compareTo(b.index2);
  }

  /// מקבץ וממיין קישורים בפעולה אחת
  ///
  /// [links] - רשימת הקישורים
  ///
  /// מחזיר קבוצות ממוינות לפי דור
  /// הדורות חייבים להיטען מראש; מטמון קר נופל למיון אלפביתי כדי לא לחסום UI.
  static Future<List<LinkGroup>> groupAndSortLinks(List<Link> links) async {
    final groups = await groupConsecutiveLinksAsync(links);
    return sortGroupsByEraSync(groups);
  }
}
