import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/marker_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_note_requests.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_search_text.dart';
import 'package:otzaria/marker/view/pdf/marker_pdf.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/marker/view/reader/marker_reader_selection.dart';
import 'package:otzaria/marker/view/widgets/marker_color_dot.dart';
import 'package:otzaria/marker/view/widgets/marker_dialogs.dart'
    show deleteMarkerNote;
import 'package:otzaria/marker/view/widgets/marker_marked_text.dart';
import 'package:otzaria/marker/view/widgets/marker_note_view.dart';
import 'package:otzaria/marker/view/widgets/marker_range_editor.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/marker/view/marker_navigation.dart';
import 'package:otzaria/pdf_book/highlights/pdf_page_highlights.dart';
import 'package:otzaria/pdf_book/utils/pdf_plugin_menu_entries.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/widgets/inline_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/selection/keyboard_selection_settings.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';
import 'package:otzaria/widgets/text/app_section_label.dart';

/// ההערות על סימוני המרקר בספר, בראש חלונית ההערות: מסוננות לטקסט הנראה
/// כמו החלונית, ומוסתרות כשהסימונים מוסתרים, בכל הספרים או בספר הזה.
class MarkerNotesSection extends StatelessWidget
    implements PersonalNotesHeaderItems {
  final Book book;

  /// ספר PDF: המקטע הוא עמוד, ואין סינון לפי הטקסט שבמסך.
  final bool pdf;

  /// [section] — הפסקה (מ-0) או העמוד (מ-1) שבו הסימון מתחיל.
  final void Function(int section) onNavigate;

  /// בספר PDF: הלשונית, לבחירה, לטקסט העמודים ולמעבר לסימון.
  final PdfBookTab? pdfTab;

  /// מפרש שמוצג לצד הספר: הסימונים נשמרים בו לפי [markerCommentaryUid], אין
  /// סינון לפי השורות שבמסך של הספר, ומיקום הסימון משתנה מטקסט המפרש שבקובץ.
  final bool commentary;

  const MarkerNotesSection({
    super.key,
    required this.book,
    required this.onNavigate,
    this.commentary = false,
  }) : pdf = false,
       pdfTab = null;

  /// הערות הסימונים בספר PDF.
  MarkerNotesSection.pdf(
    PdfBookTab tab, {
    super.key,
    @visibleForTesting void Function(int page)? onNavigate,
  }) : book = tab.book,
       pdf = true,
       pdfTab = tab,
       commentary = false,
       onNavigate = onNavigate ?? ((page) => _goToPage(tab, page));

  static void _goToPage(PdfBookTab tab, int page) {
    final viewer = tab.pdfViewerController;
    if (!viewer.isReady) return;
    tab.rememberLocationForJump();
    viewer.goToPage(pageNumber: page);
  }

  /// מחוץ לחלונית ההערות: הכותרת והכרטיסים בעמודה אחת.
  @override
  Widget build(BuildContext context) => withItems((
    build: (items) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: items,
    ),
    reveal: (_) {},
  ));

  /// בחלונית ההערות כל כרטיס הוא פריט ברשימה, ונבנה רק כשהוא נגלל למסך.
  @override
  Widget withItems(PersonalNotesHeaderList list) =>
      _MarkerNotesItems(section: this, list: list);
}

class _MarkerNotesItems extends StatefulWidget {
  final MarkerNotesSection section;
  final PersonalNotesHeaderList list;

  const _MarkerNotesItems({required this.section, required this.list});

  @override
  State<_MarkerNotesItems> createState() => _MarkerNotesItemsState();
}

class _MarkerNotesItemsState extends State<_MarkerNotesItems> {
  /// הסימונים עם הערה (או בעריכה), לפי המקום בספר; מחושב מחדש רק כשרשימת
  /// הסימונים או העריכות התחלפה, ולא בכל גלילה.
  ({
    List<MarkerHighlight> marks,
    Set<String> pinned,
    List<MarkerHighlight> noted,
  })?
  _noted;

  /// תוצאת הסינון האחרונה, לפי מה שהיא תלויה בו.
  ({
    List<MarkerHighlight> noted,
    bool onlyVisible,
    List<int> visible,
    String search,
    List<MarkerHighlight> shown,
  })?
  _shown;

  /// הבקשה האחרונה לערוך הערה שכבר גוללה אליה, לכל סימון.
  final Map<String, DateTime> _revealed = {};

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final book = section.book;
    final pdf = section.pdf;
    final cache = MarkerBookCache.instance;
    final settings = MarkerSettings.instance;
    final uid = section.commentary && book is TextBook
        ? markerCommentaryUid(book)
        : markerBookUidOf(book);
    // אותו עץ גם כשאין מה להציג, כדי שהרשימה (והעורך הפתוח בה) לא תיבנה מחדש.
    return ListenableBuilder(
      listenable: Listenable.merge([
        cache.contentListenable(book.title),
        settings,
        MarkerNoteRequests.editing,
      ]),
      builder: (context, _) {
        final pinned = MarkerNoteRequests.editing.value;
        final noted =
            !settings.showHighlights ||
                settings.isBookHidden(book.title, pdf: pdf, bookUid: uid)
            ? const <MarkerHighlight>[]
            : _notedOf(
                cache.marksOf(book.title, uid, pdf: pdf) ??
                    const <MarkerHighlight>[],
                pinned,
              );
        return BlocSelector<
          PersonalNotesBloc,
          PersonalNotesState,
          ({bool onlyVisible, String search})
        >(
          selector: (state) =>
              (onlyVisible: state.showOnlyVisible, search: state.searchQuery),
          builder: (context, view) {
            Widget build(List<int> visible) => widget.list.build(
              _items(
                context,
                _filter(noted, view.onlyVisible, visible, view.search, pinned),
              ),
            );

            if (pdf || section.commentary) return build(const []);
            // רשימה חדשה בכל גלילה; בונים מחדש רק כשהשורות עצמן השתנו.
            return BlocBuilder<TextBookBloc, TextBookState>(
              buildWhen: (previous, current) =>
                  !listEquals(_visible(previous), _visible(current)),
              builder: (context, state) =>
                  build(view.onlyVisible ? _visible(state) : const []),
            );
          },
        );
      },
    );
  }

  static List<int> _visible(TextBookState state) =>
      state is TextBookLoaded ? state.visibleIndices : const [];

  List<MarkerHighlight> _notedOf(
    List<MarkerHighlight> marks,
    Set<String> pinned,
  ) {
    final cached = _noted;
    if (cached != null &&
        identical(cached.marks, marks) &&
        identical(cached.pinned, pinned)) {
      return cached.noted;
    }
    // סימון שההערה שלו נערכת מוצג גם לפני שיש לו הערה, וגם כשהסינון היה
    // מסתיר אותו.
    final noted = [
      for (final mark in marks)
        if (mark.hasNote || pinned.contains(mark.id)) mark,
    ]..sort(_byPlace);
    _noted = (marks: marks, pinned: pinned, noted: noted);
    return noted;
  }

  List<MarkerHighlight> _filter(
    List<MarkerHighlight> noted,
    bool onlyVisible,
    List<int> visible,
    String search,
    Set<String> pinned,
  ) {
    final cached = _shown;
    if (cached != null &&
        identical(cached.noted, noted) &&
        cached.onlyVisible == onlyVisible &&
        cached.search == search &&
        listEquals(cached.visible, visible)) {
      return cached.shown;
    }
    final lines = visible.toSet();
    // אותו חיפוש של חלונית ההערות, על ההערה ועל הטקסט המסומן; קודם המקטע.
    final terms = normalizeMarkerSearchText(search).split(' ')
      ..removeWhere((term) => term.isEmpty);
    final shown = [
      for (final mark in noted)
        if (pinned.contains(mark.id) ||
            ((!onlyVisible ||
                    lines.isEmpty ||
                    mark.segments.any((s) => lines.contains(s.sectionIndex))) &&
                (terms.isEmpty || terms.every(_searchTextOf(mark).contains))))
          mark,
    ];
    _shown = (
      noted: noted,
      onlyVisible: onlyVisible,
      visible: visible,
      search: search,
      shown: shown,
    );
    return shown;
  }

  /// הכותרת, כרטיס לכל סימון וקו מפריד; ריק כשאין מה להציג.
  List<Widget> _items(BuildContext context, List<MarkerHighlight> marks) {
    if (marks.isEmpty) return const [];
    _revealRequested(context, marks);
    final section = widget.section;
    final palette = MarkerSettings.instance.palette;
    final location = MarkerNoteLocation(
      pdfTab: section.pdfTab,
      commentary: section.commentary,
    );
    return [
      const _SectionTitle(key: ValueKey('marker-notes-title')),
      for (final mark in marks)
        MarkerNoteCard(
          key: ValueKey(mark.id),
          mark: mark,
          palette: palette,
          onTap: () => location.navigate(mark, section.onNavigate),
          location: location,
        ),
      const Divider(key: ValueKey('marker-notes-end'), height: 16),
    ];
  }

  /// גולל לכרטיס שביקשו לערוך כשהוא עוד לא נבנה (מחוץ למסך); כרטיס שנבנה
  /// גולל את עצמו.
  void _revealRequested(BuildContext context, List<MarkerHighlight> marks) {
    if (!TickerMode.valuesOf(context).enabled) return;
    final editing = MarkerNoteRequests.editing.value;
    _revealed.removeWhere((id, _) => !editing.contains(id));
    for (final id in editing) {
      final at = MarkerNoteRequests.openedAt(id);
      if (at == null ||
          _revealed[id] == at ||
          DateTime.now().difference(at) > const Duration(seconds: 3)) {
        continue;
      }
      final index = marks.indexWhere((mark) => mark.id == id);
      if (index < 0) continue;
      _revealed[id] = at;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _MarkerNoteCardState.isBuilt(id)) return;
        // אחרי הכותרת.
        widget.list.reveal(index + 1);
      });
    }
  }
}

/// הטקסט שהחיפוש בודק בסימון, מנורמל פעם אחת לכל גרסה שלו: הסימון אינו
/// משתנה, וגרסה חדשה היא אובייקט חדש. נשמר כל עוד הסימון עצמו קיים.
final Expando<String> _searchTexts = Expando('marker-note-search-text');

String _searchTextOf(MarkerHighlight mark) => _searchTexts[mark] ??=
    normalizeMarkerSearchText('${mark.text} ${mark.note?.plain ?? ''}');

/// לפי המקום בספר: המקטע, ובתוכו תחילת הסימון.
int _byPlace(MarkerHighlight a, MarkerHighlight b) {
  final section = a.sectionStart.compareTo(b.sectionStart);
  return section != 0
      ? section
      : a.segments.first.start.compareTo(b.segments.first.start);
}

/// ההערות על סימונים במפרשים שלצד הספר, כשורות לפי שם המפרש ל-[builder];
/// לחיצה על שורה מעבירה להערות המפרש, ושם עורכים אותן.
class MarkerCommentaryNoteTiles extends StatelessWidget {
  final List<TextBook> commentaries;
  final void Function(TextBook commentary, int section) onNavigate;
  final Widget Function(BuildContext context, Map<String, List<Widget>> tiles)
  builder;

  const MarkerCommentaryNoteTiles({
    super.key,
    required this.commentaries,
    required this.onNavigate,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final cache = MarkerBookCache.instance;
    final settings = MarkerSettings.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        for (final commentary in commentaries)
          cache.contentListenable(commentary.title),
        settings,
      ]),
      builder: (context, _) {
        final tiles = <String, List<Widget>>{};
        if (settings.showHighlights) {
          for (final commentary in commentaries) {
            final uid = markerCommentaryUid(commentary);
            if (settings.isBookHidden(commentary.title, bookUid: uid)) {
              continue;
            }
            final marks = [
              for (final mark
                  in cache.marksOf(commentary.title, uid) ??
                      const <MarkerHighlight>[])
                if (mark.hasNote) mark,
            ]..sort(_byPlace);
            if (marks.isEmpty) continue;
            tiles[commentary.title] = [
              for (final mark in marks)
                _CommentaryNoteTile(
                  key: ValueKey(mark.id),
                  mark: mark,
                  color: Color(
                    settings.palette.colorById(mark.colorId)?.argb ??
                        MarkerColor.argbOf(mark.colorHex),
                  ),
                  onTap: () => onNavigate(commentary, mark.sectionStart),
                ),
            ];
          }
        }
        return builder(context, tiles);
      },
    );
  }
}

class _CommentaryNoteTile extends StatelessWidget {
  final MarkerHighlight mark;
  final Color color;
  final VoidCallback onTap;

  const _CommentaryNoteTile({
    super.key,
    required this.mark,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    minLeadingWidth: 0,
    horizontalTitleGap: 8,
    leading: Icon(
      FluentIcons.highlight_24_filled,
      size: AppTokens.iconSM,
      color: color,
    ),
    title: MarkerMarkedText(mark, maxLines: 1, maxChars: 80),
    subtitle: Text(
      mark.note?.plain ?? '',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    onTap: onTap,
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppTokens.spaceMD,
        AppTokens.spaceSMD,
        AppTokens.spaceMD,
        AppTokens.spaceXS,
      ),
      child: Row(
        children: [
          Icon(
            FluentIcons.highlight_24_regular,
            size: AppTokens.iconSM,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: AppTokens.spaceSM),
          const Flexible(child: AppSectionLabel('הערות על סימונים')),
        ],
      ),
    );
  }
}

/// איפה הסימון בספר הפתוח: הבחירה הנוכחית וטקסט המקור, להעברה ולהזזת
/// הגבולות מתוך החלונית.
class MarkerNoteLocation {
  final PdfBookTab? pdfTab;

  /// מפרש לצד הספר: הבחירה שבספר אינה בו, והגבולות נערכים מטקסט הקובץ.
  final bool commentary;

  const MarkerNoteLocation({
    required this.pdfTab,
    this.commentary = false,
  });

  PdfPageHighlights? get _pages => switch (pdfTab) {
    final tab? => PdfPageHighlights.of(tab.pdfViewerController),
    null => null,
  };

  bool get canMoveToSelection => !commentary;

  /// מעבר לסימון: ב-PDF לנקודה שבה הוא מתחיל, כשהטקסט ידוע; אחרת למקטע.
  Future<void> navigate(
    MarkerHighlight mark,
    void Function(int section) onNavigate,
  ) async {
    if (pdfTab case final tab?) {
      final highlight = markerRevealHighlight(mark, tab.book);
      if (await _pages?.anchorOf(highlight) != null) {
        PluginHighlightRevealService.instance.reveal(highlight, book: tab.book);
        return;
      }
    }
    onNavigate(mark.sectionStart);
  }

  /// הבחירה הנוכחית בספר, כטיוטת סימון. [selected] — אם יש בחירה בכלל;
  /// [draft] null עם בחירה פירושו שאי אפשר לעגן אותה.
  Future<({bool selected, MarkerDraft? draft})> selection(
    BuildContext context,
  ) async {
    if (pdfTab case final tab?) {
      final pages = _pages;
      if (pages?.selection == null) return (selected: false, draft: null);
      return (
        selected: true,
        draft: await markerPdfDraft(
          pages!,
          refOf: (page) => pdfPageRef(tab, page),
        ),
      );
    }
    final state = context.read<TextBookBloc>().state;
    final text = state is TextBookLoaded ? state.selectedTextForNote : null;
    if (state is! TextBookLoaded || text == null || text.trim().isEmpty) {
      return (selected: false, draft: null);
    }
    return (
      selected: true,
      draft: await markerReaderSelectionDraft(
        context: context,
        state: state,
        selectedText: text,
        lineIndex: state.selectedTextSectionIndex,
        column: state.selectedTextStart,
      ),
    );
  }

  /// עורך הגבולות של [mark], עם טקסט המקור של המקטע הראשון והאחרון.
  Future<void> editRange(BuildContext context, MarkerHighlight mark) async {
    if (commentary) return editMarkerRangeFromBook(context, mark);
    final first = mark.segments.first.sectionIndex;
    final last = mark.segments.last.sectionIndex;
    if (pdfTab != null) {
      final firstText = (await _pages?.loadText(first))?.fullText;
      final lastText = (await _pages?.loadText(last))?.fullText;
      if (!context.mounted) return;
      if (firstText == null || lastText == null) {
        UiSnack.show(MarkerMessages.rangeNeedsBook);
        return;
      }
      await editMarkerRange(
        context,
        mark,
        firstSource: firstText,
        lastSource: lastText,
      );
      return;
    }
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    final settings = keyboardSelectionRenderSettings(
      state,
      context.read<SettingsBloc>().state,
    );
    final lines = await markerSourceLines(context, state, first, last);
    if (!context.mounted) return;
    if (lines == null) {
      UiSnack.show(MarkerMessages.rangeNeedsBook);
      return;
    }
    await editMarkerRange(
      context,
      mark,
      firstSource: TextRendererService.stripHtml(lines.first),
      lastSource: TextRendererService.stripHtml(lines.last),
      display: (source) => TextRendererService.stripHtml(
        TextRendererService.processText(source, settings),
      ),
    );
  }
}

enum _CardAction { moveToSelection, editRange, deleteNote, deleteMark }

/// כרטיס של הערה על סימון. ההערה נערכת בכרטיס עצמו, כמו הערה אישית.
@visibleForTesting
class MarkerNoteCard extends StatefulWidget {
  final MarkerHighlight mark;
  final MarkerPalette palette;
  final VoidCallback onTap;
  final MarkerNoteLocation? location;

  const MarkerNoteCard({
    super.key,
    required this.mark,
    required this.palette,
    required this.onTap,
    this.location,
  });

  @override
  State<MarkerNoteCard> createState() => _MarkerNoteCardState();
}

class _MarkerNoteCardState extends State<MarkerNoteCard>
    with AutomaticKeepAliveClientMixin<MarkerNoteCard>
    implements MarkerNoteEditorHost {
  /// רוחב שמתחתיו הפעולות מתקבצות לתפריט אחד.
  static const double _minActionsWidth = 300;

  /// הכרטיסים שבנויים עכשיו; ברשימה עצלה כרטיס מחוץ למסך אינו בנוי.
  static final Set<_MarkerNoteCardState> _built = {};

  /// אם כרטיס של [id] בנוי בכרטיסייה הפעילה.
  static bool isBuilt(String id) =>
      _built.any((card) => card._active && card._mark.id == id);

  /// כרטיס שהעורך פתוח בו נשאר בנוי גם כשהוא נגלל מהמסך.
  @override
  bool get wantKeepAlive => _editing != null;

  /// העורך הפתוח, עם הסימון כפי שהיה בפתיחה: השמירה בודקת מולו אם
  /// הסימון השתנה בינתיים במקום אחר.
  ({
    MarkerHighlight mark,
    String content,
    PersonalNoteContentFormat format,
    List<String> tags,
  })?
  _editing;
  bool _loading = false;
  bool _active = true;
  DateTime? _revealed;
  final ValueNotifier<int> _cancelRequest = ValueNotifier(0);

  MarkerHighlight get _mark => widget.mark;

  @override
  bool get isActiveHost => mounted && _active;

  @override
  void initState() {
    super.initState();
    _built.add(this);
    MarkerNoteRequests.changes.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // גם כשהכרטיסייה חוזרת להיות פעילה, או עוברת לרקע.
    _active = TickerMode.valuesOf(context).enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    _built.remove(this);
    MarkerNoteRequests.changes.removeListener(_sync);
    // כרטיס שנבנה במקומו — למשל כשהחלונית נפתחת — לוקח את העורך, והטיוטה
    // שהעורך שמר בפירוקו נטענת בו.
    MarkerNoteRequests.release(_mark.id, this);
    _cancelRequest.dispose();
    super.dispose();
  }

  /// מציג את העורך כשההערה נפתחה לעריכה והכרטיס הזה הוא שמציג אותה. כרטיס
  /// בכרטיסייה ברקע אינו לוקח את העורך מכרטיס פעיל, ומוותר עליו לכרטיס פעיל.
  void _sync() {
    if (!mounted) return;
    final id = _mark.id;
    final open = MarkerNoteRequests.editing.value.contains(id);
    if (open && _active) MarkerNoteRequests.claim(id, this);
    if (!open || !MarkerNoteRequests.isOwner(id, this)) {
      if (_editing != null) {
        setState(() => _editing = null);
        updateKeepAlive();
      }
      return;
    }
    if (_editing == null) {
      if (!_loading) unawaited(_load());
      return;
    }
    _reveal();
  }

  Future<void> _load() async {
    _loading = true;
    try {
      final draft = await PersonalNoteDraftService().loadDraft(
        bookId: _mark.bookTitle,
        noteId: markerNoteDraftId(_mark),
      );
      if (!mounted || !MarkerNoteRequests.isOwner(_mark.id, this)) return;
      setState(
        () => _editing = (
          mark: _mark,
          content: draft?.content ?? _mark.note?.content ?? '',
          format:
              draft?.contentFormat ??
              _mark.note?.format ??
              PersonalNoteContentFormat.plain,
          tags: draft?.tags ?? _mark.tags,
        ),
      );
      updateKeepAlive();
    } finally {
      _loading = false;
    }
    _reveal();
  }

  /// גולל את הכרטיס לעין פעם אחת לכל בקשה לערוך; רק הרשימה, כי
  /// Scrollable.ensureVisible גולל גם את ה-PageView ומחליף כרטיסייה.
  void _reveal() {
    final at = MarkerNoteRequests.openedAt(_mark.id);
    if (at == null ||
        at == _revealed ||
        DateTime.now().difference(at) > const Duration(seconds: 3)) {
      return;
    }
    _revealed = at;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = mounted ? context.findRenderObject() : null;
      if (card == null) return;
      Scrollable.maybeOf(context)?.position.ensureVisible(
        card,
        duration: AppMotion.duration(context, AppTokens.animPanelOpacity),
        alignment: 0.1,
      );
    });
  }

  void _edit() => MarkerNoteRequests.open(_mark.id);

  void _cancel() => MarkerNoteRequests.close(_mark.id);

  Future<void> _onAction(_CardAction action) async {
    final location = widget.location;
    switch (action) {
      case _CardAction.moveToSelection:
        if (location == null) return;
        final current = await location.selection(context);
        if (!current.selected) {
          UiSnack.show(MarkerMessages.moveNeedsSelection);
          return;
        }
        await MarkerActions.instance.relocate(_mark, current.draft);
      case _CardAction.editRange:
        if (location != null) await location.editRange(context, _mark);
      case _CardAction.deleteNote:
        await deleteMarkerNote(context, _mark);
      case _CardAction.deleteMark:
        await MarkerActions.instance.remove([_mark.id]);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final editing = _editing;
    if (editing != null) return _editor(editing);
    return LayoutBuilder(
      builder: (context, constraints) =>
          _card(context, compact: constraints.maxWidth < _minActionsWidth),
    );
  }

  /// העורך המשותף שומר בעצמו: נשאר פתוח ומציג שגיאה כשהשמירה נכשלת, ומנקה
  /// את הטיוטה כשהיא מצליחה.
  Widget _editor(
    ({
      MarkerHighlight mark,
      String content,
      PersonalNoteContentFormat format,
      List<String> tags,
    })
    value,
  ) {
    final mark = value.mark;
    return InlineNoteEditorCard(
      icon: mark.hasNote
          ? FluentIcons.note_edit_24_regular
          : FluentIcons.note_add_24_regular,
      title: mark.hasNote ? 'עריכת הערה לסימון' : 'הערה חדשה לסימון',
      onCancelPressed: () => _cancelRequest.value++,
      editor: InlineNoteEditor(
        note: markerNoteAsPersonalNote(mark),
        referenceText: mark.text,
        bookId: mark.bookTitle,
        initialContent: value.content,
        initialFormat: value.format,
        initialTags: value.tags,
        draftNoteId: markerNoteDraftId(mark),
        linkableNotes: const [],
        cancelRequest: _cancelRequest,
        onSave: (result) =>
            saveMarkerNoteFromEditor(mounted ? context : null, mark, result),
        onSaved: _cancel,
        onCancel: _cancel,
      ),
    );
  }

  Widget _card(BuildContext context, {required bool compact}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final color = Color(
      widget.palette.colorById(_mark.colorId)?.argb ??
          MarkerColor.argbOf(_mark.colorHex),
    );
    return AppCard(
      margin: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceSM,
        vertical: AppTokens.spaceXS,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: BorderDirectional(
            start: BorderSide(color: color, width: AppTokens.spaceXS),
          ),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            AppTokens.spaceSMD,
            AppTokens.spaceXS,
            AppTokens.space2XS,
            AppTokens.spaceSM,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: widget.onTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppTokens.spaceXS,
                        ),
                        child: MarkerMarkedText(
                          _mark,
                          maxChars: 80,
                          maxLines: 2,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                  ..._actions(compact),
                ],
              ),
              if (_mark.hasNote)
                InkWell(
                  onTap: widget.onTap,
                  child: CollapsibleMarkerNote(
                    child: MarkerNoteView(
                      mark: _mark,
                      textStyle: theme.textTheme.bodyMedium,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _actions(bool compact) {
    final palette = widget.palette;
    final colors = [
      for (final color in palette.menuColors)
        AppMenuEntry<Object>(
          value: color,
          label: color.label,
          labelWidget: MarkerColorLabel(
            color: Color(color.argb),
            label: color.label,
            current: color.id == _mark.colorId,
          ),
        ),
    ];
    final location = [
      if (widget.location case final location?) ...[
        if (location.canMoveToSelection)
          const AppMenuEntry<Object>(
            value: _CardAction.moveToSelection,
            label: 'העברה לטקסט שנבחר בספר',
            icon: FluentIcons.pin_24_regular,
          ),
        const AppMenuEntry<Object>(
          value: _CardAction.editRange,
          label: 'הוספה או הסרה של מילים…',
          icon: FluentIcons.arrow_autofit_width_24_regular,
        ),
      ],
    ];
    const delete = [
      AppMenuEntry<Object>(
        value: _CardAction.deleteNote,
        label: 'מחיקת ההערה',
        icon: FluentIcons.delete_24_regular,
      ),
      AppMenuEntry<Object>(
        value: _CardAction.deleteMark,
        label: 'מחיקת הסימון וההערה',
        icon: FluentIcons.eraser_24_regular,
        isDestructive: true,
      ),
    ];
    void onSelected(Object value) => switch (value) {
      MarkerColor color => MarkerActions.instance.recolor([_mark.id], color),
      _CardAction action => _onAction(action),
      _ => null,
    };
    // הצבע הנוכחי מסומן בתפריט, כמו בבחירת הקיבוץ.
    final current = palette.colorById(_mark.colorId);
    // באותו גודל של כפתורי ההערות האישיות.
    final extent = AppIconButtonSize.small.extent(
      compact: AppDensity.of(context).isCompact,
    );
    final constraints = BoxConstraints.tightFor(width: extent, height: extent);
    Widget menu(String tooltip, IconData icon, List<AppMenuEntry<Object>> e) =>
        AppPopupMenuButton<Object>(
          tooltip: tooltip,
          icon: Icon(icon, size: AppIconButtonSize.small.iconSize),
          padding: EdgeInsets.zero,
          constraints: constraints,
          initialValue: e.any((entry) => entry.value == current)
              ? current
              : null,
          entries: e,
          onSelected: onSelected,
        );
    final edit = AppIconButton(
      size: AppIconButtonSize.small,
      tooltip: _mark.hasNote ? 'עריכת הערה' : 'הוספת הערה',
      onPressed: _edit,
      icon: Icon(
        _mark.hasNote
            ? FluentIcons.note_edit_24_regular
            : FluentIcons.note_add_24_regular,
      ),
    );
    if (compact) {
      return [
        edit,
        menu('פעולות נוספות', FluentIcons.more_vertical_24_regular, [
          ...colors,
          ...location,
          ...delete,
        ]),
      ];
    }
    return [
      edit,
      menu('שינוי הצבע', FluentIcons.color_24_regular, colors),
      if (location.isNotEmpty)
        menu('שינוי המיקום', FluentIcons.location_24_regular, location),
      menu('מחיקה', FluentIcons.delete_24_regular, delete),
    ];
  }
}

/// הערה ארוכה מוצגת מקוצרת, עם כפתור להצגתה כולה.
@visibleForTesting
class CollapsibleMarkerNote extends StatefulWidget {
  /// הגובה המרבי של הערה מקוצרת.
  static const double collapsedHeight = 140;

  final Widget child;

  const CollapsibleMarkerNote({super.key, required this.child});

  @override
  State<CollapsibleMarkerNote> createState() => _CollapsibleMarkerNoteState();
}

class _CollapsibleMarkerNoteState extends State<CollapsibleMarkerNote> {
  final ScrollController _scroll = ScrollController();
  bool _expanded = false;
  bool _overflows = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _measure() {
    if (!mounted || _expanded || !_scroll.hasClients) return;
    final overflows = _scroll.position.maxScrollExtent > 0;
    if (overflows != _overflows) setState(() => _overflows = overflows);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toggle = ActionButton.ghost(
      onPressed: () => setState(() => _expanded = !_expanded),
      iconAlignment: IconAlignment.end,
      icon: _expanded
          ? FluentIcons.chevron_up_24_regular
          : FluentIcons.chevron_down_24_regular,
      text: _expanded ? 'הצגה מקוצרת' : 'הצגת ההערה כולה',
    );
    if (_expanded) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [widget.child, toggle],
      );
    }
    final clipped = NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
        return false;
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxHeight: CollapsibleMarkerNote.collapsedHeight,
        ),
        child: SingleChildScrollView(
          controller: _scroll,
          physics: const NeverScrollableScrollPhysics(),
          child: widget.child,
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_overflows)
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              // רק השקיפות של המעבר קובעת (dstIn), לא הגוון.
              colors: [theme.colorScheme.surface, Colors.transparent],
              stops: const [0.7, 1],
            ).createShader(rect),
            child: clipped,
          )
        else
          clipped,
        if (_overflows) toggle,
      ],
    );
  }
}
