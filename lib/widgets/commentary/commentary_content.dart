import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/utils/commentary_plugin_menu_entries.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/misc/middle_click_open.dart';
import 'package:otzaria/widgets/feedback/app_future_builder.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:otzaria/book_common/utils/commentary_search_utils.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/tools/dictionary/widgets/laaz_commentary_subblock.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/widgets/commentary/panel_anchor_links.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';

typedef CommentaryNotesByLine = Map<int, List<PersonalNote>>;

/// אינדוקס הערות לפי שורה, משותף לטעינה ולבדיקות.
CommentaryNotesByLine indexCommentaryNotesByLine(List<PersonalNote> notes) =>
    indexPersonalNotesByLine(notes);

@visibleForTesting
List<PersonalNote> commentaryNotesForLine(
  CommentaryNotesByLine notesByLine,
  int lineNumber, [
  int? lastLineNumber,
]) => lastLineNumber == null || lastLineNumber <= lineNumber
    ? notesByLine[lineNumber] ?? const <PersonalNote>[]
    : {
        for (var line = lineNumber; line <= lastLineNumber; line++)
          ...?notesByLine[line],
      }.toList();

@visibleForTesting
ValueChanged<int>? commentaryNoteTapHandler(
  BuildContext context,
  List<PersonalNote> notes,
) => notes.isEmpty
    ? null
    : (_) => showPersonalNotesDialog(context: context, notes: notes);

@visibleForTesting
void openCommentaryPersonalNote({
  required BuildContext context,
  required Link link,
  required List<PersonalNote> notes,
  void Function(Link link, int lineNumber)? onOpenPersonalNote,
}) {
  if (onOpenPersonalNote != null) {
    onOpenPersonalNote(link, link.index2);
    return;
  }
  showPersonalNotesDialog(context: context, notes: notes);
}

class CommentaryContent extends StatefulWidget {
  const CommentaryContent({
    super.key,
    required this.link,
    required this.fontSize,
    this.lineHeight,
    required this.openBookCallback,
    required this.displayProfile,
    this.searchQuery = '',
    this.currentSearchIndex = 0,
    this.onSearchResultsCountChanged,
    this.onSearchSnippetsChanged,
    this.onRendered,
    this.personalNotes,
    this.onOpenPersonalNote,
  });

  /// פרופיל תצוגת המפרשים של הכרטיסייה — חל על כל המפרשים כפי שהוא.
  final TextDisplayProfile displayProfile;
  final Link link;
  final double fontSize;

  /// מרווח השורות של הספר המקור (#2306); null = ההגדרה הכללית.
  final double? lineHeight;
  final Function(OpenedTab) openBookCallback;
  final String searchQuery;
  final int currentSearchIndex;
  final Function(int)? onSearchResultsCountChanged;
  final Function(List<String>)? onSearchSnippetsChanged;

  /// מדווח את הטקסט המרונדר ואת טווחי הציונים לשחזור בחירה בהעתקה.
  final ValueChanged<SelectionLine>? onRendered;

  /// הערות ספר המפרש, ממופתחות לפי שורה. אותו Future משותף לכל הקטעים
  /// בקבוצה, ולכן האינדוקס נבנה פעם אחת בעת הטעינה ולא בכל קטע מרונדר.
  final Future<CommentaryNotesByLine>? personalNotes;
  final void Function(Link link, int lineNumber)? onOpenPersonalNote;

  @override
  State<CommentaryContent> createState() => _CommentaryContentState();
}

class _CommentaryContentState extends State<CommentaryContent>
    with PanelAnchorLinksMixin<CommentaryContent> {
  late Future<String> content;
  bool _contentFailed = false;

  @override
  Link get anchorSourceLink => widget.link;

  @override
  bool get anchorLinksEnabled => widget.displayProfile.showAnchorMarkers;

  @override
  double get reportFontSize => widget.fontSize;

  @override
  bool get highlightsLinkedAnchor => true;

  @override
  bool get showsCommentatorAnchors => true;

  @override
  void openPanelAnchor(Link link) => _openAnchorTarget(link);

  @override
  void initState() {
    super.initState();
    _loadContent();
    startAnchorLinks();
  }

  @override
  void dispose() {
    stopAnchorLinks();
    super.dispose();
  }

  Future<void> _openAnchorTarget(Link link) =>
      openLinkTarget(link, (tab) => widget.openBookCallback(tab));

  void _loadContent() {
    _contentFailed = false;
    if (widget.link.path2.isEmpty || widget.link.index2 <= 0) {
      content = Future<String>.error(
        StateError('Invalid link reference for commentary content'),
      );
    } else {
      content = widget.link.content;
    }
    final pending = content;
    void failed() {
      if (identical(content, pending)) _contentFailed = true;
    }

    pending.then<void>((value) {
      if (value.startsWith('שגיאה')) failed();
    }, onError: (Object _) => failed());
  }

  @override
  void didUpdateWidget(CommentaryContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_contentFailed ||
        oldWidget.link.contentIdentityKey != widget.link.contentIdentityKey ||
        oldWidget.link.heRef != widget.link.heRef ||
        oldWidget.displayProfile.showAnchorMarkers !=
            widget.displayProfile.showAnchorMarkers) {
      setState(() {
        _loadContent();
      });
      restartAnchorLinks();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MiddleClickOpen(
      onMiddleClick: () =>
          ContextMenuUtils.openLinkTargetInBackground(context, widget.link),
      child: _buildContent(context),
    );
  }

  /// שורות הספר שמהן [data] חובר; null לקטע של כמה שורות שעוד לא ידועות.
  List<String>? _sourceLines(String data) {
    if (widget.link.index2End == null) return [data];
    final lines = widget.link.loadedContentLines;
    if (lines == null || lines.isEmpty) return null;
    final contents = [for (final line in lines) line.content];
    return contents.join('<br>') == data ? contents : null;
  }

  /// שורות הקטע שמהן [data] חובר, עם מקומן בספר המפרש.
  List<({int section, String raw})>? _highlightLines(String data) {
    if (_sourceLines(data) == null) return null;
    return [
      for (final line in widget.link.loadedContentLines!)
        (section: line.lineIndex, raw: line.content),
    ];
  }

  Widget _buildContent(BuildContext context) {
    return GestureDetector(
      onDoubleTap: () {
        widget.openBookCallback(
          TextBookTab(
            book: TextBook(
              id: widget.link.targetBookId,
              title: utils.getTitleFromPath(widget.link.path2),
              source: widget.link.targetSource,
              categoryId: widget.link.targetCategoryId,
              fileType: widget.link.targetFileType,
            ),
            index: widget.link.index2 - 1,
            // כמו באיתור: הקטע שנפתח נבחר והמפרשים שלו מוצגים (issue #8412).
            linkSelectedLine: widget.link.index2 - 1,
            openLeftPane:
                (Settings.getValue<bool>('key-default-sidebar-open') ?? false),
          ),
        );
      },
      child: AppFutureBuilder<String>(
        future: content,
        // פריט שנבנה מחדש בגלילה למעלה: שלד טעינה היה מקצר אותו לפריים אחד,
        // והגדילה אחריו דוחפת את הרשימה למטה.
        initialData: widget.link.loadedContent,
        loadingWidget: _buildSkeletonLoading(context),
        errorBuilder: (context, error) => Center(
          child: Text('שגיאה בטעינת הפרשן: $error'),
        ),
        builder: (context, data) {
          return BlocBuilder<SettingsBloc, SettingsState>(
            buildWhen: SettingsState.changedForReader,
            builder: (context, settingsState) {
              if (widget.searchQuery.isNotEmpty) {
                final searchCount = countCommentarySearchMatches(
                  content: data,
                  query: widget.searchQuery,
                  displayProfile: widget.displayProfile,
                  // כמו partialWordHighlight של הרינדור למטה — המונה חייב
                  // לספור את מה שנצבע (issue #1055).
                  partialWordMatch: true,
                );
                final onCount = widget.onSearchResultsCountChanged;
                final onSnippets = widget.onSearchSnippetsChanged;
                final query = widget.searchQuery;
                final profile = widget.displayProfile;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  onCount?.call(searchCount);
                  if (onSnippets != null && searchCount > 0) {
                    onSnippets([
                      buildCommentarySearchSnippet(
                        content: data,
                        query: query,
                        displayProfile: profile,
                        partialWordMatch: true,
                      ),
                    ]);
                  }
                });
              }

              final renderSettings = RenderSettings.fromProfile(
                widget.displayProfile,
                searchText: widget.searchQuery,
                currentSearchIndex: widget.currentSearchIndex,
                fontSize: widget.fontSize,
                fontFamily: settingsState.commentatorsFontFamily,
                fontWeight: settingsState.commentatorsFontBold
                    ? FontWeight.bold
                    : null,
                lineHeight: settingsState.lineHeightForBook(widget.lineHeight),
                partialWordHighlight: true,
              );

              return FutureBuilder<CommentaryNotesByLine>(
                future: widget.personalNotes,
                builder: (context, snapshot) {
                  // המפרש מרונדר מיד; הסימונים נוספים כשההערות נטענות. הסתרה
                  // עד לטעינה מעלימה את המפרש כשהטעינה נכשלת או נתקעת.
                  final notesForLine = commentaryNotesForLine(
                    snapshot.data ?? const <int, List<PersonalNote>>{},
                    widget.link.index2,
                    widget.link.index2End,
                  );
                  final displayData = buildAnnotatedLineHtml(
                    rawLine: injectAnchorLinks(data),
                    sourceLine: data,
                    sourceLines: _sourceLines(data),
                    notesForLine: notesForLine,
                    lineIndex0: widget.link.index2 - 1,
                    underlineColor: Theme.of(context).colorScheme.primary,
                  );
                  _reportRenderedText(displayData, renderSettings);
                  // הדגשה מתייחסת לשורה, ולכן בקטע של כמה שורות כל שורה
                  // נצבעת לפי שלה; בלי השורות שנטענו אין ציור.
                  final passage = widget.link.index2End != null;
                  final lines = passage ? _highlightLines(data) : null;
                  final highlightBook =
                      data.startsWith('שגיאה') || (passage && lines == null)
                      ? null
                      : commentaryTargetForLink(widget.link).book;

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CommentarySelectionTracker(
                        child: SmartTextWidget(
                          text: displayData,
                          settings: renderSettings,
                          highlightBookId: highlightBook?.title,
                          highlightBookUid: highlightBook == null
                              ? null
                              : commentaryBookUid(highlightBook),
                          highlightSectionIndex:
                              lines?.first.section ?? widget.link.index2 - 1,
                          highlightSourceText: data,
                          highlightLines: lines,
                          highlightCommentary: true,
                          onAnchorTap: !hasPanelLinks
                              ? null
                              : (url) {
                                  cancelAnchorHover();
                                  final link = anchorLinkFromUrl(url);
                                  if (link != null) _openAnchorTarget(link);
                                },
                          onAnchorHover: !hasPanelLinks && notesForLine.isEmpty
                              ? null
                              : (url, position) => handleAnchorPreview(
                                  url,
                                  position,
                                  onOpen: _openAnchorTarget,
                                  displayProfile: widget.displayProfile,
                                  personalNotes: notesForLine,
                                ),
                          onAnchorHoverExit:
                              !hasPanelLinks && notesForLine.isEmpty
                              ? null
                              : handleAnchorHoverExit,
                          onTouchPreview: !hasPanelLinks
                              ? null
                              : (url, position) => handleBookNoteTouchPreview(
                                  url,
                                  position,
                                  displayProfile: widget.displayProfile,
                                ),
                          touchPreviewFilter: isPanelBookNotePreviewUrl,
                          onNoteTap: notesForLine.isEmpty
                              ? null
                              : (_) => openCommentaryPersonalNote(
                                  context: context,
                                  link: widget.link,
                                  notes: notesForLine,
                                  onOpenPersonalNote: widget.onOpenPersonalNote,
                                ),
                        ),
                      ),
                      LaazCommentarySubBlock(link: widget.link),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  RenderSettings? _lastSelectionSettings;
  String? _lastSelectionHtml;

  void _reportRenderedText(String html, RenderSettings settings) {
    if (widget.onRendered == null ||
        (_lastSelectionHtml == html && _lastSelectionSettings == settings)) {
      return;
    }
    _lastSelectionHtml = html;
    _lastSelectionSettings = settings;
    final line = renderSelectionLineWithMarkers(
      rawText: html,
      settings: settings,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onRendered?.call(line);
    });
  }

  /// בניית skeleton loading לתוכן פרשנות - שלוש שורות
  Widget _buildSkeletonLoading(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 8.0),
      child: SkeletonLines(widths: [0.95, 0.92, 0.88], lineHeight: 14),
    );
  }
}
