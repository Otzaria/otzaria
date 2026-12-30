import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_paint.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/marker/view/widgets/marker_dialogs.dart'
    show markerQuote;
import 'package:otzaria/marker/view/widgets/marker_note_view.dart';
import 'package:otzaria/pdf_book/highlights/pdf_highlight_geometry.dart';
import 'package:otzaria/pdf_book/highlights/pdf_page_highlights.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:pdfrx/pdfrx.dart';

/// טיוטת סימון מבחירה בספר PDF: מקטע לכל עמוד, בטקסט שחולץ ממנו. null כשאין
/// בחירה שאפשר לעגן, או כשהמסמך אוסר העתקה — הסימון שומר את הטקסט.
Future<MarkerDraft?> markerPdfDraft(
  PdfPageHighlights pages, {
  PdfTextSelectionRange? range,
  String? Function(int page)? refOf,
}) async {
  range ??= pages.selection;
  if (range == null || !pages.viewer.textSelectionDelegate.isCopyAllowed) {
    return null;
  }
  final ranges = await pages.sourceRanges(range);
  if (ranges == null) return null;
  return MarkerDraft(
    bookTitle: pages.book.title,
    bookUid: markerBookUidOf(pages.book),
    segments: [
      for (final place in ranges)
        MarkerSegment(sectionIndex: place.section, range: place.range),
    ],
    text: ranges
        .map((place) => place.range.exactText)
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim(),
    ref: refOf?.call(range.start.text.pageNumber),
    pdf: true,
    book: pages.book,
  );
}

/// פריטי המרקר בתפריט ההקשר של ספר PDF: צבעים ומחק לבחירה, או פעולות על
/// סימון שנלחץ. [openNotes] — לעריכת הערה בחלונית ההערות.
List<AppContextMenuEntry> buildPdfMarkerEntries({
  required BuildContext context,
  required PdfPageHighlights pages,
  required Offset tapPosition,
  required bool hasSelection,
  required String? Function(int page) refOf,
  bool Function()? isNotesPanelOpen,
  VoidCallback? openNotes,
}) {
  if (!pages.viewer.isReady) return const [];
  final settings = MarkerSettings.instance;
  final palette = settings.palette;
  final marks =
      MarkerBookCache.instance.marksOf(
        pages.book.title,
        markerBookUidOf(pages.book),
        pdf: true,
      ) ??
      const <MarkerHighlight>[];
  void editNote(MarkerHighlight mark) {
    if (!context.mounted) return;
    unawaited(
      openMarkerNoteEditor(
        context,
        mark,
        isNotesPanelOpen: isNotesPanelOpen?.call(),
        openNotesPanel: openNotes,
      ),
    );
  }

  if (hasSelection) {
    // ההגדרה מסתירה רק את הסימון מהבחירה; פעולות על סימון קיים נשארות.
    final range = pages.selection;
    if (range == null ||
        !settings.showInPdfMenu ||
        !pages.viewer.textSelectionDelegate.isCopyAllowed) {
      return const [];
    }
    final touched = _marksUnder(pages, range);
    return [
      AppContextMenuEntry.colorRow([
        for (final color in palette.menuColors)
          AppContextMenuColorAction(
            id: color.id,
            color: Color(color.argb),
            label: 'סימון ב${color.label}',
            onTap: () async => MarkerActions.instance.mark(
              await markerPdfDraft(pages, range: range, refOf: refOf),
              color,
            ),
          ),
        if (touched.isNotEmpty)
          AppContextMenuColorAction(
            id: 'marker-erase',
            color: Colors.transparent,
            label: touched.length == 1
                ? 'מחיקת הסימון'
                : 'מחיקת ${touched.length} הסימונים',
            icon: FluentIcons.eraser_24_regular,
            onTap: () => MarkerActions.instance.remove(touched),
          ),
        ?markerNoteColorAction(context, touched, marks, editNote: editNote),
      ]),
    ];
  }

  final ids = {
    for (final piece in pages.clickedAt(tapPosition)?.highlights ?? const [])
      if (piece.ownerPluginId == kMarkerHighlightOwner) piece.highlightId,
  };
  final clicked = [
    for (final mark in marks)
      if (ids.contains(mark.id)) mark,
  ];
  if (clicked.isEmpty) return const [];
  List<AppContextMenuEntry> actions(MarkerHighlight mark) =>
      markerActionEntries(
        context,
        mark,
        palette,
        (page) => pages.textOf(page)?.fullText,
        editNote: editNote,
      );
  return [
    AppContextMenuEntry(
      label: clicked.length == 1 ? 'סימון' : 'סימונים',
      icon: FluentIcons.highlight_24_regular,
      childrenBuilder: () => clicked.length == 1
          ? actions(clicked.single)
          : [
              for (final mark in clicked)
                AppContextMenuEntry(
                  label: markerQuote(mark.text, 30),
                  childrenBuilder: () => actions(mark),
                ),
            ],
    ),
  ];
}

/// הסימונים הנראים מתחת לבחירה, בעמודים שהטקסט שלהם כבר ידוע.
Set<String> _marksUnder(PdfPageHighlights pages, PdfTextSelectionRange range) {
  final middle = <int, PdfPageText>{
    for (
      var page = range.start.text.pageNumber + 1;
      page < range.end.text.pageNumber;
      page++
    )
      page: ?pages.textOf(page),
  };
  return {
    for (final (:text, :start, :end) in PdfPageHighlights.selectedPages(
      range,
      middle,
    ))
      if (graphemeRangeCovering(text.fullText, start, end) case final selected?)
        for (final piece in pages.highlightsIn(text))
          if (piece.ownerPluginId == kMarkerHighlightOwner &&
              piece.range.start.grapheme < selected.end &&
              selected.start < piece.range.end.grapheme)
            piece.highlightId,
  };
}

/// הלחיצה כפי שתוספים רואים אותה: בלי סימוני המרקר, שהם של המשתמש.
({int page, List<PluginHighlight> highlights})? withoutMarkerPieces(
  ({int page, List<PluginHighlight> highlights})? clicked,
) {
  if (clicked == null) return null;
  final plugins = [
    for (final piece in clicked.highlights)
      if (piece.ownerPluginId != kMarkerHighlightOwner) piece,
  ];
  return plugins.isEmpty ? null : (page: clicked.page, highlights: plugins);
}
