import 'dart:async';

import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/text_book/utils/book_note_report.dart';
import 'package:otzaria/text_book/utils/link_target_report.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/text_book/utils/link_preview_utils.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';
import 'package:otzaria/text_book/utils/numbered_note_markers.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// קישורים פנימיים בקטע בחלונית, שספרו שונה מספר הבסיס.
/// נטענים דרך [TargetLineLinksService], כמו בתפריט ההקשר.
mixin PanelAnchorLinksMixin<T extends StatefulWidget> on State<T> {
  StreamSubscription<void>? _anchorSubscription;

  /// הקישורים המעוגנים בשורה המוצגת, בסדר יציב. ה-href של כל סימון נושא את
  /// המיקום ברשימה הזו, ולכן [anchorLinkFromUrl] חייב לקרוא את אותה רשימה.
  List<Link> _anchorLinks = const [];
  List<Link> _noteLinks = const [];

  /// הערות השוליים מהמסד של ספר הקטע (`line_note`) — במסד חדש הן מחליפות
  /// את קישורי FOOTNOTES של "הערות על ...", למשל בחברותא.
  BookNotes _targetNotes = BookNotes.empty;

  /// עוגני הקטע נמדדים על השורה המלאה, עם גופי ההערות: עד שההערות נטענו
  /// אין להם מקום בטקסט, וכשהטעינה נכשלה ([targetNotesError]) — לא יהיה.
  bool _targetNotesLoaded = false;
  Object? _targetNotesError;

  /// כשל בטעינת הערות ספר הקטע; העוגנים שלו אינם מוצבים.
  Object? get targetNotesError => _targetNotesError;
  DivineNameSpans _targetNames = DivineNameSpans.empty;
  List<LinkContentLine>? _targetLines;
  int _anchorHoverGeneration = 0;

  /// הקישור שהקטע שלו מוצג — [Link.path2]/[Link.index2] הם הספר והשורה.
  Link get anchorSourceLink;

  /// כיבוי לפי פרופיל התצוגה של הכרטיסייה.
  bool get anchorLinksEnabled;

  /// גודל הגופן של דיאלוג "דווח על יעד הקישור".
  double get reportFontSize;

  /// האם הקטע מדגיש את הציטוט המקושר ([Link.linkedAnchorStart]); אז גם בהערה.
  bool get highlightsLinkedAnchor => false;

  /// גם סמני-האות של מפרש-על (שער הציון במשנה ברורה), ולא רק ציטוטי
  /// הלינקר — כמו בצורת הדף, לפי "ציוני המפרשים" במפרשים.
  bool get showsCommentatorAnchors => false;

  bool get hasPanelLinks =>
      _anchorLinks.isNotEmpty || _noteLinks.isNotEmpty || _hasStoredNotes;

  bool get _isSingleLine =>
      (anchorSourceLink.index2End ?? anchorSourceLink.index2) <=
      anchorSourceLink.index2;

  bool get _hasStoredNotes {
    for (
      var i = anchorSourceLink.index2 - 1;
      i < (anchorSourceLink.index2End ?? anchorSourceLink.index2);
      i++
    ) {
      if (_targetNotes.notesAt(i).isNotEmpty) return true;
    }
    return false;
  }

  void startAnchorLinks() {
    _anchorSubscription = TargetLineLinksService.instance.refreshStream.listen(
      (_) => _syncAnchorLinks(),
    );
    _requestAnchorLinks();
  }

  void restartAnchorLinks() {
    _cancelAnchorHoverTimer();
    _anchorLinks = const [];
    _noteLinks = const [];
    _targetNotes = BookNotes.empty;
    _targetNotesLoaded = false;
    _targetNotesError = null;
    _targetNames = DivineNameSpans.empty;
    _targetLines = null;
    _requestAnchorLinks();
  }

  void stopAnchorLinks() {
    _anchorSubscription?.cancel();
    _anchorSubscription = null;
    _cancelAnchorHoverTimer();
  }

  Timer? _anchorHoverTimer;

  bool isPanelBookNotePreviewUrl(String url) =>
      url.startsWith('otzaria://book-note') ||
      url.startsWith('otzaria://note-marker');

  /// במגע, הקשה על סמן הערת שוליים פותחת את החלונית מיד.
  void handleBookNoteTouchPreview(
    String url,
    Offset globalPosition, {
    TextDisplayProfile? displayProfile,
  }) => handleAnchorPreview(
    url,
    globalPosition,
    onOpen: openPanelAnchor,
    displayProfile: displayProfile,
    hoverMode: false,
  );

  // Flutter קורא ל-onExit של ספאן גם אחרי שהחלונית הוסרה מהעץ, וכבר אין context.
  AppWindowKeys? _anchorHoverWindow;

  void _cancelAnchorHoverTimer() {
    _anchorHoverTimer?.cancel();
    _anchorHoverGeneration++;
  }

  /// תצוגה מקדימה. בריחוף מחכים מעט לפני הפתיחה כדי למנוע הבהוב.
  /// [personalNotes] — ההערות האישיות של הקטע, לסימון הערה אישית בו.
  void handleAnchorPreview(
    String url,
    Offset globalPosition, {
    required void Function(Link link) onOpen,
    TextDisplayProfile? displayProfile,
    bool hoverMode = true,
    Iterable<PersonalNote> personalNotes = const [],
  }) {
    _anchorHoverWindow = AppWindowKeys.of(context);
    LinkPreviewOverlay.cancelScheduledHide(_anchorHoverWindow);
    _cancelAnchorHoverTimer();
    final generation = _anchorHoverGeneration;
    if (url.startsWith('otzaria://note?')) {
      final notes = personalNotesForPreview(url, personalNotes);
      if (notes.isEmpty) return;
      // כמו בספר עצמו: אותה חלונית שמציגה את ההערות של הסימון.
      _anchorHoverTimer = Timer(AppTokens.hoverPreviewDelay, () {
        if (!mounted || generation != _anchorHoverGeneration) return;
        LinkPreviewOverlay.showContent(
          context,
          globalPosition: globalPosition,
          hoverMode: hoverMode,
          contentScrolls: true,
          contentBuilder: (_) =>
              PersonalNotesListView(notes: notes, maxHeight: 220),
        );
      });
      return;
    }
    final isNoteMarker = url.startsWith('otzaria://note-marker');
    final isBookNote = url.startsWith('otzaria://book-note');
    final anchorLink = isNoteMarker || isBookNote
        ? null
        : anchorLinkFromUrl(url);
    if (!isNoteMarker && !isBookNote && anchorLink == null) return;
    if (anchorLink != null) prefetchLinkPreview(anchorLink);
    final delay = hoverMode ? AppTokens.hoverPreviewDelay : Duration.zero;
    _anchorHoverTimer = Timer(delay, () async {
      final line = isNoteMarker ? noteMarkerLineFromUrl(url) : null;
      final link =
          anchorLink ??
          (line == null
              ? null
              : await numberedNoteLinkFromUrl(url, [
                  for (final candidate in _noteLinks)
                    if (candidate.index1 == line + 1) candidate,
                ]));
      if (!mounted || generation != _anchorHoverGeneration) return;
      if (link == null) {
        _showBookNotePreview(
          url,
          globalPosition,
          displayProfile,
          hoverMode: hoverMode,
        );
        return;
      }
      LinkPreviewOverlay.show(
        context,
        link: link,
        globalPosition: globalPosition,
        hoverMode: hoverMode,
        displayProfile: displayProfile,
        onOpen: () {
          LinkPreviewOverlay.dismiss(window: _anchorHoverWindow);
          onOpen(link);
        },
        onReportTarget: ContextMenuUtils.linkTargetReportAction(
          context: context,
          linkContext: anchorReportContext(link),
          fontSize: reportFontSize,
        ),
      );
    });
  }

  /// מקור הקישור הוא ספר הקטע ([anchorSourceLink]) — לא הספר הפתוח.
  LinkTargetReportContext? anchorReportContext(Link link) =>
      link.index1 < 1 || link.index2 < 1
      ? null
      : LinkTargetReportContext(
          sourceBook: ContextMenuUtils.bookNoteReportBookForLink(
            anchorSourceLink,
          ),
          link: link,
        );

  void _showBookNotePreview(
    String url,
    Offset globalPosition,
    TextDisplayProfile? displayProfile, {
    required bool hoverMode,
  }) {
    final lineIndex = int.tryParse(
      Uri.tryParse(url)?.queryParameters['line'] ?? '',
    );
    if (lineIndex == null ||
        lineIndex < anchorSourceLink.index2 - 1 ||
        lineIndex >= (anchorSourceLink.index2End ?? anchorSourceLink.index2)) {
      return;
    }
    final lineNotes = _targetNotes.notesAt(lineIndex);
    if (lineNotes.isEmpty) return;
    final String? note;
    var reportUrl = url;
    if (url.startsWith('otzaria://book-note')) {
      note = inlineNoteFromPreviewUrl(
        const [],
        url,
        dbNotes: _targetNotes,
        decorateBody: _noteBodyWithAnchors,
      );
    } else {
      final match = numberedBookNoteFromUrl(url, lineNotes);
      if (match != null) {
        reportUrl =
            'otzaria://book-note?line=$lineIndex&note=${lineNotes.indexOf(match)}';
      }
      note = match == null
          ? null
          : BookNotes.toInlineHtml(
              match,
              body: _noteBodyWithAnchors(
                lineIndex,
                lineNotes.indexOf(match),
                bookNoteBodyWithDivineNames(_targetNotes, lineIndex, match),
              ),
            );
    }
    if (note == null) return;
    final bookNotes = _targetNotes;
    final link = anchorSourceLink;
    late final reportTarget = bookNotePreviewReportTarget(
      const [],
      reportUrl,
      bookNotes: bookNotes,
    );
    late final reportBook = ContextMenuUtils.bookNoteReportBookForLink(link);
    LinkPreviewOverlay.showContent(
      context,
      globalPosition: globalPosition,
      hoverMode: hoverMode,
      deferredSelectionAction: ContextMenuUtils.bookNotePreviewReportAction(
        book: reportBook,
        target: () => reportTarget,
      ),
      contentScrolls: true,
      contentBuilder: (_) => InlineBookNotePreviewContent(
        content: note!,
        displayProfile: displayProfile,
        onAnchorTap: _openNoteAnchor,
      ),
    );
  }

  /// גוף ההערה [note] (מיקום ב-`notesAt`) של שורה [lineIndex] בקטע, עם חלקי
  /// הציטוטים שבו — ה-href מפנה לאותה רשימה כמו בשורה.
  String _noteBodyWithAnchors(int lineIndex, int note, String body) {
    return _decorateLineAnchors(body, lineIndex, note: note);
  }

  String _decorateLineAnchors(String body, int lineIndex, {int? note}) {
    String decorate(String html) {
      if (note == null) {
        html = injectDivineNameMarkers(html, _targetNames, lineIndex);
      }
      final linked = lineIndex == anchorSourceLink.index2 - 1
          ? linkedAnchorSpan(note: note)
          : null;
      if (linked == null) return html;
      return wrapVisibleRange(
        html: html,
        start: linked.start,
        end: linked.end!,
        openTag: '<span class="link-anchor-range">',
        closeTag: '</span>',
      );
    }

    final anchors = _anchorsAt(lineIndex);
    if (!anchorLinksEnabled || !_targetNotesLoaded || anchors.isEmpty) {
      return decorate(body);
    }
    return injectLinkAnchorMarkers(
      rawLine: body,
      anchorLinks: anchors,
      styleIndexByCommentator: anchorStyleIndexByCommentator(anchors),
      lineIndex: lineIndex,
      rangesOnly: !showsCommentatorAnchors,
      notes: _targetNotes.notesAt(lineIndex),
      note: note,
      decorateBeforePointMarkers: decorate,
      splitRangesAtPointMarkers: showsCommentatorAnchors,
    );
  }

  void _openNoteAnchor(String url) {
    final link = anchorLinkFromUrl(url);
    if (link == null) return;
    LinkPreviewOverlay.dismiss(window: _anchorHoverWindow);
    openPanelAnchor(link);
  }

  /// ניווט מציטוט בקטע — כמו לחיצה עליו בטקסט עצמו.
  void openPanelAnchor(Link link);

  /// הציטוט המקושר ([Link.linkedAnchorStart]) בשורה הראשונה של הקטע: חלקו
  /// בטקסט השמור ([note] null) או בגוף ההערה [note]; null עד שההערות נטענו
  /// או כשאין לו חלק שם.
  LinkAnchorSpan? linkedAnchorSpan({int? note}) {
    if (!highlightsLinkedAnchor) return null;
    final start = anchorSourceLink.linkedAnchorStart;
    final end = anchorSourceLink.linkedAnchorEnd;
    if (start == null || end == null || end <= start) return null;
    if (!_targetNotesLoaded) return null;
    final spans = projectAnchorSpans(
      [LinkAnchorSpan(start: start, end: end)],
      _targetNotes.notesAt(anchorSourceLink.index2 - 1),
      note: note,
    );
    return spans.isEmpty ? null : spans.single;
  }

  void handleAnchorHoverExit(String url) {
    _cancelAnchorHoverTimer();
    LinkPreviewOverlay.scheduleHide(
      mounted ? AppWindowKeys.of(context) : _anchorHoverWindow,
    );
  }

  /// לחיצה על הציטוט מנווטת — ריחוף ממתין היה פותח חלונית אחרי הניווט.
  void cancelAnchorHover() {
    _cancelAnchorHoverTimer();
    LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
  }

  void _requestAnchorLinks() {
    _loadTargetNotes();
    if (!anchorLinksEnabled) return;
    TargetLineLinksService.instance.prefetch(anchorSourceLink);
    _syncAnchorLinks();
  }

  Future<void> _loadTargetNotes() async {
    final link = anchorSourceLink;
    // בלי ספר אין הערות: העוגנים (אם יש) נמדדים על השורה עצמה.
    if (link.path2.isEmpty) {
      _targetNotesLoaded = true;
      return;
    }
    final title = utils.getTitleFromPath(link.path2);
    final BookNotes notes;
    try {
      notes = await BookNotesRepository.instance.notesFor(
        title,
        categoryId: link.targetCategoryId,
        source: link.targetSource,
        fileType: link.targetFileType,
      );
    } catch (error, stack) {
      if (!mounted || !identical(anchorSourceLink, link)) return;
      setState(() => _targetNotesError = error);
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'otzaria',
          context: ErrorDescription(
            'while loading the footnotes of "$title"; its link anchors are not shown',
          ),
        ),
      );
      return;
    }
    if (!mounted || !identical(anchorSourceLink, link)) return;
    setState(() {
      _targetNotes = notes;
      _targetNotesLoaded = true;
    });
    final names = await DivineNamesRepository.instance.spansFor(
      title,
      categoryId: link.targetCategoryId,
      source: link.targetSource,
      fileType: link.targetFileType,
    );
    final lines = _isSingleLine ? null : await link.contentLines;
    if (!mounted || !identical(anchorSourceLink, link)) return;
    setState(() {
      _targetNames = names;
      _targetLines = lines;
    });
  }

  void _syncAnchorLinks() {
    if (!mounted || !anchorLinksEnabled) return;
    final cached =
        TargetLineLinksService.instance.cached(anchorSourceLink) ??
        TargetLineLinks.empty;
    final line = anchorSourceLink.index2;
    final next = [
      for (final link in cached.anchored)
        if (link.index1 >= line &&
            link.index1 <= (anchorSourceLink.index2End ?? line) &&
            (showsCommentatorAnchors || _hasRangeSpan(link)))
          link,
    ];
    final nextNotes = numberedNoteLinks([
      for (final link in cached.commentaries)
        if (link.index1 >= line &&
            link.index1 <= (anchorSourceLink.index2End ?? line))
          link,
    ]);
    // הזרם משותף לכל הפריטים; בלי ההשוואה כל טעינה של פריט אחד הייתה בונה
    // מחדש את כולם.
    if (_sameLinks(next, _anchorLinks) && _sameLinks(nextNotes, _noteLinks)) {
      return;
    }
    setState(() {
      _anchorLinks = next;
      _noteLinks = nextNotes;
    });
  }

  static bool _hasRangeSpan(Link link) {
    if (link.anchorSpans.isNotEmpty) {
      return link.anchorSpans.any((span) => (span.end ?? -1) > span.start);
    }
    final end = link.anchorEnd;
    return end != null && end > (link.anchorStart ?? 0);
  }

  static bool _sameLinks(List<Link> a, List<Link> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  /// מזריק את הסימון לשורה הגולמית — חייב לרוץ *לפני* כל עיבוד שמוסיף תוכן
  /// גלוי (סימוני הערות), כי אופסטי העוגן נמדדים על הטקסט כפי שנשמר.
  String injectAnchorLinks(
    String rawLine, {
    String Function(String marked, String source, int lineIndex)? decorateLine,
  }) {
    String renderLine(String source, int lineIndex) {
      final marked = _injectLineLinks(source, lineIndex);
      return decorateLine?.call(marked, source, lineIndex) ?? marked;
    }

    final lines = _targetLines;
    if (lines == null) {
      return _isSingleLine
          ? renderLine(rawLine, anchorSourceLink.index2 - 1)
          : rawLine;
    }
    return [for (final line in lines) renderLine(line.content, line.lineIndex)]
        .join('<br>');
  }

  List<Link> _anchorsAt(int lineIndex) => [
    for (final link in _anchorLinks)
      if (link.index1 == lineIndex + 1) link,
  ];

  String _injectLineLinks(String rawLine, int lineIndex) {
    final marked = _decorateLineAnchors(rawLine, lineIndex);
    final lineNotes = _targetNotes.notesAt(lineIndex);
    var result = marked;
    if (anchorLinksEnabled) {
      if (lineNotes.isNotEmpty) {
        result = addInlineNotePreviewLinks(
          result,
          lineIndex: lineIndex,
          dbNotes: _targetNotes,
        );
      }
      if (_noteLinks.any((link) => link.index1 == lineIndex + 1) ||
          lineNotes.any((note) => note.marker == null)) {
        result = addNumberedNoteMarkerLinks(result, lineIndex: lineIndex);
      }
    }
    final link = anchorSourceLink;
    return link.targetSource.isOfficial &&
            link.targetBookId != null &&
            utils.getTitleFromPath(link.path2) == chavrutaBerakhotTitle
        ? markChavrutaPlainNoteMarkers(
            result,
            sourceLine: rawLine,
            notes: lineNotes,
          )
        : result;
  }

  /// פענוח `otzaria://anchor?ref=<line>_<i>` לקישור שממנו נוצר הסימון.
  Link? anchorLinkFromUrl(String url) {
    final ref = Uri.tryParse(url)?.queryParameters['ref'];
    final parts = ref?.split('_');
    if (parts == null || parts.length != 2) return null;
    final lineIndex = int.tryParse(parts[0]);
    final index = int.tryParse(parts[1]);
    if (lineIndex == null || index == null || index < 0) return null;
    final anchors = _anchorsAt(lineIndex);
    return index < anchors.length ? anchors[index] : null;
  }
}

/// קטע טקסט בחלונית עם הקישורים הפנימיים שבו פעילים. לשימוש כשאין צורך
/// בעיבוד נוסף של השורה; קטע שמוסיף סימוני הערות משתמש ישירות במיקסין.
class PanelAnchoredText extends StatefulWidget {
  const PanelAnchoredText({
    super.key,
    required this.link,
    required this.html,
    required this.settings,
    required this.enabled,
    required this.openBookCallback,
    this.onAnchorActivated,
    this.personalNotesByLine = const {},
  });

  final Link link;
  final String html;
  final RenderSettings settings;
  final bool enabled;
  final void Function(OpenedTab) openBookCallback;

  /// הערות לפי מספר שורה (החל מ־1).
  final Map<int, List<PersonalNote>> personalNotesByLine;

  /// נקרא לפני הניווט, כדי שהורה עם onTap משלו יוכל לוותר על אותה הקשה.
  final VoidCallback? onAnchorActivated;

  @override
  State<PanelAnchoredText> createState() => _PanelAnchoredTextState();
}

class _PanelAnchoredTextState extends State<PanelAnchoredText>
    with PanelAnchorLinksMixin<PanelAnchoredText> {
  @override
  Link get anchorSourceLink => widget.link;

  @override
  bool get anchorLinksEnabled => widget.enabled;

  @override
  double get reportFontSize => widget.settings.fontSize;

  @override
  void initState() {
    super.initState();
    startAnchorLinks();
  }

  @override
  void didUpdateWidget(PanelAnchoredText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.link != widget.link || oldWidget.enabled != widget.enabled) {
      restartAnchorLinks();
    }
  }

  @override
  void dispose() {
    stopAnchorLinks();
    super.dispose();
  }

  Future<void> _openAnchorTarget(Link link) async {
    widget.onAnchorActivated?.call();
    await _navigateTo(link);
  }

  @override
  void openPanelAnchor(Link link) => _openAnchorTarget(link);

  // בלי onAnchorActivated: הלחיצה על כותרת החלונית אינה הקשה על הפריט שמתחת.
  Future<void> _navigateTo(Link link) =>
      openLinkTarget(link, (tab) => widget.openBookCallback(tab));

  @override
  Widget build(BuildContext context) {
    final notesByLine = widget.personalNotesByLine;
    final renderedNotes = <int, List<PersonalNote>>{};
    final underlineColor = Theme.of(context).colorScheme.primary;
    final text = injectAnchorLinks(
      widget.html,
      decorateLine: notesByLine.isEmpty
          ? null
          : (marked, source, lineIndex) {
              final notes = notesByLine[lineIndex + 1];
              if (notes == null) return marked;
              final annotated = buildAnnotatedLineHtml(
                rawLine: marked,
                sourceLine: source,
                sourceLines: [source],
                notesForLine: notes,
                lineIndex0: lineIndex,
                underlineColor: underlineColor,
              );
              if (annotated != marked) renderedNotes[lineIndex] = notes;
              return annotated;
            },
    );
    final hovers = hasPanelLinks || renderedNotes.isNotEmpty;
    return SmartTextWidget(
      text: text,
      settings: widget.settings,
      onAnchorTap: !hasPanelLinks
          ? null
          : (url) {
              cancelAnchorHover();
              final link = anchorLinkFromUrl(url);
              if (link != null) _openAnchorTarget(link);
            },
      onAnchorHover: !hovers
          ? null
          : (url, position) => handleAnchorPreview(
              url,
              position,
              onOpen: _navigateTo,
              personalNotes: url.startsWith('otzaria://note?')
                  ? renderedNotes[int.tryParse(
                          Uri.tryParse(url)?.queryParameters['line'] ?? '',
                        )] ??
                        const []
                  : const [],
            ),
      onAnchorHoverExit: !hovers ? null : handleAnchorHoverExit,
      onNoteTap: renderedNotes.isEmpty
          ? null
          : (lineIndex) {
              final lineNotes = renderedNotes[lineIndex];
              if (lineNotes == null) return;
              cancelAnchorHover();
              showPersonalNotesDialog(context: context, notes: lineNotes);
            },
      onTouchPreview: !hasPanelLinks ? null : handleBookNoteTouchPreview,
      touchPreviewFilter: isPanelBookNotePreviewUrl,
    );
  }
}
