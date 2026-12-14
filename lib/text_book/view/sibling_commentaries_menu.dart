import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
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
/// הטעינה אסינכרונית ולכן מתבצעת בעצלתיים עם מטמון לפי שורה, ותת-התפריט מתרענן
/// דרך [childrenRefreshStream] כשהנתונים מגיעים. instance אחד לכל מסך טקסט.
class SiblingCommentariesController {
  /// טוען את "המפרשים הנוספים" עבור קישור מקור (SOURCE) נתון.
  final Future<List<Link>> Function(Link sourceLink) loadSiblings;

  SiblingCommentariesController({required this.loadSiblings});

  // null = בטעינה; רשימה ריקה = אין מפרשים נוספים.
  final Map<int, List<Link>?> _cache = {};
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
  /// נבחר המקור של השורה הראשונה בטווח שיש לה מקור (issue #7280).
  Link? sourceLinkForLine(
    Map<int, List<Link>> linksByLine,
    int lineIndex, {
    List<Link>? queriedLinks,
    int? lastLineIndex,
  }) {
    // רק קישורי המקור, פעם אחת: בקטע ארוך בלי מקור הסריקה נשארת לינארית.
    final sources = queriedLinks
        ?.where((link) => LinkTypes.isVirtualSource(link.connectionType))
        .toList();
    for (var line = lineIndex; line <= (lastLineIndex ?? lineIndex); line++) {
      final source = _preferredSource(
        sources?.where((link) => math.max(link.index1, lineIndex) == line),
        _preferredSource(linksByLine[line]),
      );
      if (source != null) return source;
    }
    return null;
  }

  Link? _preferredSource(Iterable<Link>? links, [Link? best]) {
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

  /// מעבר ישיר למקור, עם ריחוף. כשהשורה בטעינה הפריט מופיע עם קבלת המקור.
  /// [onSourceResolved] משתף עם יתר התפריט את זהות המקור של הפריט שנוצר,
  /// גם כשהמקור הגיע אחרי פתיחת התפריט. בקשה שהתיישנה אינה מפעילה אותו.
  /// [pendingLines] — שורות הטווח (1-based, כולל) שהבקשה הממתינה מכסה.
  AppContextMenuEntry? buildSourceEntry({
    required Link? sourceLink,
    required void Function(Link link) onNavigate,
    Future<List<Link>?>? pendingLinks,
    ({int first, int last})? pendingLines,
    TextDisplayProfile? displayProfile,
    double? maxFontSize,
    void Function(Link link)? onSourceResolved,
  }) {
    AppContextMenuEntry entryFor(Link link) {
      onSourceResolved?.call(link);
      return buildLinkContextMenuEntry(
        link: link,
        labelPrefix: 'מעבר למקור: ',
        icon: FluentIcons.book_open_24_regular,
        displayProfile: displayProfile,
        maxFontSize: maxFontSize,
        onTap: () => onNavigate(link),
      );
    }

    if (sourceLink != null) return entryFor(sourceLink);
    if (pendingLinks == null) return null;
    final generation = _generation;
    return AppContextMenuEntry(
      label: null,
      enabled: false,
      deferredEntry: pendingLinks.then((links) {
        if (generation != _generation || _refresh.isClosed) return null;
        final link = pendingLines == null
            ? _preferredSource(links)
            : sourceLinkForLine(
                const {},
                pendingLines.first,
                queriedLinks: links,
                lastLineIndex: pendingLines.last,
              );
        return link == null ? null : entryFor(link);
      }),
    );
  }

  /// בונה את פריט התפריט "מפרשים נוספים על <כתובת המקור>", או null כשאין מקור
  /// (השורה אינה בספר מפרש).
  /// [removeNikud]/[removePunctuation] — מסלול תאימות; העדיפו [displayProfile].
  /// [onOpenAll] מקבל את המקור ואת שמות כל המפרשים ברשימה (issue #4993).
  AppContextMenuEntry? buildEntry({
    required int lineIndex,
    required Link? sourceLink,
    required void Function(Link link) onNavigate,
    void Function(Link sourceLink, List<String> commentators)? onOpenAll,
    TextDisplayProfile? displayProfile,
    bool? removeNikud,
    bool? removePunctuation,
    double? maxFontSize,
  }) {
    if (sourceLink == null) return null;
    // הכתובת המלאה (displayReference) מחושבת מה-TOC של המקור ולכן תואמת את
    // פורמט הכותרת ("ב."), בעוד fallbackDisplayReference מציג את ה-heRef הגולמי
    // ("ב א"). ה-fallback משמש עד שהחישוב האסינכרוני מסתיים.
    final fallback = sourceLink.fallbackDisplayReference;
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
      childrenBuilder: () => _buildChildren(
        lineIndex,
        sourceLink,
        onNavigate,
        onOpenAll,
        displayProfile: displayProfile,
        removeNikud: removeNikud,
        removePunctuation: removePunctuation,
        maxFontSize: maxFontSize,
      ),
      childrenRefreshStream: _refresh.stream,
    );
  }

  List<AppContextMenuEntry> _buildChildren(
    int lineIndex,
    Link sourceLink,
    void Function(Link link) onNavigate,
    void Function(Link sourceLink, List<String> commentators)? onOpenAll, {
    TextDisplayProfile? displayProfile,
    bool? removeNikud,
    bool? removePunctuation,
    double? maxFontSize,
  }) {
    if (!_cache.containsKey(lineIndex)) {
      _cache[lineIndex] = null; // מסמן "בטעינה" ומונע טעינה כפולה
      unawaited(_load(lineIndex, sourceLink));
    }
    final cached = _cache[lineIndex];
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
        ),
      );
    }
    return entries;
  }

  Future<void> _load(int lineIndex, Link sourceLink) async {
    final generation = _generation;
    List<Link> result;
    try {
      result = await loadSiblings(sourceLink);
    } catch (_) {
      result = const [];
    }
    // clear() קרה בזמן הטעינה (מעבר ספר) — התוצאה שייכת לספר הישן, מוזנחת.
    if (generation != _generation) return;
    _cache[lineIndex] = result;
    if (!_refresh.isClosed) _refresh.add(null);
  }
}
