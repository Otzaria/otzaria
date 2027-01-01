import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';

/// מנהל את תת-התפריט "מפרשים נוספים על …" בתפריט ההקשר של ספרי מפרש.
///
/// כשלומדים בתוך ספר מפרש (למשל רשב"א על ברכות), הקישור ההפוך (SOURCE) של כל
/// שורה כבר נותן את שורת המקור בגמרא; מכאן נאספים שאר המפרשים על אותו קטע.
/// הטעינה אסינכרונית ומתבצעת עם מטמון לפי יעד המקור, ותת-התפריט מתרענן
/// דרך [childrenRefreshStream] כשהנתונים מגיעים. instance אחד לכל מסך טקסט.
class SiblingCommentariesController {
  /// טוען את "המפרשים הנוספים" עבור קישור מקור (SOURCE) נתון.
  final Future<List<Link>> Function(Link sourceLink) loadSiblings;

  SiblingCommentariesController({required this.loadSiblings});

  // null = בטעינה; רשימה ריקה = אין מפרשים נוספים.
  final Map<String, List<Link>?> _cache = {};
  final StreamController<void> _refresh = StreamController<void>.broadcast();

  // עולה בכל [clear]. טעינה שהתחילה לפני ניקוי לא תכתוב את תוצאותיה למטמון
  // שכבר שייך לספר אחר.
  int _generation = 0;

  /// מנקה את המטמון (למשל בעת החלפת ספר באותו מסך).
  void clear() {
    _generation++;
    _cache.clear();
  }

  void dispose() => _refresh.close();

  /// מאתר את קישור ה-SOURCE הווירטואלי של השורה (הקפיצה מפרש→מקור). מוחזר null
  /// כשהשורה אינה בספר מפרש — ואז אין להציג את הפריט כלל.
  /// נבחר קישור ה-SOURCE בעל ה-[Link.baseProvenance] הגבוה. מקור מחוץ לבסיס
  /// המוצהר נשאר זמין כשאין מועמד אחר, כי הצהרות הבסיס חלקיות.
  /// [lastLineIndex] (כולל) — טווח של כותרת: לשורת הכותרת עצמה אין מקור, ולכן
  /// נבחר המקור של השורה הראשונה בטווח שיש לה מקור.
  Link? sourceLinkForLine(
    Map<int, List<Link>> linksByLine,
    int lineIndex, {
    List<Link>? queriedLinks,
    int? lastLineIndex,
  }) {
    if (lastLineIndex == null) {
      return _preferredSource(
        queriedLinks,
        _preferredSource(linksByLine[lineIndex]),
      );
    }
    final sourcesByLine = <int, List<Link>>{};
    for (final link in queriedLinks ?? const <Link>[]) {
      if (LinkTypes.isVirtualSource(link.connectionType) &&
          link.overlapsSourceLines(lineIndex, lastLineIndex)) {
        final firstLine = math.max(link.index1, lineIndex);
        (sourcesByLine[firstLine] ??= []).add(link);
      }
    }
    for (var line = lineIndex; line <= lastLineIndex; line++) {
      final source = _preferredSource(
        sourcesByLine[line],
        _preferredSource(linksByLine[line]),
      );
      if (source != null) return source;
    }
    return null;
  }

  Link? _preferredSource(List<Link>? links, [Link? best]) {
    if (links == null) return best;
    for (final link in links) {
      if (!LinkTypes.isVirtualSource(link.connectionType)) continue;
      if (best == null || _sourcePriority(link) > _sourcePriority(best)) {
        best = link;
      }
    }
    return best;
  }

  int _sourcePriority(Link link) =>
      link.declaredBase == false ? -1 : link.baseProvenance;

  /// פעולות המקור והמפרשים הנוספים חולקות מקור אחד, גם כשהוא מתקבל אחרי הפתיחה.
  /// [onSourceResolved] מעדכן את תת-התפריט „קישורים” בזהות המקור שנבחר.
  /// [reportActionForLink] — "דווח על יעד הקישור" בהצצות (#8494). הוא מקבל
  /// את הקישור ואת המקור שהמפרשים הנוספים יוצאים ממנו; לפריט "מעבר למקור"
  /// המקור הוא null, כי הקישור יוצא מהספר הפתוח עצמו.
  List<AppContextMenuEntry> buildSourceEntries({
    required Map<int, List<Link>> linksByLine,
    required int lineIndex,
    int? lastLineIndex,
    List<Link>? queriedLinks,
    Future<List<Link>?>? pendingLinks,
    required void Function(Link link) onNavigate,
    void Function(Link sourceLink, List<String> commentators)? onOpenAll,
    TextDisplayProfile? displayProfile,
    double? maxFontSize,
    void Function(Link link)? onSourceResolved,
    VoidCallback? Function(Link link, Link? sourceLink)? reportActionForLink,
  }) {
    AppContextMenuEntry directEntry(Link link) {
      onSourceResolved?.call(link);
      return buildLinkContextMenuEntry(
        link: link,
        labelPrefix: 'מעבר למקור: ',
        icon: FluentIcons.book_open_24_regular,
        displayProfile: displayProfile,
        maxFontSize: maxFontSize,
        onTap: () => onNavigate(link),
        onReportTarget: reportActionForLink?.call(link, null),
      );
    }

    AppContextMenuEntry siblingsEntry(Link link) => buildEntry(
      sourceLink: link,
      onNavigate: onNavigate,
      onOpenAll: onOpenAll,
      removeNikud: displayProfile?.removeNikud,
      removePunctuation: displayProfile?.removePunctuation,
      maxFontSize: maxFontSize,
      reportActionForLink: reportActionForLink == null
          ? null
          : (sibling) => reportActionForLink(sibling, link),
    )!;

    Link? findSource(List<Link>? links) => sourceLinkForLine(
      linksByLine,
      lineIndex,
      queriedLinks: links,
      lastLineIndex: lastLineIndex,
    );
    final sourceLink = lastLineIndex != null && pendingLinks != null
        ? null
        : findSource(queriedLinks);
    if (pendingLinks != null && (lastLineIndex != null || sourceLink == null)) {
      final generation = _generation;
      final entries = pendingLinks.then((links) {
        if (generation != _generation || _refresh.isClosed) return (null, null);
        final link = findSource(links ?? queriedLinks);
        if (link == null) return (null, null);
        return (
          directEntry(link),
          lastLineIndex == null ? null : siblingsEntry(link),
        );
      });
      return [
        _deferredSourceEntry(entries.then((entries) => entries.$1)),
        if (lastLineIndex != null)
          _deferredSourceEntry(entries.then((entries) => entries.$2)),
      ];
    }
    return sourceLink == null
        ? const []
        : [directEntry(sourceLink), siblingsEntry(sourceLink)];
  }

  AppContextMenuEntry _deferredSourceEntry(
    Future<AppContextMenuEntry?> entry,
  ) => AppContextMenuEntry(label: null, enabled: false, deferredEntry: entry);

  /// בונה את פריט התפריט "מפרשים נוספים על <כתובת המקור>", או null כשאין מקור
  /// (השורה אינה בספר מפרש).
  /// [removeNikud]/[removePunctuation] — מסלול תאימות; העדיפו [displayProfile].
  /// [onOpenAll] מקבל את המקור ואת שמות כל המפרשים ברשימה (issue #4993).
  /// [reportActionForLink] — "דווח על יעד הקישור" בהצצת כל מפרש (#8494).
  AppContextMenuEntry? buildEntry({
    required Link? sourceLink,
    required void Function(Link link) onNavigate,
    void Function(Link sourceLink, List<String> commentators)? onOpenAll,
    TextDisplayProfile? displayProfile,
    bool? removeNikud,
    bool? removePunctuation,
    double? maxFontSize,
    VoidCallback? Function(Link link)? reportActionForLink,
  }) {
    if (sourceLink == null) return null;
    // הכתובת המלאה (displayReference) מחושבת מה-TOC של המקור ולכן תואמת את
    // פורמט הכותרת ("ב."), בעוד fallbackDisplayReference מציג את ה-heRef הגולמי
    // ("ב א"). ה-fallback משמש עד שהחישוב האסינכרוני מסתיים.
    final fallback = sourceLink.fallbackDisplayReference;
    final generation = _generation;
    return AppContextMenuEntry(
      label: 'מפרשים נוספים על $fallback',
      labelWidget: FutureBuilder<String>(
        future: sourceLink.displayReference,
        builder: (context, snapshot) => Text(
          'מפרשים נוספים על ${snapshot.data ?? fallback}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      icon: OtzariaIcons.book_24_regular,
      childrenBuilder: () => generation != _generation || _refresh.isClosed
          ? const []
          : _buildChildren(
              sourceLink,
              onNavigate,
              onOpenAll,
              displayProfile: displayProfile,
              removeNikud: removeNikud,
              removePunctuation: removePunctuation,
              maxFontSize: maxFontSize,
              reportActionForLink: reportActionForLink,
            ),
      childrenRefreshStream: _refresh.stream,
    );
  }

  List<AppContextMenuEntry> _buildChildren(
    Link sourceLink,
    void Function(Link link) onNavigate,
    void Function(Link sourceLink, List<String> commentators)? onOpenAll, {
    TextDisplayProfile? displayProfile,
    bool? removeNikud,
    bool? removePunctuation,
    double? maxFontSize,
    VoidCallback? Function(Link link)? reportActionForLink,
  }) {
    final key = sourceLink.contentIdentityKey;
    if (!_cache.containsKey(key)) {
      _cache[key] = null; // מסמן "בטעינה" ומונע טעינה כפולה
      unawaited(_load(key, sourceLink));
    }
    final cached = _cache[key];
    if (cached == null) {
      return const [
        AppContextMenuEntry(label: 'טוען מפרשים…', enabled: false),
      ];
    }
    if (cached.isEmpty) {
      return const [
        AppContextMenuEntry(label: 'אין מפרשים נוספים', enabled: false),
      ];
    }
    // הרשימה כבר ממוינת לפי דורות; מוסיפים פס מבדיל בכל מעבר דור.
    final entries = <AppContextMenuEntry>[
      if (onOpenAll != null) ...[
        AppContextMenuEntry(
          label: 'הצג את כל המפרשים',
          onTap: () => onOpenAll(sourceLink, [
            ...{for (final link in cached) utils.getTitleFromPath(link.path2)},
          ]),
        ),
        const AppContextMenuEntry.divider(),
      ],
    ];
    CommentaryEra? lastEra;
    for (final link in cached) {
      final era = CommentaryService.getCachedBookEra(
        utils.getTitleFromPath(link.path2),
        source: link.targetSource,
      );
      if (lastEra != null && era != lastEra) {
        entries.add(const AppContextMenuEntry.divider());
      }
      lastEra = era;
      entries.add(
        buildLinkContextMenuEntry(
          link: link,
          displayProfile: displayProfile,
          removeNikud: removeNikud,
          removePunctuation: removePunctuation,
          maxFontSize: maxFontSize,
          onTap: () => onNavigate(link),
          onReportTarget: switch (TextBookRepository.siblingDatabaseLink(
            link,
          )) {
            final databaseLink? => reportActionForLink?.call(databaseLink),
            null => null,
          },
        ),
      );
    }
    return entries;
  }

  Future<void> _load(String key, Link sourceLink) async {
    final generation = _generation;
    List<Link> result;
    try {
      result = await loadSiblings(sourceLink);
    } catch (_) {
      result = const [];
    }
    // clear() קרה בזמן הטעינה (מעבר ספר) — התוצאה שייכת לספר הישן, מוזנחת.
    if (generation != _generation || _refresh.isClosed) return;
    _cache[key] = result;
    _refresh.add(null);
  }
}
