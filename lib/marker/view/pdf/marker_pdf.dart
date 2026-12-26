import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/marker/view/reader/marker_toolbar_action.dart';
import 'package:otzaria/marker/view/widgets/marker_dialogs.dart'
    show markerQuote;
import 'package:otzaria/marker/view/widgets/marker_note_view.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/models/pdf_note_anchor.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/theme/marker_colors.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:pdfrx/pdfrx.dart';

/// סימוני המרקר בספר PDF: ציור מעל העמודים, טקסט העמודים לעיגון, ופריטי
/// התפריט. מקטע הוא עמוד, והעוגן הוא בטקסט שחולץ ממנו.
class MarkerPdfController {
  MarkerPdfController({
    required this.book,
    required this.viewer,
    required this.brightness,
    this.pageRef,
    this.copyAllowed,
    this.navigate,
  }) : uid = markerBookUidOf(book) {
    _listenable = MarkerBookCache.instance.listenable(book.title)
      ..addListener(_repaint);
    MarkerSettings.instance.addListener(_repaint);
    _byViewer[viewer] = this;
  }

  static final Expando<MarkerPdfController> _byViewer = Expando();

  /// הבקר של הצופה, לחלונית ההערות שמחזיקה רק את הצופה.
  static MarkerPdfController? of(PdfViewerController viewer) =>
      _byViewer[viewer];

  final PdfBook book;
  final String uid;
  final PdfViewerController viewer;
  final Brightness Function() brightness;

  /// מראה המקום של עמוד, לסימון שנוצר או מועבר אליו.
  final String? Function(int pageNumber)? pageRef;

  /// אם המסמך מתיר העתקה. סימון שומר את הטקסט, ולכן במסמך שאוסר העתקה
  /// אין סימון חדש ואין העברה של סימון לטקסט אחר.
  final bool Function()? copyAllowed;

  /// מעבר לנקודה בעמוד, כמו להערה אישית (כולל נעילת הכפולה בתצוגת ספר).
  final Future<void> Function(PdfNoteAnchor anchor)? navigate;
  late final Listenable _listenable;

  /// עמודים שטעינת הטקסט שלהם כבר בדרך מהציור.
  final Set<int> _loading = {};

  /// טקסט עמוד שכבר ביקש ציור. המטמון של pdfrx עשוי לפנות טקסט ולטעון אותו
  /// מחדש, ואז הבקשה חוזרת.
  final Expando<bool> _anchored = Expando();

  /// מלבני הסימונים בכל עמוד, ביחידות העמוד. מחושבים מחדש רק כשהציור של
  /// העמוד או הטקסט שלו מתחלפים; הטקסט אינו מוחזק כאן, כדי שהמטמון יפנה אותו.
  final Map<
    int,
    ({
      WeakReference<PdfPageText> text,
      List<PluginHighlight> pieces,
      List<List<PdfRect>> rects,
    })
  >
  _pageRects = {};
  bool _disposed = false;

  /// מתחיל לטעון את הסימונים, כדי שיצוירו כבר בפתיחת הספר.
  void preload() => MarkerBookCache.instance.ensureLoaded(
    book.title,
    uid,
    pdf: true,
  );

  void dispose() {
    _disposed = true;
    if (identical(_byViewer[viewer], this)) _byViewer[viewer] = null;
    _listenable.removeListener(_repaint);
    MarkerSettings.instance.removeListener(_repaint);
  }

  void _repaint() {
    if (!_disposed && viewer.isReady) viewer.invalidate();
  }

  /// טקסט העמודים המשותף לצופה (גם לבחירה ולהעתקה).
  PdfPageTextCache get _textCache =>
      PdfPageTextCache.forDocument(viewer.document);

  /// טקסט העמוד אם כבר חולץ ונבדק מולו.
  PdfPageText? textOf(int pageNumber) {
    if (!viewer.isReady) return null;
    final text = _textCache.get(pageNumber);
    return text != null && _anchored[text] == true ? text : null;
  }

  /// הסימונים בעמוד, ממוקמים בטקסט העמוד כפי שחולץ עכשיו.
  List<PluginHighlight> _pieces(int pageNumber) {
    final text = viewer.isReady ? _textCache.get(pageNumber) : null;
    return MarkerBookCache.instance.paint(
      bookTitle: book.title,
      bookUid: uid,
      sectionIndex: pageNumber,
      brightness: brightness(),
      pdf: true,
      sourceText: text == null ? null : () => text.fullText,
    );
  }

  /// `pagePaintCallbacks` של הצופה: שורה רציפה ומעוגלת כמו בספר טקסט, במיזוג
  /// שמשאיר את האותיות בצבען, כאילו הצבע מתחת לטקסט.
  void paint(ui.Canvas canvas, Rect pageRect, PdfPage page) {
    final number = page.pageNumber;
    final text = textOf(number);
    if (text == null) {
      // הסימונים ממוקמים בטקסט העמוד, ולכן טוענים אותו ומציירים כשהוא מוכן.
      if (_hasMarks(number) && _loading.add(number)) {
        unawaited(_loadText(page).whenComplete(() => _loading.remove(number)));
      }
      return;
    }
    final pieces = _pieces(page.pageNumber);
    if (pieces.isEmpty) return;
    final fragments = _rectsOf(page.pageNumber, text, pieces);
    final dark = brightness() == Brightness.dark;
    // עמוד בהיר: הכפלה צובעת את הנייר ומשאירה את הדיו שחור. עמוד כהה (הפוך):
    // מסך צובע את הרקע השחור ומשאיר את האותיות הבהירות.
    final blend = dark ? BlendMode.screen : BlendMode.multiply;
    for (var i = 0; i < pieces.length; i++) {
      final style = pieces[i].style;
      final color = Color(MarkerColor.argbOf(style.backgroundColor));
      final lines = [
        for (final line in markerPageLines(fragments[i]))
          line.toRectInDocument(page: page, pageRect: pageRect),
      ];
      for (final rect in lines) {
        final height = rect.height;
        if (style.underline) {
          final thickness = (height * 0.1).clamp(1.5, 4.0);
          canvas.drawRect(
            Rect.fromLTRB(
              rect.left,
              rect.bottom - thickness,
              rect.right,
              rect.bottom,
            ),
            Paint()..color = color,
          );
          continue;
        }
        final padded = Rect.fromLTRB(
          rect.left - height * 0.12,
          rect.top - height * 0.08,
          rect.right + height * 0.12,
          rect.bottom + height * 0.08,
        );
        final radius = Radius.circular(
          markerLineRadius(style.borderRadius, height),
        );
        final shape = RRect.fromRectAndRadius(padded, radius);
        if (style.markerMode == MarkerStyleMode.box.wireName) {
          canvas.drawRRect(
            shape,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = (height * 0.06).clamp(1.0, 3.0)
              ..color = color,
          );
        } else {
          canvas.drawRRect(
            shape,
            Paint()
              ..blendMode = blend
              // המיזוג כבר משאיר את האותיות בצבען, ולכן העמעום של מצב כהה
              // (שנועד לטקסט שמצויר מעל הצבע) אינו נחוץ כאן.
              ..color = MarkerColors.fill(
                color,
                dark
                    ? (style.opacity / MarkerColors.darkFillFactor).clamp(0, 1)
                    : style.opacity,
                Brightness.light,
              ),
          );
        }
      }
    }
  }

  /// מלבני השברים של כל חלק, ביחידות העמוד. מחושבים מחדש רק כשהציור של
  /// העמוד מתחלף (המטמון מחזיר אז רשימה חדשה), ולא בכל פריים.
  List<List<PdfRect>> _rectsOf(
    int pageNumber,
    PdfPageText text,
    List<PluginHighlight> pieces,
  ) {
    final cached = _pageRects[pageNumber];
    if (cached != null &&
        identical(cached.pieces, pieces) &&
        identical(cached.text.target, text)) {
      return cached.rects;
    }
    final rects = [
      for (final piece in pieces) _rects(text, piece.range).toList(),
    ];
    _pageRects[pageNumber] = (
      text: WeakReference(text),
      pieces: pieces,
      rects: rects,
    );
    return rects;
  }

  static Iterable<PdfRect> _rects(
    PdfPageText text,
    PluginTextRangeAnchor range,
  ) sync* {
    final length = text.fullText.length;
    final start = range.start.utf16.clamp(0, length);
    final end = range.end.utf16.clamp(start, length);
    if (end <= start) return;
    final pdfRange = PdfPageTextRange(pageText: text, start: start, end: end);
    for (final fragment in pdfRange.enumerateFragmentBoundingRects()) {
      yield fragment.bounds;
    }
  }

  bool _hasMarks(int pageNumber) => MarkerBookCache.instance
      .marksInSection(
        bookTitle: book.title,
        bookUid: uid,
        sectionIndex: pageNumber,
        pdf: true,
      )
      .isNotEmpty;

  /// טקסט העמוד מהמטמון המשותף, וציור מחדש כשהוא נטען לראשונה.
  Future<PdfPageText?> _loadText(PdfPage page) async {
    final number = page.pageNumber;
    // עמוד שעוד לא נטען מחזיר טקסט ריק, ועיגון מולו היה מסמן הכול כאבוד.
    if (_disposed || !viewer.isReady || !page.isLoaded) return null;
    final document = viewer.document;
    try {
      final text = await PdfPageTextCache.forDocument(document).load(page);
      if (_disposed ||
          !viewer.isReady ||
          !identical(viewer.document, document) ||
          text.fullText.isEmpty) {
        return null;
      }
      if (_anchored[text] != true) {
        // בלי סימונים טעונים אין מה לצייר, והטעינה תחזור בציור הבא.
        if (MarkerBookCache.instance.marksOf(book.title, uid, pdf: true) ==
            null) {
          return null;
        }
        // הסימונים ממוקמים בטקסט הזה בציור; כאן רק מבקשים אותו.
        _anchored[text] = true;
        _repaint();
      }
      return text;
    } catch (error) {
      debugPrint('Marker: reading PDF page $number text failed: $error');
      return null;
    }
  }

  /// טקסט העמוד, טוען אותו אם צריך; null כשהעמוד עוד לא נטען.
  Future<String?> pageText(int pageNumber) async =>
      viewer.isReady ? (await _pageText(pageNumber))?.fullText : null;

  /// אם יש עכשיו טקסט נבחר במסמך.
  bool get hasSelection =>
      viewer.isReady &&
      viewer.textSelectionDelegate.textSelectionPointRange != null;

  /// טיוטה מהבחירה הנוכחית, למשל להעברת סימון אליה; null בלי בחירה, או
  /// במסמך שאוסר העתקה.
  Future<MarkerDraft?> selectionDraft() async {
    if (!viewer.isReady || !(copyAllowed?.call() ?? true)) return null;
    final range = viewer.textSelectionDelegate.textSelectionPointRange;
    if (range == null) return null;
    return draftFromSelection(
      pageRef?.call(range.start.text.pageNumber),
      range: range,
    );
  }

  Future<PdfPageText?> _pageText(int pageNumber) async {
    if (!viewer.isReady) return null;
    final pages = viewer.document.pages;
    if (pageNumber < 1 || pageNumber > pages.length) return null;
    return _loadText(pages[pageNumber - 1]);
  }

  /// הטווחים שנבחרו בכל עמוד, ביחידות UTF-16 של טקסט העמוד.
  static List<({PdfPageText text, int start, int end})> _selectedRanges(
    PdfTextSelectionRange range,
    Map<int, PdfPageText> middle,
  ) {
    final first = range.start.text.pageNumber;
    final last = range.end.text.pageNumber;
    return [
      for (var page = first; page <= last; page++)
        if (page == first || page == last || middle[page] != null)
          (
            text: page == first
                ? range.start.text
                : page == last
                ? range.end.text
                : middle[page]!,
            start: page == first ? range.start.index : 0,
            end: page == last
                ? range.end.index + 1
                : (page == first
                      ? range.start.text.fullText.length
                      : middle[page]!.fullText.length),
          ),
    ];
  }

  /// טיוטה מהבחירה [range] (התפריט שומר אותה, כי היא עשויה להתנקות) או
  /// מהבחירה הנוכחית; null כשאין בחירה שאפשר לעגן.
  Future<MarkerDraft?> draftFromSelection(
    String? ref, {
    PdfTextSelectionRange? range,
  }) async {
    if (!viewer.isReady) return null;
    range ??= viewer.textSelectionDelegate.textSelectionPointRange;
    if (range == null) return null;
    final middle = <int, PdfPageText>{};
    for (
      var page = range.start.text.pageNumber + 1;
      page < range.end.text.pageNumber;
      page++
    ) {
      final text = await _pageText(page);
      if (text == null) return null;
      middle[page] = text;
    }
    const service = ReaderSelectionService();
    final segments = <MarkerSegment>[];
    for (final piece in _selectedRanges(range, middle)) {
      final full = piece.text.fullText;
      final graphemes = markerGraphemeRange(full, piece.start, piece.end);
      if (graphemes == null) continue;
      final anchor = service.buildRangeAnchor(
        text: full,
        startGrapheme: graphemes.start,
        endGrapheme: graphemes.end,
        layer: 'source',
        sourceTextHash: sha256.convert(utf8.encode(full)).toString(),
      );
      if (anchor == null || anchor.exactText.trim().isEmpty) continue;
      segments.add(
        MarkerSegment(sectionIndex: piece.text.pageNumber, range: anchor),
      );
    }
    if (segments.isEmpty) return null;
    return MarkerDraft(
      bookTitle: book.title,
      bookUid: uid,
      segments: segments,
      text: segments
          .map((segment) => segment.range.exactText)
          .join(' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim(),
      ref: ref,
      pdf: true,
      book: book,
    );
  }

  /// הסימונים הנראים מתחת לבחירה, בעמודים שהטקסט שלהם כבר ידוע.
  Set<String> _marksUnderSelection(PdfTextSelectionRange range) {
    final middle = <int, PdfPageText>{
      for (
        var page = range.start.text.pageNumber + 1;
        page < range.end.text.pageNumber;
        page++
      )
        page: ?textOf(page),
    };
    final touched = <String>{};
    for (final piece in _selectedRanges(range, middle)) {
      final graphemes = markerGraphemeRange(
        piece.text.fullText,
        piece.start,
        piece.end,
      );
      if (graphemes == null) continue;
      for (final paint in _pieces(piece.text.pageNumber)) {
        if (paint.range.start.grapheme < graphemes.end &&
            graphemes.start < paint.range.end.grapheme) {
          touched.add(paint.highlightId);
        }
      }
    }
    return touched;
  }

  /// הסימונים שנקודת הלחיצה [globalPosition] נופלת עליהם.
  List<MarkerHighlight> _marksAt(Offset globalPosition) {
    final local = viewer.globalToLocal(globalPosition);
    if (local == null) return const [];
    final hit = viewer.getPdfPageHitTestResult(
      local,
      useDocumentLayoutCoordinates: false,
    );
    if (hit == null) return const [];
    final number = hit.page.pageNumber;
    final text = textOf(number);
    if (text == null) return const [];
    final ids = <String>{};
    final page = hit.page;
    final pieces = _pieces(number);
    final rects = _rectsOf(number, text, pieces);
    // כמו בציור: השורות המאוחדות, בכיוון שבו העמוד מוצג.
    final point = hit.offset.toOffset(page: page);
    for (var i = 0; i < pieces.length; i++) {
      final lines = [
        for (final line in markerPageLines(rects[i])) line.toRect(page: page),
      ];
      if (lines.any((line) => line.inflate(1).contains(point))) {
        ids.add(pieces[i].highlightId);
      }
    }
    return [
      for (final mark in MarkerBookCache.instance.marksInSection(
        bookTitle: book.title,
        bookUid: uid,
        sectionIndex: number,
        pdf: true,
      ))
        if (ids.contains(mark.id)) mark,
    ];
  }

  /// מה שכפתור הסרגל תלוי בו.
  Listenable get toolbarListenable =>
      Listenable.merge([_listenable, MarkerSettings.instance]);

  /// כפתור המרקר בסרגל, כמו בספר טקסט.
  ActionButtonData? toolbarAction({required bool compact}) =>
      buildMarkerToolbarAction(
        bookTitle: book.title,
        bookUid: uid,
        compact: compact,
        pdf: true,
      );

  /// פריטי המרקר בתפריט ההקשר, מחושבים כשהוא נפתח ולפני שהתצוגה משתנה.
  /// [ref] — מראה המקום של עמוד; [openNotes] — לעריכת הערה בחלונית ההערות.
  List<AppContextMenuEntry> menuEntries({
    required BuildContext context,
    required Offset tapPosition,
    required bool hasSelection,
    required bool copyAllowed,
    required String? Function(int pageNumber) ref,
    bool Function()? isNotesPanelOpen,
    VoidCallback? openNotes,
  }) {
    try {
      return _menuEntries(
        context: context,
        tapPosition: tapPosition,
        hasSelection: hasSelection,
        copyAllowed: copyAllowed,
        ref: ref,
        isNotesPanelOpen: isNotesPanelOpen,
        openNotes: openNotes,
      );
    } catch (error) {
      // חריגה כאן הייתה מפילה את תפריט ההקשר כולו.
      debugPrint('Marker: PDF menu failed: $error');
      return const [];
    }
  }

  List<AppContextMenuEntry> _menuEntries({
    required BuildContext context,
    required Offset tapPosition,
    required bool hasSelection,
    required bool copyAllowed,
    required String? Function(int pageNumber) ref,
    bool Function()? isNotesPanelOpen,
    VoidCallback? openNotes,
  }) {
    final settings = MarkerSettings.instance;
    if (!viewer.isReady) return const [];
    final palette = settings.palette;
    void editNote(MarkerHighlight mark) =>
        _editNote(context, mark, isNotesPanelOpen, openNotes);
    if (hasSelection) {
      // ההגדרה מסתירה רק את הסימון מהבחירה; פעולות על סימון קיים נשארות.
      // הסימון שומר את הטקסט, ולכן אינו מוצע במסמך שאוסר העתקה.
      if (!settings.showInPdfMenu || !copyAllowed) return const [];
      final range = viewer.textSelectionDelegate.textSelectionPointRange;
      if (range == null) return const [];
      final page = range.start.text.pageNumber;
      final touched = _marksUnderSelection(range);
      return [
        AppContextMenuEntry.colorRow([
          for (final color in palette.menuColors)
            AppContextMenuColorAction(
              id: color.id,
              color: Color(color.argb),
              label: 'סימון ב${color.label}',
              onTap: () async => MarkerActions.instance.mark(
                await draftFromSelection(ref(page), range: range),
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
          ?markerNoteColorAction(
            context,
            touched,
            MarkerBookCache.instance.marksOf(book.title, uid, pdf: true) ??
                const [],
            editNote: editNote,
          ),
        ]),
      ];
    }
    final clicked = _marksAt(tapPosition);
    if (clicked.isEmpty) return const [];
    String? source(int page) => textOf(page)?.fullText;
    List<AppContextMenuEntry> actions(MarkerHighlight mark) =>
        markerActionEntries(context, mark, palette, source, editNote: editNote);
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

  /// עריכת ההערה של [mark] בעורך המשותף: בחלונית ההערות כשהיא פתוחה,
  /// ואחרת בחלון.
  void _editNote(
    BuildContext context,
    MarkerHighlight mark,
    bool Function()? isNotesPanelOpen,
    VoidCallback? openNotes,
  ) {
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

  /// נקודה בתחילת הסימון, למעבר אליו כמו להערה אישית; null כשטקסט העמוד
  /// אינו זמין.
  Future<PdfNoteAnchor?> anchorOf(MarkerHighlight mark) async {
    final segment = mark.segments.first;
    final number = segment.sectionIndex;
    final text = await _pageText(number);
    if (text == null || !viewer.isReady) return null;
    final page = viewer.document.pages[number - 1];
    final piece = _pieces(
      number,
    ).where((piece) => piece.highlightId == mark.id).firstOrNull;
    final rect = _rects(text, piece?.range ?? segment.range).firstOrNull;
    if (rect == null) return null;
    final swapped = page.rotation.index.isOdd;
    final width = swapped ? page.height : page.width;
    final height = swapped ? page.width : page.height;
    if (width <= 0 || height <= 0) return null;
    final x = (rect.left + rect.right) / 2 / width;
    final y = (rect.top + rect.bottom) / 2 / height;
    if (!x.isFinite || !y.isFinite) return null;
    return PdfNoteAnchor(
      pageNumber: number,
      x: x.clamp(0.0, 1.0),
      y: y.clamp(0.0, 1.0),
      documentId: pdfPersonalNoteDocumentId(book),
    );
  }

  /// מעבר לסימון בצופה. false כשאי אפשר, ואז המעבר הוא לעמוד בלבד.
  Future<bool> reveal(MarkerHighlight mark) async {
    final navigate = this.navigate;
    if (navigate == null || _disposed) return false;
    final anchor = await anchorOf(mark);
    if (anchor == null || _disposed) return false;
    await navigate(anchor);
    return true;
  }
}

/// טווח ה-grapheme שמכסה את [startUtf16]–[endUtf16] (לא כולל) ב-[text]. אות
/// שנבחרה חלקית — למשל בלי הניקוד שלה — נכללת כולה.
({int start, int end})? markerGraphemeRange(
  String text,
  int startUtf16,
  int endUtf16,
) {
  if (endUtf16 <= startUtf16) return null;
  var position = 0;
  var index = 0;
  int? start;
  int? end;
  for (final char in text.characters) {
    final next = position + char.length;
    if (start == null && next > startUtf16) start = index;
    if (position < endUtf16) end = index + 1;
    position = next;
    index++;
    if (position >= endUtf16 && start != null) break;
  }
  if (start == null || end == null || end <= start) return null;
  return (start: start, end: end);
}

/// רדיוס הפינות של שורה צבועה בגובה [height]. בשורה נמוכה מ-3 פיקסלים (זום
/// רחוק, ניקוד בשכבת הטקסט) הגבול העליון קטן מ-1, והגבלה רגילה הייתה נכשלת.
@visibleForTesting
double markerLineRadius(double borderRadius, double height) {
  final maxRadius = height / 3;
  if (maxRadius <= 1) return math.max(0, maxRadius);
  return (borderRadius * height / 18).clamp(1.0, maxRadius);
}

/// השורות של שברי טקסט בקואורדינטות העמוד, שבהן שורה אופקית, לפני הסיבוב
/// של התצוגה: בעמוד מסובב שורה מוצגת לאורך, ואיחוד אחרי הסיבוב היה שגוי.
@visibleForTesting
List<PdfRect> markerPageLines(Iterable<PdfRect> fragments) => [
  for (final line in markerLineRects([
    for (final f in fragments)
      Rect.fromLTRB(f.left, -f.top, f.right, -f.bottom),
  ]))
    PdfRect(line.left, -line.top, line.right, -line.bottom),
];

/// מאחד שברים זה לצד זה בגובה אחד לשורה, כולל הרווח שבין המילים; טור אחר
/// באותו גובה ומילה גבוהה בין שתי שורות נשארים נפרדים.
@visibleForTesting
List<Rect> markerLineRects(Iterable<Rect> fragments) {
  final lines = <Rect>[];
  bool sameLine(Rect a, Rect b) {
    final low = math.min(a.height, b.height);
    final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
    if (overlap < low * 0.5) return false;
    if ((a.center.dy - b.center.dy).abs() > low * 0.5) return false;
    final gap = math.max(a.left, b.left) - math.min(a.right, b.right);
    return gap < math.max(a.height, b.height) * 3;
  }

  for (final fragment in fragments) {
    if (fragment.isEmpty) continue;
    final index = lines.indexWhere((line) => sameLine(line, fragment));
    if (index < 0) {
      lines.add(fragment);
    } else {
      lines[index] = lines[index].expandToInclude(fragment);
    }
  }
  return lines;
}
