import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:otzaria/printing/printing_footer.dart';
import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/reading_layout.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/printing/commentary_print_builder.dart';
import 'package:otzaria/printing/commentary_print_markers.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/printing/serial_latest_runner.dart';
import 'package:otzaria/printing/printing_helpers.dart';
import 'package:otzaria/printing/pdf_sheet_composer.dart';
import 'package:otzaria/printing/print_choices.dart';
import 'package:otzaria/printing/print_pdf_source.dart';
import 'package:otzaria/printing/pdf_file_stream.dart';
import 'package:otzaria/printing/pdf_file_cleanup.dart';
import 'package:otzaria/printing/print_pdf_file_cache.dart';
import 'package:otzaria/printing/print_layout_queue.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/printing/print_preview_controller.dart';
import 'package:opentype_shaper/opentype_shaper.dart';
import 'package:otzaria/printing/shaped_text/pdf_shaped_font.dart';
import 'package:otzaria/printing/shaped_text/shaper_font_scope.dart';
import 'package:otzaria/printing/shaped_text/shaped_text_layout.dart';
import 'package:otzaria/printing/shaped_text/shaped_text_widget.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/printing/commentary_print_limit.dart';
import 'package:otzaria/printing/safer_print_service.dart';
import 'package:otzaria/printing/view/slow_preview_hint.dart';
import 'package:otzaria/printing/word_export_service.dart';
import 'package:otzaria/utils/file/save_file_with_extension.dart';
import 'package:otzaria/utils/file/desktop_save_target.dart';
import 'package:otzaria/utils/file/file_picker_directory_history.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/utils/file/atomic_file_publication.dart';
import 'package:otzaria/utils/file/mobile_pdf_export_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/lists/filter_chips_widget.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:pdf/pdf.dart' hide PdfDocument;
import 'package:pdf/widgets.dart' as pw;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/printing/view/widgets/printing_widgets.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';

enum _AnchorKind { header, altHeader, line }

/// A source borrowed by one preview or output operation. Generated files stay
/// alive until their final borrower has closed all native documents.
class _PrintBaseLease {
  const _PrintBaseLease(this.source, [this._release]);

  final PrintPdfSource source;
  final Future<void> Function()? _release;

  Future<void> dispose() => _release?.call() ?? Future<void>.value();
}

typedef _CommentatorProtection = ({String title, BookProtection policy});

/// Captured before opening the target chooser; preview metadata arriving later
/// must not change the requested range or sheet arrangement.
typedef _PdfFileExport = ({
  PdfPageFormat format,
  PdfPageFormat sheetFormat,
  int pagesPerSheet,
  int startPage,
  int? endPage,
  bool hasPageRange,
  String signature,
});

/// פריסת מסך ההדפסה: התצוגה המקדימה, ולצידה חלונית ההגדרות ברוחב קבוע עם
/// שורת הפעולות. במסך צר החלונית היא החצי התחתון, כדי שהתצוגה לא תתכווץ.
class _PrintLayout extends StatelessWidget {
  const _PrintLayout({
    required this.narrow,
    required this.preview,
    required this.settings,
    required this.footer,
    required this.settingsEnabled,
  });

  final bool narrow;
  final Widget preview;
  final List<Widget> settings;
  final Widget footer;
  final bool settingsEnabled;

  @override
  Widget build(BuildContext context) {
    final pane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: IgnorePointer(
            ignoring: !settingsEnabled,
            child: ExcludeFocus(
              excluding: !settingsEnabled,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: settings,
                ),
              ),
            ),
          ),
        ),
        footer,
      ],
    );
    return Flex(
      direction: narrow ? Axis.vertical : Axis.horizontal,
      children: [
        Expanded(flex: narrow ? 5 : 1, child: preview),
        narrow
            ? Expanded(flex: 6, child: pane)
            : SizedBox(width: 320, child: pane),
      ],
    );
  }
}

/// נקודת קצה לטווח ההדפסה — כותרת, כותרת משנה, או מספר שורה.
/// שתי נקודות הקצה (התחלה/עד) עצמאיות בסוגן, כך שניתן להתחיל בכותרת ולסיים בשורה.
@immutable
class _RangeAnchor {
  final _AnchorKind kind;
  final int index;
  const _RangeAnchor(this.kind, this.index);

  @override
  bool operator ==(Object other) =>
      other is _RangeAnchor && other.kind == kind && other.index == index;

  @override
  int get hashCode => Object.hash(kind, index);
}

/// מדיניות השימוש החוזר ב-PDF שמופק באמצעות callback.
enum PrintPdfOverrideCache { reusable, perRequest }

class PrintingScreen extends StatefulWidget {
  final Future<String> data;
  final Future<Uint8List> Function(PdfPageFormat format)? createPdfOverride;

  /// כמו [createPdfOverride], ומציג במסך את השוליים ומעביר אותם ליצירה.
  /// [isCancelled] נעשה true כשהתצוגה המקדימה הוחלפה או שהמסך נסגר.
  final Future<Uint8List> Function(
    PdfPageFormat format,
    double pageMargin,
    bool Function() isCancelled,
  )?
  createPdfOverrideWithMargin;
  final PrintPdfOverrideCache pdfOverrideCache;

  /// מצלם גרסת נתונים לפלט ובודק אותה לפני מסירה למדפסת או ליעד השמירה.
  final Future<void Function()> Function()? capturePdfOutputValidity;

  /// קובץ קיים נפתח ישירות; בתים מלאים נקראים רק כשיעד הפלט דורש אותם.
  final String? pdfFilePath;
  final MobilePdfExportService? mobileExportService;
  final String bookId;
  final TextBook? book;
  final List<Link> links;
  final List<String> activeCommentators;

  /// כשמסופק, מאפשר בחירת מפרשים במסך בלי לשנות את בחירת הקורא.
  final List<String>? availableCommentators;

  /// כולל את המפרשים מיד כשמסלול צילום מוגבל עובר להדפסת שורות מקור.
  final bool initialIncludeCommentaries;

  /// הספר נקרא גם כטקסט רציף בקורא; מציג במסך את מתג "טקסט רציף".
  final bool supportsContinuousText;

  /// מצב המתג בפתיחה — כמו התצוגה בקורא באותו רגע.
  final bool initialContinuousText;
  final bool removeNikud;
  final bool removeTaamim;

  /// פרופיל גוף הספר בערוץ הייצוא. מתגי הניקוד והטעמים במסך גוברים עליו.
  final TextDisplayProfile? displayProfile;

  /// פרופיל המפרשים בערוץ הייצוא, כולל עקיפות הספר והכרטיסייה.
  final TextDisplayProfile? commentaryDisplayProfile;
  final int startLine;

  /// סוף טווח ההדפסה ההתחלתי (בלעדי). כשמסופק — הטווח [startLine]..[endLine]
  /// מסומן מראש (למשל מ-`reader.printRange` של תוסף), במקום הכותרת שסביב
  /// השורה הנראית.
  final int? endLine;
  final List<TocEntry> tableOfContents;
  final int? initialPage;
  final bool isBookView;
  final List<PdfOutlineNode> pdfOutline;

  /// בלוקים מוכנים מראש להדפסה (למשל מכרטיסיית המפרשים). כשמסופק — מסך ההדפסה
  /// מדפיס אותם ישירות, ללא בחירת טווח שורות/כותרות והכללת מפרשים.
  final List<PrintBlock>? prebuiltBlocks;

  /// שומר מעברי שורה מכוונים בתוך בלוק מוכן בפלט PDF.
  final bool preservePrebuiltLineBreaks;

  /// כותרת המסמך (שם הספר) כשמשתמשים ב-[prebuiltBlocks].
  final String? documentTitle;

  /// הגבלת המו"ל על התוכן. null — נקבעת לפי [book], אם סופק.
  final BookProtection? protection;
  const PrintingScreen({
    super.key,
    required this.data,
    this.createPdfOverride,
    this.createPdfOverrideWithMargin,
    this.pdfOverrideCache = PrintPdfOverrideCache.reusable,
    this.capturePdfOutputValidity,
    this.pdfFilePath,
    this.mobileExportService,
    required this.bookId,
    this.book,
    this.links = const [],
    this.activeCommentators = const [],
    this.availableCommentators,
    this.initialIncludeCommentaries = false,
    this.supportsContinuousText = false,
    this.initialContinuousText = false,
    this.startLine = 0,
    this.endLine,
    this.removeNikud = false,
    this.removeTaamim = false,
    this.displayProfile,
    this.commentaryDisplayProfile,
    this.tableOfContents = const [],
    this.initialPage,
    this.isBookView = false,
    this.pdfOutline = const [],
    this.prebuiltBlocks,
    this.preservePrebuiltLineBreaks = false,
    this.documentTitle,
    this.protection,
  }) : assert(
         (createPdfOverride == null && createPdfOverrideWithMargin == null) ||
             pdfFilePath == null,
       ),
       assert(createPdfOverride == null || createPdfOverrideWithMargin == null);

  /// בבדיקות: מקבל את בלוקי הטקסט שנבנו לטווח ההדפסה.
  @visibleForTesting
  static void Function(List<Map<String, String>> blocks)? debugOnPrintBlocks;

  @visibleForTesting
  static PersonalNotesLoader? debugLoadPersonalNotes;

  /// Completes after currently queued native printing work, including disposal.
  /// Widget tests must unmount their screens before awaiting this barrier.
  @visibleForTesting
  static Future<void> get debugRasterIdle async {
    await Future.wait<void>([
      ?_PrintingScreenState._rasterLock,
      ?PrintLayoutQueue.idle,
      ..._PrintingScreenState._fileCleanups,
    ]);
  }

  @override
  State<PrintingScreen> createState() => _PrintingScreenState();
}

class _PrintingScreenState extends State<PrintingScreen> {
  bool get _isPdfSource =>
      widget.pdfFilePath != null ||
      widget.createPdfOverride != null ||
      widget.createPdfOverrideWithMargin != null;

  Future<Uint8List> Function(PdfPageFormat format)? _pdfOverride(
    bool Function() isCancelled,
  ) {
    final withMargin = widget.createPdfOverrideWithMargin;
    if (withMargin == null) return widget.createPdfOverride;
    final margin = pageMargin;
    return (format) => withMargin(format, margin, isCancelled);
  }

  /// מתחת לרוחב הזה פאנל ההגדרות עובר מתחת לתצוגה המקדימה.
  bool _isNarrowLayout(BuildContext context) =>
      MediaQuery.sizeOf(context).width < _narrowLayoutBelow;

  static const double _narrowLayoutBelow = 760;

  double fontSize = 15.0;
  String fontName =
      AppFonts.fontPaths.keys.first; // ברירת מחדל - הגופן הראשון ברשימה
  Future<void>? _rememberedFontReady;
  late int startLine;
  late int endLine;
  late final _preview = PrintPreviewController(
    serialize: (action) => _withRasterLock(action),
  );

  /// controller ל-ScrollablePositionedList של התצוגה — מאפשר גם scrollbar
  /// (דרך [ScrollablePositionedListScrollbar]) וגם קפיצה לעמוד לפי אינדקס.
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _itemPositionsListener =
      ItemPositionsListener.create();
  final ItemPositionsListener _thumbnailPositionsListener =
      ItemPositionsListener.create();

  /// תצוגת תמונות מוקטנות של כל הדפים (לחיצה מנווטת לעמוד).
  bool _showThumbnails = false;

  /// האינדקס (0-based) של הדף הראשון הנראה כעת — לעדכון בורר "מעבר לדף".
  int _currentPreviewItem = 0;
  late Future<String> _dataFuture;
  pw.PageOrientation orientation = pw.PageOrientation.portrait;
  PdfPageFormat format = PdfPageFormat.a4;
  double pageMargin = 20.0;

  int _pagesPerSheet = 1;

  // טווח עמודים ב-PDF
  int _totalPdfPages = 0;
  int _pdfStartPage = 1;
  int _pdfEndPage = 0; // 0 = כל העמודים
  int _renderGeneration = 0; // מונה שביטול renders ישנים
  // נעילה סדרתית של פעולות pdfrx: שני openData במקביל תוקעים את הספרייה.
  static Future<void>? _rasterLock;
  static final _fileCleanups = <Future<void>>{};
  final _basePdfFiles = PrintPdfFileCache();
  _PrintBaseLease? _previewBaseLease;
  // הסדרת התצוגות המקדימות: render כבד אחד בכל רגע, ודילוג על render שהתיישן
  // בזמן ההמתנה בתור, כדי ששינויי פרמטרים עוקבים לא יריצו במקביל מספר יצירות
  // base PDF / רסטור ניקוד / isolate שמציפים את המעבד.
  final SerialLatestRunner<bool> _previewRunner = SerialLatestRunner<bool>();
  Map<int, String> _pageLabels = {};

  String _labelForPage(int pageNumber) =>
      labelForPdfPage(_pageLabels, pageNumber);

  bool _includeCommentaries = false;
  bool _includeCommentaryMarkers = false;
  late List<String> _selectedCommentators;
  bool _includePersonalNotes = false;
  late bool _continuousText;

  final Map<String, String> _commentaryContentCache = {};

  /// כגודל הקבוצה של DbReadWorker.batched: קבוצה אחת בכל פעם אצל ה-worker.
  static const _commentaryLoadBatch = 64;
  List<PersonalNote>? _personalNotesCache;
  Future<List<PersonalNote>>? _pendingPersonalNotes;

  /// עבודת הדפסה בתהליך: ציור והעברה למדפסת יכולים לקחת דקות.
  String? _printProgress;
  bool get _isPrinting => _printProgress != null;
  bool _destinationActionPending = false;
  PdfExportCancellationToken? _exportCancellation;
  MobilePdfExportOperation? _mobileExport;
  MobilePdfExportService get _mobileExports =>
      widget.mobileExportService ?? MobilePdfExportService.instance;
  Timer? _previewRefreshTimer;

  // נקודות הקצה של טווח ההדפסה — כל אחת עצמאית בסוגה (כותרת/כותרת משנה/שורה).
  _RangeAnchor? _startAnchor;
  _RangeAnchor? _endAnchor;
  List<TocEntry> _flatHeaders = [];
  List<TocEntry> _flatAltHeaders = [];

  // מטמון פריטי התפריט (כותרות + כותרות משנה + שורות) — נבנה פעם אחת כדי
  // לא לבנות אלפי פריטי שורה בכל build.
  List<AppMenuEntry<_RangeAnchor>>? _anchorEntries;

  // הגדרות ניקוד וטעמים - ברירת מחדל לפי תצוגת הספר
  late bool _removeNikud;
  late bool _removeTaamim;

  // שמות הקודש להדפסה הזו בלבד — ברירת המחדל מפרופיל ערוץ הייצוא.
  late HolyNameDisplay _holyName;
  late DivineNamesDisplay _divineNamesDisplay;
  DivineNameSpans _divineNames = DivineNameSpans.empty;
  BookNotes _bookNotes = BookNotes.empty;

  // הפלט נבנה רק אחרי הטעינה — אחרת הדפסה מהירה יוצאת בלי ההחלפה וההערות.
  late final Future<void> _divineNamesReady;

  // יעד ההדפסה הנבחר (הדפסה/PDF/Word) — נשמר כעדיפות לפעמים הבאות.
  static const _destinationKey = 'key-print-destination';
  late _PrintDestination _destination;

  bool get _supportsWord =>
      !_isPdfSource && _exportProtection.allowsEditableExport;

  bool get _supportsPdf => _exportProtection.allowsPdfExport;

  BookProtection _mainProtection = BookProtection.none;
  final _commentatorProtection = <String, _CommentatorProtection>{};
  late final Future<void> _protectionReady;

  Iterable<MapEntry<String, _CommentatorProtection>>
  get _includedCommentatorProtection sync* {
    if (widget.prebuiltBlocks != null || !_includeCommentaries) return;
    for (final entry in _commentatorProtection.entries) {
      if (_selectedCommentators.contains(entry.value.title)) yield entry;
    }
  }

  /// ההגבלה המחמירה מבין הספר והמפרשים שנכללים בפלט — קובעת את יעדי השמירה.
  BookProtection get _exportProtection {
    var result = _mainProtection;
    for (final entry in _includedCommentatorProtection) {
      result = result.strictest(entry.value.policy);
    }
    return result;
  }

  /// סוף הטווח (בלעדי) אחרי מגבלת ההדפסה של הספר עצמו; מפרש מוגבל נחתך
  /// בנפרד, בקטעים שלו.
  int _limitPrintEnd(int start, int end) =>
      _mainProtection.limitPrintEnd(start, end);

  /// לכל ספר יעד יש מכסה נפרדת, גם כששתי מהדורות חולקות אותה כותרת.
  String get _printLimitsKey => jsonEncode([
    _mainProtection.maxPrintSegments,
    for (final key
        in (_includedCommentatorProtection
            .where((entry) => entry.value.policy.maxPrintSegments != null)
            .map((entry) => entry.key)
            .toList()
          ..sort()))
      [key, _commentatorProtection[key]!.policy.maxPrintSegments],
  ]);

  bool get _anyIncludedCommentatorLimited => _includedCommentatorProtection.any(
    (entry) => entry.value.policy.maxPrintSegments != null,
  );

  Future<void> _loadProtection() async {
    final repository = BookProtectionRepository.instance;
    final book = widget.book;
    final main =
        widget.protection ??
        (book == null ? BookProtection.none : await repository.forBook(book));
    final commentators =
        widget.prebuiltBlocks == null && widget.links.isNotEmpty
        ? await _readCommentaryProtection(widget.links)
        : const <String, _CommentatorProtection>{};
    if (!mounted) return;
    final started = _renderGeneration > 0;
    final before = (startLine, endLine, _printLimitsKey);
    setState(() {
      _mainProtection = main;
      _commentatorProtection.addAll(_mergeCommentaryProtection(commentators));
      _syncDestinationWithProtection();
    });
    if (!_isPdfSource && widget.prebuiltBlocks == null) {
      await _applyCurrentRange();
      // תצוגה שטרם החלה תיבנה עם ההגבלות; שהחלה — רק אם הפלט משתנה.
      if (mounted &&
          started &&
          before != (startLine, endLine, _printLimitsKey)) {
        _refreshPreview();
      }
    }
  }

  /// מחזיר את היעד ליעד מותר כשיעד נחסם (למשל בהכללת מפרש מוגבל).
  void _syncDestinationWithProtection() {
    if (_destination == _PrintDestination.word && !_supportsWord) {
      _destination = _supportsPdf
          ? _PrintDestination.pdf
          : _PrintDestination.printer;
    }
    if (_destination == _PrintDestination.pdf && !_supportsPdf) {
      _destination = _PrintDestination.printer;
    }
  }

  /// מחיל את הבחירות של ההדפסה הקודמת; ערך שאינו תקף עוד (גופן שהוסר, ערך
  /// מחוץ לטווח) נשאר בברירת המחדל. מתגי הטקסט — רק כשהם מוצגים במסך.
  void _applyRememberedChoices() {
    final choices = PrintChoices.load();
    final font = choices.font;
    if (font != null && !_isPdfSource) {
      if (fontNames.containsKey(font)) {
        fontName = font;
      } else if (!AppFonts.systemFontsReady) {
        // גופן מותקן עשוי עדיין להיעדר מהרשימה בזמן הסריקה ברקע.
        _rememberedFontReady = _restoreRememberedFont(font);
      }
    }
    final size = choices.fontSize;
    if (size != null && size >= 10 && size <= 50) fontSize = size;
    final margin = choices.margin;
    final minMargin = widget.createPdfOverrideWithMargin != null ? 0 : 10;
    if (margin != null && margin >= minMargin && margin <= 100) {
      pageMargin = margin;
    }
    for (final entry in formats.entries) {
      if (entry.value == choices.pageFormat) format = entry.key;
    }
    orientation =
        pw.PageOrientation.values.asNameMap()[choices.orientation] ??
        orientation;
    if (const [1, 2, 4].contains(choices.pagesPerSheet)) {
      _pagesPerSheet = choices.pagesPerSheet!;
    }
    if (_isPdfSource || widget.prebuiltBlocks != null) return;
    // הדפסה מצורת הדף נפתחת עם מפרשים גם כשבהדפסה הרגילה הם כבויים.
    _includeCommentaries =
        _includeCommentaries || (choices.includeCommentaries ?? false);
    _includeCommentaryMarkers = choices.includeCommentaryMarkers ?? false;
    _includePersonalNotes = choices.includePersonalNotes ?? false;
  }

  Future<void> _restoreRememberedFont(String font) async {
    await AppFonts.warmUpSystemFontsCache();
    if (!mounted || _rememberedFontReady == null) return;
    _rememberedFontReady = null;
    if (fontNames.containsKey(font)) setState(() => fontName = font);
  }

  void _setDestination(_PrintDestination value) {
    setState(() => _destination = value);
    Settings.setValue<int>(_destinationKey, value.index);
  }

  @override
  void initState() {
    super.initState();
    _selectedCommentators = List.of(widget.activeCommentators);
    _includeCommentaries = widget.initialIncludeCommentaries;
    _continuousText =
        widget.supportsContinuousText && widget.initialContinuousText;
    _dataFuture = widget.data;
    startLine = widget.startLine;
    endLine = startLine;
    _itemPositionsListener.itemPositions.addListener(_onPreviewScroll);
    _thumbnailPositionsListener.itemPositions.addListener(_onThumbnailScroll);

    // יעד ההדפסה השמור — נופל ל-Word ל-PDF כשלא נתמך במצב הנוכחי.
    final savedDestination = Settings.getValue<int>(_destinationKey);
    _destination =
        _PrintDestination.values[(savedDestination ??
                _PrintDestination.printer.index)
            .clamp(0, _PrintDestination.values.length - 1)];
    if (_destination == _PrintDestination.word && !_supportsWord) {
      _destination = _PrintDestination.pdf;
    }
    _applyRememberedChoices();
    _protectionReady = _loadProtection();

    // אתחול הגדרות ניקוד וטעמים לפי תצוגת הספר
    final profile =
        widget.displayProfile ??
        (widget.prebuiltBlocks != null
            ? widget.commentaryDisplayProfile
            : null);
    _removeNikud = profile?.removeNikud ?? widget.removeNikud;
    _removeTaamim = profile?.removeTeamim ?? widget.removeTaamim;
    final exportProfile = _exportProfile;
    _holyName = exportProfile.holyName;
    _divineNamesDisplay = exportProfile.divineNames;
    _divineNamesReady = Future.wait([_loadDivineNames(), _loadBookNotes()]);
    // כשל (למשל בהערות) מכשיל את יצירת המסמך שממתינה לו, לא כשגיאה לא-מטופלת.
    _divineNamesReady.then<void>((_) {}, onError: (Object _) {});

    // במצב PDF חיצוני (כמו "צורת הדף") אין טווח שורות/כותרות.
    if (_isPdfSource) {
      _flatHeaders = const [];
      _pageLabels = buildPdfPageLabels(widget.pdfOutline);
      if (widget.initialPage != null) {
        _pdfStartPage = widget.initialPage!;
        _pdfEndPage = widget.isBookView
            ? widget.initialPage! + 1
            : widget.initialPage!;
      }
      _renderPreview();
      return;
    }

    // מצב בלוקים מוכנים (כרטיסיית מפרשים): אין טווח שורות/כותרות.
    if (widget.prebuiltBlocks != null) {
      _flatHeaders = const [];
      _renderPreview();
      return;
    }

    // יצירת רשימה שטוחה של כל הכותרות
    _flatHeaders = _flattenHeaders(widget.tableOfContents);

    // ברירת המחדל היא הכותרת האחרונה שלפני השורה הנראית (ועד סוף אותה כותרת);
    // בלי כותרות — טווח שורות מסביב לשורה הראשונה הנראית.
    if (widget.endLine != null) {
      // טווח מפורש: עוגני שורות עד שידוע אורך הספר, ואז כותרות כשהן תואמות
      // בדיוק (_resolveRequestedRange).
      _startAnchor = _RangeAnchor(_AnchorKind.line, widget.startLine);
      _endAnchor = _RangeAnchor(
        _AnchorKind.line,
        max(widget.startLine, widget.endLine! - 1),
      );
    } else if (_flatHeaders.isNotEmpty) {
      final lastHeader = findLastHeaderIndexAtOrBefore(
        _flatHeaders,
        widget.startLine,
      );
      _startAnchor = _RangeAnchor(_AnchorKind.header, lastHeader);
      _endAnchor = _RangeAnchor(_AnchorKind.header, lastHeader);
    } else {
      _startAnchor = _RangeAnchor(_AnchorKind.line, widget.startLine);
      _endAnchor = _RangeAnchor(_AnchorKind.line, widget.startLine + 2);
    }

    _initPreviewRange();
    _loadAltHeaders();
  }

  @override
  void didUpdateWidget(covariant PrintingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final commentatorsChanged = !listEquals(
      oldWidget.activeCommentators,
      widget.activeCommentators,
    );
    if (commentatorsChanged) {
      _selectedCommentators = List.of(widget.activeCommentators);
    }
    if (oldWidget.pdfFilePath != widget.pdfFilePath ||
        oldWidget.createPdfOverride != widget.createPdfOverride ||
        oldWidget.createPdfOverrideWithMargin !=
            widget.createPdfOverrideWithMargin ||
        oldWidget.pdfOverrideCache != widget.pdfOverrideCache ||
        (!_isPdfSource && oldWidget.data != widget.data) ||
        oldWidget.prebuiltBlocks != widget.prebuiltBlocks ||
        oldWidget.preservePrebuiltLineBreaks !=
            widget.preservePrebuiltLineBreaks ||
        oldWidget.bookId != widget.bookId ||
        oldWidget.documentTitle != widget.documentTitle ||
        commentatorsChanged) {
      _dataFuture = widget.data;
      _cachedBasePdf = null;
      _cachedBaseKey = null;
      _pendingBasePdfs.clear();
      _basePdfFiles.invalidate();
      _cancelFileExport();
      _anchorEntries = null;
      _totalPdfPages = 0;
      if (_isPdfSource) {
        _pdfStartPage = widget.initialPage ?? 1;
        _pdfEndPage = widget.initialPage == null
            ? 0
            : widget.initialPage! + (widget.isBookView ? 1 : 0);
        _refreshPreview(immediate: true);
      } else {
        _renderGeneration++;
        _preview.reset(pagesPerSheet: _pagesPerSheet);
        _releasePreviewBase();
        _initPreviewRange();
      }
    }
  }

  /// ממיר את הטווח המפורש ([PrintingScreen.endLine]) לעוגני כותרות כשהוא
  /// מתחיל ומסתיים בדיוק בגבולות כותרות — כך שבחירת הטווח במסך נראית כמו
  /// בחירה ידנית. אחרת נשארים עוגני השורות.
  bool _requestedRangeResolved = false;

  Future<void> _resolveRequestedRange() async {
    final endLine = widget.endLine;
    if (endLine == null || _requestedRangeResolved || _flatHeaders.isEmpty) {
      return;
    }
    _requestedRangeResolved = true;
    final totalLines = await _totalLineCount();
    final match = matchHeaderRange(
      _flatHeaders,
      widget.startLine,
      endLine,
      totalLines,
    );
    if (match.start != null) {
      _startAnchor = _RangeAnchor(_AnchorKind.header, match.start!);
    }
    if (match.end != null) {
      _endAnchor = _RangeAnchor(_AnchorKind.header, match.end!);
    }
  }

  Future<void> _initPreviewRange() async {
    await _resolveRequestedRange();
    await _applyCurrentRange();
    if (mounted) {
      setState(() {});
    }
    _renderPreview();
  }

  final _lineCounts = LineCountCache();

  Future<int> _totalLineCount() async => _lineCounts.of(await _dataFuture);

  Future<void> _applyCurrentRange() async {
    final totalLines = await _totalLineCount();
    if (!mounted) return;

    final s = _anchorStartLine(_startAnchor, totalLines);
    final e = _anchorEndLine(_endAnchor, totalLines);
    // מצב PDF/בלוקים — אין עוגנים, משאירים את הטווח כפי שהוא (מוגבל לגבולות).
    if (s == null || e == null) {
      startLine = startLine.clamp(0, totalLines);
      endLine = endLine.clamp(startLine, totalLines);
      return;
    }
    startLine = s.clamp(0, totalLines);
    endLine = _limitPrintEnd(startLine, e.clamp(startLine, totalLines));
  }

  /// שורת ההתחלה של עוגן: כותרת/כותרת משנה → שורת הכותרת; שורה → השורה עצמה.
  int? _anchorStartLine(_RangeAnchor? anchor, int totalLines) {
    if (anchor == null) return null;
    switch (anchor.kind) {
      case _AnchorKind.header:
        if (_flatHeaders.isEmpty) return null;
        return _flatHeaders[anchor.index.clamp(0, _flatHeaders.length - 1)]
            .index;
      case _AnchorKind.altHeader:
        if (_flatAltHeaders.isEmpty) return null;
        return _flatAltHeaders[anchor.index.clamp(
              0,
              _flatAltHeaders.length - 1,
            )]
            .index;
      case _AnchorKind.line:
        return anchor.index;
    }
  }

  /// שורת הסיום (בלעדית) של עוגן: כותרת → סוף הסעיף שלה, כולל תתי-הכותרות;
  /// שורה → השורה שאחריה, כך שהשורה הנבחרת נכללת.
  int? _anchorEndLine(_RangeAnchor? anchor, int totalLines) {
    if (anchor == null) return null;
    switch (anchor.kind) {
      case _AnchorKind.header:
        if (_flatHeaders.isEmpty) return null;
        final i = anchor.index.clamp(0, _flatHeaders.length - 1);
        return headerSectionEndLine(_flatHeaders, i, totalLines);
      case _AnchorKind.altHeader:
        if (_flatAltHeaders.isEmpty) return null;
        final i = anchor.index.clamp(0, _flatAltHeaders.length - 1);
        return headerSectionEndLine(_flatAltHeaders, i, totalLines);
      case _AnchorKind.line:
        return anchor.index + 1;
    }
  }

  Future<void> _loadAltHeaders() async {
    final book = widget.book;
    if (_isPdfSource || book == null) return;
    try {
      final structures = await DatabaseLibraryProvider.instance
          .getAlternativeStructuresForBook(book);
      if (structures.isEmpty || !mounted) return;

      // שימוש ב-structure הראשון בלבד - ריבוי structures מערבב ערכים
      final rows = await DatabaseLibraryProvider.instance
          .getAltTocEntriesWithLineIndex(
            structures.first.id,
            source: structures.first.source,
          );
      if (!mounted) return;

      final altEntries = buildAltHeaderEntries(rows);
      if (altEntries.isEmpty) return;

      final lastAlt = findLastHeaderIndexAtOrBefore(
        altEntries,
        widget.startLine,
      );
      setState(() {
        _flatAltHeaders = altEntries;
        _anchorEntries = null; // נבנה מחדש עם כותרות המשנה
        // בלי ניווט רגיל — ברירת המחדל היא כותרות המשנה.
        if (_flatHeaders.isEmpty && widget.endLine == null) {
          _startAnchor = _RangeAnchor(_AnchorKind.altHeader, lastAlt);
          _endAnchor = _RangeAnchor(_AnchorKind.altHeader, lastAlt);
          _updateRangeFromAnchors();
        }
      });
    } catch (e) {
      debugPrint('Error loading alt headers for printing: $e');
    }
  }

  /// מעדכן את טווח השורות מהעוגנים ומרענן את התצוגה המקדימה.
  void _updateRangeFromAnchors() async {
    await _applyCurrentRange();
    if (!mounted) return;
    _refreshPreview(immediate: true);
    setState(() {});
  }

  @override
  void dispose() {
    _renderGeneration++;
    _previewRefreshTimer?.cancel();
    _itemPositionsListener.itemPositions.removeListener(_onPreviewScroll);
    _thumbnailPositionsListener.itemPositions.removeListener(
      _onThumbnailScroll,
    );
    _preview.dispose();
    _releasePreviewBase();
    _cancelFileExport();
    _exportCancellation?.dispose();
    _trackFileCleanup(_basePdfFiles.dispose());
    _cachedBasePdf = null;
    _pendingBasePdfs.clear();
    super.dispose();
  }

  static void _trackFileCleanup(Future<void> cleanup) {
    _fileCleanups.add(cleanup);
    unawaited(
      cleanup.then<void>(
        (_) {
          _fileCleanups.remove(cleanup);
        },
        onError: (Object error, StackTrace stack) {
          _fileCleanups.remove(cleanup);
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'printing',
              context: ErrorDescription('while releasing a temporary PDF'),
            ),
          );
        },
      ),
    );
  }

  void _releasePreviewBase() {
    final previous = _previewBaseLease;
    _previewBaseLease = null;
    if (previous != null) {
      // stop/reset has already removed the source from the controller. Work
      // queued earlier must finish closing PDFium before its file is removed.
      _trackFileCleanup(_withRasterLock(previous.dispose, 'source-release'));
    }
  }

  Set<int> _visibleSheets(ItemPositionsListener listener) => listener
      .itemPositions
      .value
      .where((p) => p.itemTrailingEdge > 0 && p.itemLeadingEdge < 1)
      .map((p) => p.index)
      .toSet();

  void _onPreviewScroll() {
    if (!mounted) return;
    final visible = _visibleSheets(_itemPositionsListener);
    if (visible.isEmpty) return;
    _preview.showSheets(visible);
    final minIndex = visible.reduce(min);
    if (minIndex != _currentPreviewItem) {
      setState(() => _currentPreviewItem = minIndex);
    }
  }

  void _onThumbnailScroll() {
    if (!mounted || !_showThumbnails) return;
    _preview.showSheets(
      _visibleSheets(_thumbnailPositionsListener),
      thumbnails: true,
    );
  }

  // פונקציה ליצירת רשימה שטוחה של כל הכותרות
  List<TocEntry> _flattenHeaders(List<TocEntry> headers) {
    // דילוג על רמה 1 רק כאשר יש entry יחיד ברמה 1 עם ילדים
    // (מצב זה מסמל שם ספר-עטיפה). כאשר יש מספר entries ברמה 1,
    // הם כותרות תוכן אמיתיות ויש לכלול אותן.
    final level1Roots = headers.where((h) => h.level == 1).toList();
    final skipLevel1 =
        level1Roots.length == 1 && level1Roots.first.children.isNotEmpty;

    List<TocEntry> result = [];
    for (var header in headers) {
      if (!skipLevel1 || header.level > 1) {
        result.add(header);
      }
      if (header.children.isNotEmpty) {
        result.addAll(_flattenHeaders(header.children));
      }
    }
    return result;
  }

  void _refreshPreview({bool immediate = false}) {
    if (!mounted || _preview.isStopped) return;
    // A text generator reads settings while preparing asynchronous content.
    // Even A -> B -> A must start a new owner generation after a real edit;
    // callers requesting the same unchanged settings still share one producer.
    if (!_isPdfSource) _basePdfFiles.invalidate();
    _renderGeneration++;
    _preview.reset(pagesPerSheet: _pagesPerSheet);
    _releasePreviewBase();
    _previewRefreshTimer?.cancel();
    if (immediate) {
      _renderPreview();
      return;
    }
    _previewRefreshTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _renderPreview();
    });
  }

  void _renderPreview() {
    if (!mounted || _preview.isStopped) return;
    final generation = ++_renderGeneration;
    _currentPreviewItem = 0;
    _preview.reset(pagesPerSheet: _pagesPerSheet);
    _releasePreviewBase();
    _previewRunner.run(
      isStale: () => !mounted || generation != _renderGeneration,
      task: () => _renderPreviewTask(generation),
    );
  }

  Future<bool> _renderPreviewTask(int generation) async {
    bool stale() =>
        !mounted || _preview.isStopped || generation != _renderGeneration;
    if (stale()) return false;
    try {
      final base = await _createBasePdf(format, isCancelled: stale);
      if (stale()) {
        await base.dispose();
        return false;
      }
      _previewBaseLease = base;
      await _preview.load(
        base.source,
        startPage: _isPdfSource ? _pdfStartPage : 1,
        endPage: computePdfPrintEndPage(
          isPdfMode: _isPdfSource,
          pdfEndPage: _pdfEndPage,
          totalPdfPages: _totalPdfPages,
        ),
        isStale: stale,
        onPageCount: _updatePdfPageCount,
      );
      return !stale();
    } catch (e, st) {
      debugPrint('[PRINT] preview creation failed: $e\n$st');
      if (!stale()) _preview.reportError(e, st);
      return false;
    }
  }

  void _updatePdfPageCount(int count) {
    if (_totalPdfPages != 0 || !_isPdfSource || !mounted || count == 0) return;
    setState(() {
      _totalPdfPages = count;
      _pdfStartPage = _pdfStartPage.clamp(1, count);
      _pdfEndPage = _pdfEndPage == 0 ? count : _pdfEndPage.clamp(1, count);
    });
  }

  void _setPagesPerSheet(int value) {
    final source = _sourcePageFormat(format);
    setState(() => _pagesPerSheet = value);
    PrintChoices.remember(pagesPerSheet: value);
    // עמוד טקסט בכיוון אחר הוא מסמך אחר; אחרת משתנה רק סידור הגיליונות.
    if (!_isPdfSource && _sourcePageFormat(format) != source) {
      _refreshPreview();
    } else {
      _preview.setPagesPerSheet(value);
    }
  }

  Future<Uint8List> _createOutputPdf(
    PdfPageFormat format, {
    bool Function()? isCancelled,
  }) async {
    final pagesPerSheet = _pagesPerSheet;
    final sheetFormat = _effectivePageFormat(format);
    final isPdfMode = _isPdfSource;
    final startPage = isPdfMode ? _pdfStartPage : 1;
    final endPage = computePdfPrintEndPage(
      isPdfMode: isPdfMode,
      pdfEndPage: _pdfEndPage,
      totalPdfPages: _totalPdfPages,
    );
    final hasPageRange = hasPdfPageRange(
      startPage: startPage,
      endPage: endPage,
      totalPages: _totalPdfPages,
    );

    final captureValidity = widget.capturePdfOutputValidity;
    final validate = captureValidity == null ? null : await captureValidity();
    final base = await _createBasePdf(format, isCancelled: isCancelled);
    final bytes = await withPdfFileCleanup(() async {
      if (pagesPerSheet <= 1 && !hasPageRange) {
        return base.source.readBytes();
      }
      try {
        return await _createNUpPdf(
          base.source,
          sheetFormat: sheetFormat,
          pagesPerSheet: pagesPerSheet,
          startPage: startPage,
          endPage: endPage,
        );
      } catch (e, st) {
        debugPrint('[PRINT] N-up failed: $e\n$st');
        if (mounted) {
          UiSnack.showError(
            hasPageRange
                ? PdfMessages.pageRangeRenderFailed
                : PdfMessages.multiPageSheetRenderFailed,
          );
        }
        rethrow;
      }
    }, base.dispose);
    validate?.call();
    return bytes;
  }

  String _exportSignature(PdfPageFormat format) =>
      '${widget.pdfFilePath}|${_baseCacheKey(format)}';

  _PdfFileExport _captureFileExport() {
    final isPdfMode = _isPdfSource;
    final startPage = isPdfMode ? _pdfStartPage : 1;
    final endPage = computePdfPrintEndPage(
      isPdfMode: isPdfMode,
      pdfEndPage: _pdfEndPage,
      totalPdfPages: _totalPdfPages,
    );
    return (
      format: format,
      sheetFormat: _effectivePageFormat(format),
      pagesPerSheet: _pagesPerSheet,
      startPage: startPage,
      endPage: endPage,
      hasPageRange: hasPdfPageRange(
        startPage: startPage,
        endPage: endPage,
        totalPages: _totalPdfPages,
      ),
      signature: _exportSignature(format),
    );
  }

  bool _fileExportCancelled(
    _PdfFileExport plan,
    PdfExportCancellationToken cancellation,
  ) =>
      !mounted ||
      cancellation.isCancelled ||
      _exportSignature(plan.format) != plan.signature;

  void _checkFileExport(
    _PdfFileExport plan,
    PdfExportCancellationToken cancellation,
  ) {
    if (_fileExportCancelled(plan, cancellation)) {
      throw const PdfExportCancelledException();
    }
  }

  Future<void> _writeOutputPdfToFile(
    _PdfFileExport plan,
    PdfExportCancellationToken cancellation,
    String stagingPath,
  ) async {
    _checkFileExport(plan, cancellation);
    final base = await _createBasePdf(
      plan.format,
      isCancelled: () => _fileExportCancelled(plan, cancellation),
    );
    await withPdfFileCleanup(() async {
      _checkFileExport(plan, cancellation);
      if (plan.pagesPerSheet <= 1 && !plan.hasPageRange) {
        final lease = cancellation.acquire();
        try {
          await base.source.writeToFile(
            stagingPath,
            cancellationAddress: lease.address,
          );
        } finally {
          lease.dispose();
        }
      } else {
        await _withRasterLock(() async {
          _checkFileExport(plan, cancellation);
          final doc = await base.source.open(useProgressiveLoading: true);
          await withPdfFileCleanup(() async {
            _checkFileExport(plan, cancellation);
            final pageCount = doc.pages.length;
            final firstIndex = max(0, min(plan.startPage - 1, pageCount - 1));
            final lastIndex = max(
              firstIndex,
              min((plan.endPage ?? pageCount) - 1, pageCount - 1),
            );
            final (rows, cols) = switch (plan.pagesPerSheet) {
              2 => (1, 2),
              4 => (2, 2),
              _ => (1, 1),
            };
            await composePdfSheetsToFile(
              doc,
              outputPath: stagingPath,
              firstIndex: firstIndex,
              lastIndex: lastIndex,
              rows: rows,
              cols: cols,
              sheetWidth: plan.sheetFormat.width,
              sheetHeight: plan.sheetFormat.height,
              cancellationToken: cancellation,
            );
          }, doc.dispose);
        }, 'export-file');
      }
      _checkFileExport(plan, cancellation);
    }, base.dispose);
  }

  PdfPageFormat _effectivePageFormat(PdfPageFormat format) {
    return orientation == pw.PageOrientation.landscape
        ? format.landscape
        : format;
  }

  /// עמוד הטקסט שנוצר להדפסה. בשני עמודים בגיליון התא הוא חצי מרוחב הגיליון
  /// ולכן לאורך, וגם על גיליון לרוחב העמוד לאורך וממלא אותו.
  PdfPageFormat _sourcePageFormat(PdfPageFormat format) {
    final sheet = _effectivePageFormat(format);
    return _pagesPerSheet == 2 ? sheet.portrait : sheet;
  }

  // מטמון ה-base PDF: שינוי שמשפיע רק על שלב הרסטור (מספר עמודים בגיליון
  // באותו כיוון עמוד, טווח עמודים ב-PDF חיצוני) רק מרסטר את המסמך שוב.
  Uint8List? _cachedBasePdf;
  String? _cachedBaseKey;
  final _pendingBasePdfs = <String, Future<Uint8List>>{};

  /// חתימת כל הפרמטרים שמשפיעים על תוכן ה-base PDF. מספר העמודים בגיליון
  /// נכלל רק דרך גודל עמוד הטקסט, וטווח עמודים ב-PDF חיצוני בכוונה אינו נכלל.
  String _baseCacheKey(
    PdfPageFormat format, {
    PdfPageFormat? sourceFormat,
  }) {
    if (_isPdfSource) {
      final margin = widget.createPdfOverrideWithMargin;
      return 'override|${identityHashCode(widget.createPdfOverride ?? margin)}|${margin == null ? '' : pageMargin}|${orientation.name}|${format.width}x${format.height}';
    }
    final source = sourceFormat ?? _sourcePageFormat(format);
    final holyNames = _shouldReplaceHolyNames;
    return [
      identityHashCode(_dataFuture),
      identityHashCode(widget.prebuiltBlocks),
      widget.preservePrebuiltLineBreaks,
      widget.bookId,
      widget.documentTitle,
      source.width,
      source.height,
      pageMargin,
      fontSize,
      fontName,
      _removeNikud,
      _removeTaamim,
      holyNames,
      _holyNameStyle.storageKey,
      _divineNamesDisplay.name,
      identityHashCode(_divineNames),
      identityHashCode(_bookNotes),
      startLine,
      endLine,
      _includeCommentaries,
      _includeCommentaryMarkers,
      (List.of(_selectedCommentators)..sort()).join("\u0000"),
      _includePersonalNotes,
      _continuousText,
      _printLimitsKey,
    ].join('|');
  }

  Future<_PrintBaseLease> _createBasePdf(
    PdfPageFormat format, {
    bool Function()? isCancelled,
  }) async {
    final path = widget.pdfFilePath;
    if (path != null) return _PrintBaseLease(PrintPdfSource.file(path));
    // כיוון עמוד המקור חייב להתאים למשימה גם כשההגדרות משתנות בזמן הטעינה.
    final sourceFormat = _sourcePageFormat(format);
    final rememberedFontReady = _rememberedFontReady;
    if (rememberedFontReady != null) await rememberedFontReady;
    await _divineNamesReady;
    final key = _baseCacheKey(format, sourceFormat: sourceFormat);
    final override = _pdfOverride(isCancelled ?? _isLayoutCancelled);
    if (override == null) {
      final lease = await _basePdfFiles.acquire(key, (path) async {
        await _createTextPdf(
          format,
          sourceFormat: sourceFormat,
          outputPath: path,
        );
      });
      return _PrintBaseLease(lease.source, lease.dispose);
    }
    final effectiveFormat = _effectivePageFormat(format);
    if (widget.pdfOverrideCache == PrintPdfOverrideCache.perRequest) {
      final bytes = await override(effectiveFormat);
      return _PrintBaseLease(PrintPdfSource.data(bytes));
    }
    final cached = _cachedBasePdf;
    if (cached != null && _cachedBaseKey == key) {
      return _PrintBaseLease(PrintPdfSource.data(cached));
    }
    // משותף לכמה מבקשים: רק סגירת המסך מבטלת אותו.
    final pending = _pendingBasePdfs.putIfAbsent(key, () async {
      return _pdfOverride(_isLayoutCancelled)!(effectiveFormat);
    });
    try {
      final bytes = await pending;
      if (mounted &&
          !_preview.isStopped &&
          identical(_pendingBasePdfs[key], pending) &&
          _baseCacheKey(format) == key) {
        _cachedBasePdf = bytes;
        _cachedBaseKey = key;
      }
      return _PrintBaseLease(PrintPdfSource.data(bytes));
    } finally {
      if (identical(_pendingBasePdfs[key], pending)) {
        _pendingBasePdfs.remove(key);
      }
    }
  }

  Future<Uint8List> _createNUpPdf(
    PrintPdfSource sourcePdf, {
    required PdfPageFormat sheetFormat,
    required int pagesPerSheet,
    int startPage = 1,
    int? endPage,
  }) async {
    // הסדרה של כל פעולות ה-pdfrx: שני openData במקביל תוקעים את ה-worker היחיד.
    return _withRasterLock(
      () => _composeNUp(
        sourcePdf,
        sheetFormat: sheetFormat,
        pagesPerSheet: pagesPerSheet,
        startPage: startPage,
        endPage: endPage,
      ),
      'nup',
    );
  }

  /// מריץ [action] בהסדרה מול כל שאר פעולות ה-pdfrx (openData/render),
  /// כדי שלעולם לא ירוצו שתיים במקביל ויתקעו את ה-worker היחיד של pdfrx.
  Future<T> _withRasterLock<T>(
    Future<T> Function() action, [
    String label = '',
  ]) async {
    final completer = Completer<void>();
    final previousLock = _rasterLock;
    _rasterLock = completer.future;
    try {
      if (previousLock != null) {
        await previousLock;
      }
      return await action();
    } finally {
      // A drained queue must not retain the completed future or its old Zone.
      // A newer tail still owns the queue when another operation is waiting.
      if (identical(_rasterLock, completer.future)) {
        _rasterLock = null;
      }
      completer.complete();
    }
  }

  Future<Uint8List> _composeNUp(
    PrintPdfSource sourcePdf, {
    required PdfPageFormat sheetFormat,
    required int pagesPerSheet,
    int startPage = 1,
    int? endPage,
  }) async {
    final (rows, cols) = switch (pagesPerSheet) {
      2 => (1, 2),
      4 => (2, 2),
      _ => (1, 1),
    };
    final hasRange = startPage > 1 || endPage != null;
    if (rows == 1 && cols == 1 && !hasRange) return sourcePdf.readBytes();

    final doc = await sourcePdf.open(useProgressiveLoading: true);
    try {
      final pageCount = doc.pages.length;
      if (_totalPdfPages == 0 && _isPdfSource && mounted) {
        setState(() {
          _totalPdfPages = pageCount;
          _pdfStartPage = _pdfStartPage.clamp(1, pageCount);
          _pdfEndPage = _pdfEndPage == 0
              ? pageCount
              : _pdfEndPage.clamp(1, pageCount);
        });
      }
      final firstIdx = max(0, min(startPage - 1, pageCount - 1));
      final lastIdx = max(
        firstIdx,
        min((endPage ?? pageCount) - 1, pageCount - 1),
      );
      return await composePdfSheets(
        doc,
        firstIndex: firstIdx,
        lastIndex: lastIdx,
        rows: rows,
        cols: cols,
        sheetWidth: sheetFormat.width,
        sheetHeight: sheetFormat.height,
      );
    } finally {
      // Native cleanup must finish before the next serialized operation opens.
      await doc.dispose();
    }
  }

  Future<Uint8List> createPdf(
    PdfPageFormat format, {
    PdfPageFormat? sourceFormat,
  }) async => (await _createTextPdf(format, sourceFormat: sourceFormat))!;

  Future<Uint8List?> _createTextPdf(
    PdfPageFormat format, {
    PdfPageFormat? sourceFormat,
    String? outputPath,
  }) async {
    format = sourceFormat ?? _sourcePageFormat(format);
    if (widget.prebuiltBlocks != null) {
      return _createPrebuiltPdf(format, outputPath: outputPath);
    }
    String dataString = await _dataFuture;

    final shouldReplaceHolyNames = _shouldReplaceHolyNames;

    // הטרנספורמציות היקרות מוחלות פר-שורה רק על הטווח הנבחר ב-_buildPrintBlocks.
    final totalLines = _lineCounts.of(dataString);
    final pageMargin = this.pageMargin;
    final fontSize = this.fontSize;

    final bookName = stripHtmlIfNeeded(
      stripBookNotesForExport(
        _applyTextTransforms(
          _withStoredLineData(linesInRange(dataString, 0, 1).first, 0),
        ),
      ),
    );
    final selectedStart = startLine.clamp(0, totalLines);
    final selectedEnd = _limitPrintEnd(
      selectedStart,
      endLine.clamp(selectedStart, totalLines),
    );

    final personalNotes = _includePersonalNotes
        ? await _getPersonalNotesForBook(widget.bookId)
        : const <PersonalNote>[];

    final blocks = await _buildPrintBlocks(
      rangeLines: linesInRange(dataString, selectedStart, selectedEnd),
      selectedStart: selectedStart,
      selectedEnd: selectedEnd,
      shouldReplaceHolyNames: shouldReplaceHolyNames,
      personalNotes: personalNotes,
    );
    return _renderBlocksToPdf(
      blocks: blocks,
      format: format,
      bookName: bookName,
      pageMargin: pageMargin,
      fontSize: fontSize,
      outputPath: outputPath,
    );
  }

  /// יוצר PDF מבלוקים מוכנים מראש (כרטיסיית מפרשים).
  Future<Uint8List?> _createPrebuiltPdf(
    PdfPageFormat format, {
    String? outputPath,
  }) async {
    final bookName = widget.documentTitle ?? widget.bookId;
    final blocks = _mapPrebuiltBlocks(widget.prebuiltBlocks ?? const []);
    return _renderBlocksToPdf(
      blocks: blocks,
      format: format,
      bookName: bookName,
      pageMargin: pageMargin,
      fontSize: fontSize,
      preserveLineBreaks: widget.preservePrebuiltLineBreaks,
      outputPath: outputPath,
    );
  }

  late final TextDisplayProfile _exportProfile =
      widget.displayProfile ??
      SettingsRepository().loadTextDisplayPolicy().resolve(
        const TextDisplaySlot(
          target: TextTarget.body,
          view: TextView.regular,
          channel: TextChannel.export,
        ),
      );

  late final TextDisplayProfile _commentaryExportProfile =
      widget.commentaryDisplayProfile ??
      SettingsRepository().loadTextDisplayPolicy().resolve(
        TextDisplaySlot.commentaryDisplay.copyWith(channel: TextChannel.export),
      );

  HolyNameStyle get _holyNameStyle => _holyName.style ?? HolyNameStyle.kufKuf;

  bool get _shouldReplaceHolyNames => _holyName != HolyNameDisplay.asIs;

  bool get _substituteDivineNames =>
      _divineNamesDisplay == DivineNamesDisplay.substitute;

  /// מופעי השמות של הספר (מהמסד), לבורר "שאר שמות הקודש".
  Future<void> _loadDivineNames() async {
    final book = widget.book;
    if (book == null || _isPdfSource) return;
    final spans = await DivineNamesRepository.instance.spansFor(
      book.title,
      categoryId: book.categoryId,
      source: book.source,
      fileType: book.fileType,
      versionTitle: book.versionTitle,
    );
    if (!mounted || spans.isEmpty) return;
    setState(() => _divineNames = spans);
  }

  /// הערות השוליים של הספר מהמסד, שמוחזרות לשורה בהדפסה.
  Future<void> _loadBookNotes() async {
    final book = widget.book;
    if (book == null || _isPdfSource) return;
    final notes = await BookNotesRepository.instance.notesFor(
      book.title,
      categoryId: book.categoryId,
      source: book.source,
      fileType: book.fileType,
      versionTitle: book.versionTitle,
    );
    if (!mounted || notes.isEmpty) return;
    setState(() => _bookNotes = notes);
  }

  /// שורה [lineIndex] הגולמית של הספר עם מופעי השמות ועם הערות המסד — לפני
  /// כל טרנספורמציה, כי אופסטי השמות נמדדו על השורה כפי שנשמרה.
  String _withStoredLineData(String rawLine, int lineIndex) =>
      applyStoredLineData(
        rawLine,
        lineIndex,
        names: _divineNames,
        notes: _bookNotes,
        substituteOtherNames: _substituteDivineNames,
        holyNameStyle: _shouldReplaceHolyNames ? _holyNameStyle : null,
      );

  /// מחיל את פרופיל הייצוא; מתגי הניקוד, הטעמים ושם הוי"ה שבמסך גוברים עליו.
  String _applyTextTransforms(String input, {bool commentary = false}) {
    final profile = _screenProfile(commentary: commentary);
    return applyTextDisplayProfile(
      resolveDivineNameMarkers(
        input,
        substituteOtherNames: _substituteDivineNames,
        holyNameStyle: profile.replaceHolyNames ? profile.holyNameStyle : null,
      ),
      profile,
    );
  }

  // שם הוי"ה במפרשים נשאר לפי פרופיל המפרשים כל עוד לא שונה במסך.
  TextDisplayProfile _screenProfile({bool commentary = false}) {
    final base = commentary ? _commentaryExportProfile : _exportProfile;
    final holyNameChanged = _holyName != _exportProfile.holyName;
    return base.copyWith(
      nikud: _removeNikud ? MarkVisibility.hide : MarkVisibility.show,
      teamim: _removeTaamim ? TeamimVisibility.hide : TeamimVisibility.show,
      holyName: commentary && !holyNameChanged ? null : _holyName,
    );
  }

  /// ממיר בלוקים מוכנים לייצוג הפנימי, תוך החלת הסרת ניקוד/טעמים ושמות קודש.
  List<Map<String, String>> _mapPrebuiltBlocks(List<PrintBlock> source) {
    final stripHtml = widget.preservePrebuiltLineBreaks
        ? stripHtmlPreservingBreaks
        : stripHtmlIfNeeded;
    final result = <Map<String, String>>[];
    for (final block in source) {
      switch (block.kind) {
        case PrintBlockKind.commentaryTitle:
          result.add({'kind': 'commentaryTitle', 'title': block.text});
        case PrintBlockKind.commentaryGroupTitle:
          result.add({'kind': 'commentaryGroupTitle', 'title': block.text});
        case PrintBlockKind.commentary:
          result.add({
            'kind': 'commentary',
            'text': stripHtml(
              _applyTextTransforms(block.text, commentary: true),
            ),
          });
        case PrintBlockKind.heading:
        case PrintBlockKind.text:
          result.add({
            'kind': 'text',
            'text': stripHtml(_applyTextTransforms(block.text)),
          });
      }
    }
    return result;
  }

  /// קובץ הגופן [family]: נכס מובנה, או קובץ גופן המחשב שאותר בסריקה.
  /// גופן מחשב שלא נמצא או לא נקרא — נופלים לגופן המובנה הראשון.
  Future<Uint8List> _loadPrintFont(String family) async {
    if (!fonts.containsKey(family)) {
      final path = await AppFonts.systemFamilyFaces(family)?.regularPath;
      try {
        if (path != null) return await File(path).readAsBytes();
        debugPrint('[PRINT] system font not found: $family');
      } on FileSystemException catch (e) {
        debugPrint('[PRINT] system font unreadable: $family: $e');
      }
    }
    final asset = await rootBundle.load(fonts[family] ?? fonts.values.first);
    return asset.buffer.asUint8List();
  }

  /// מרנדר רשימת בלוקים (ייצוג פנימי) ל-PDF — משותף למצב הרגיל ולמצב הבלוקים
  /// המוכנים מראש.
  Future<Uint8List?> _renderBlocksToPdf({
    required List<Map<String, String>> blocks,
    required PdfPageFormat format,
    required String bookName,
    required double pageMargin,
    required double fontSize,
    bool preserveLineBreaks = false,
    String? outputPath,
  }) async {
    final primaryBytes = await _loadPrintFont(fontName);
    final fallbackBytes = (await rootBundle.load(
      'fonts/NotoSerifHebrew-VariableFont_wdth,wght.ttf',
    )).buffer.asUint8List();
    // pw.Font קורא רק קווי מתאר TrueType: בגופן CFF הכותרות ושולי העמוד נשארים
    // בגופן המובנה, וגוף הטקסט המעוצב — בגופן שנבחר.
    final isTrueType =
        primaryBytes.length >= 4 &&
        ByteData.sublistView(primaryBytes).getUint32(0) == 0x10000;
    final font = pw.Font.ttf(
      (isTrueType ? primaryBytes : await _loadPrintFont(fonts.keys.first))
          .buffer
          .asByteData(),
    );
    final fullBackFont = pw.Font.ttf(fallbackBytes.buffer.asByteData());

    // הגופנים נרשמים ומשתחררים ב-worker; אותם בתים משמשים גם להטמעה ב-PDF.
    Future<Uint8List?> layout() => Isolate.run(
      () => withShaperFontPair(
        createPrimary: () => ShaperFont.register(primaryBytes),
        createFallback: () => ShaperFont.register(fallbackBytes),
        action: (primary, fallback) async {
          final pdfData = pw.Document(pageMode: PdfPageMode.outlines);
          final shapedFonts = [
            PdfShapedFont(
              pdfData.document,
              shaper: primary,
              fontBytes: primaryBytes,
            ),
            PdfShapedFont(
              pdfData.document,
              shaper: fallback,
              fontBytes: fallbackBytes,
            ),
          ];
          pdfData.addPage(
            pw.MultiPage(
              theme: pw.ThemeData.withFont(
                base: font,
                fontFallback: [fullBackFont],
              ),
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              textDirection: pw.TextDirection.rtl,
              maxPages: 1000000,
              margin: pw.EdgeInsets.all(pageMargin),
              pageFormat: format,
              header: (pw.Context context) {
                return pw.Container(
                  alignment: pw.Alignment.topCenter,
                  margin: const pw.EdgeInsets.only(
                    top: 1.0 * PdfPageFormat.cm,
                  ),
                  child: pw.Text(
                    bookName,
                    style: pw.Theme.of(
                      context,
                    ).defaultTextStyle.copyWith(color: PdfColors.grey),
                  ),
                );
              },
              footer: buildOtzariaPrintFooter,
              build: (pw.Context context) {
                return blocks.expand((b) {
                  final kind = b['kind'];
                  final title = b['title'];
                  final rawText = b['text'] ?? '';
                  final text = preserveLineBreaks
                      ? rawText
                      : rawText.replaceAll('\n', '');

                  if (kind == 'commentaryTitle') {
                    return [
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(
                          top: 6,
                          right: 8,
                          left: 8,
                        ),
                        child: pw.Text(
                          title ?? 'מפרשים',
                          style: pw.TextStyle(
                            fontSize: max(10.0, fontSize * 0.9),
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.grey800,
                          ),
                        ),
                      ),
                    ];
                  }

                  if (kind == 'commentaryGroupTitle') {
                    return [
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(
                          top: 4,
                          right: 12,
                          left: 8,
                        ),
                        child: pw.Text(
                          title ?? '',
                          style: pw.TextStyle(
                            fontSize: max(10.0, fontSize * 0.9),
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.grey900,
                          ),
                        ),
                      ),
                    ];
                  }

                  if (kind == 'noteTitle') {
                    return [
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(
                          top: 6,
                          right: 8,
                          left: 8,
                        ),
                        child: pw.Text(
                          title ?? 'הערות אישיות',
                          style: pw.TextStyle(
                            fontSize: max(10.0, fontSize * 0.9),
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.grey800,
                          ),
                        ),
                      ),
                    ];
                  }

                  final effectiveFontSize = switch (kind) {
                    'commentary' || 'note' => max(10.0, fontSize * 0.9),
                    _ => fontSize,
                  };

                  final padding = switch (kind) {
                    'commentary' || 'note' => const pw.EdgeInsets.only(
                      top: 2,
                      bottom: 2,
                      right: 18,
                      left: 8,
                    ),
                    'commentaryGroupTitle' => const pw.EdgeInsets.only(
                      top: 4,
                      bottom: 2,
                      right: 12,
                      left: 8,
                    ),
                    _ => const pw.EdgeInsets.all(8.0),
                  };
                  return [
                    pw.Padding(
                      padding: padding,
                      child: ShapedText(
                        text,
                        fonts: shapedFonts,
                        fontSize: effectiveFontSize,
                        align: ShapedTextAlign.justify,
                        heightFactor: 1.35,
                      ),
                    ),
                  ];
                }).toList();
              },
            ),
          );

          if (outputPath != null) {
            await writePdfDocumentToFile(pdfData, outputPath);
            return null;
          }
          return await pdfData.save();
        },
      ),
    );
    // tear-off: closure שלוכד את this היה נשלח ל-isolate יחד עם layout.
    return PrintLayoutQueue.run(layout, isCancelled: _isLayoutCancelled);
  }

  bool _isLayoutCancelled() => _preview.isStopped;

  Future<List<Link>> _loadLinksForPrintRange(
    int selectedStart,
    int selectedEnd,
  ) async {
    final book = widget.book;
    if (book == null) return widget.links;
    return loadPrintRangeLinks(
      book,
      startIndex: selectedStart,
      endIndex: selectedEnd,
      targetBookTitles: _selectedCommentators,
      fallback: widget.links,
    );
  }

  Future<Map<String, _CommentatorProtection>> _readCommentaryProtection(
    Iterable<Link> links,
  ) async {
    final protections = <String, _CommentatorProtection>{};
    for (final link in links) {
      final key = link.targetIdentityKey;
      if (protections.containsKey(key)) continue;
      protections[key] = (
        title: getTitleFromPath(link.path2),
        policy: await BookProtectionRepository.instance.forLink(link),
      );
    }
    return protections;
  }

  Map<String, _CommentatorProtection> _mergeCommentaryProtection(
    Map<String, _CommentatorProtection> protections,
  ) => protections.map(
    (key, entry) => MapEntry(key, (
      title: entry.title,
      policy: (_commentatorProtection[key]?.policy ?? BookProtection.none)
          .strictest(entry.policy),
    )),
  );

  Future<Map<String, _CommentatorProtection>> _loadCommentaryProtection(
    Iterable<Link> links,
  ) async {
    final protections = _mergeCommentaryProtection(
      await _readCommentaryProtection(links),
    );
    if (mounted &&
        protections.entries.any(
          (entry) => _commentatorProtection[entry.key] != entry.value,
        )) {
      setState(() {
        _commentatorProtection.addAll(protections);
        _syncDestinationWithProtection();
      });
    }
    return protections;
  }

  Future<List<Map<String, String>>> _buildPrintBlocks({
    required List<String> rangeLines,
    required int selectedStart,
    required int selectedEnd,
    required bool shouldReplaceHolyNames,
    required List<PersonalNote> personalNotes,
    bool keepHtml = false,
    Map<int, List<String>>? wordParagraphs,
  }) async {
    final blocks = <Map<String, String>>[];

    Map<int, List<PersonalNote>> notesByLine = const {};
    if (_includePersonalNotes && personalNotes.isNotEmpty) {
      final map = <int, List<PersonalNote>>{};
      for (final note in personalNotes) {
        final ln = note.lineNumber;
        if (ln == null) continue;
        (map[ln] ??= []).add(note);
      }
      notesByLine = map;
    }

    final rangeLinks = _includeCommentaries
        ? await _loadLinksForPrintRange(selectedStart, selectedEnd)
        : <Link>[];
    final protections = await _loadCommentaryProtection(rangeLinks);
    final linksByLine = groupLinksBySourceLine(
      rangeLinks,
      selectedStart + 1,
      selectedEnd,
    );
    final limit = CommentaryPrintLimit(
      protectionResolver: (link) async =>
          (protections[link.targetIdentityKey]?.policy ?? BookProtection.none)
              .strictest(await BookProtectionRepository.instance.forLink(link)),
    );

    // אותה פריסה כמו בקורא: שורות ה-TOC עומדות לבדן, ושאר השורות שבין שתיים
    // מהן מתחברות לפסקה אחת. השורות שאחרי הטווח אינן משנות את הפריסה בתוכו.
    final layout = _continuousText
        ? continuousReadingLayout(
            lineCount: selectedEnd,
            tableOfContents: widget.tableOfContents,
          )
        : null;
    // המפרשים של כל הטווח נבחרים קודם, והתוכן נטען בקבוצות במקביל: קריאה
    // אחת לכל קטע בזה אחר זה הייתה שולחת ל-worker בקשה נפרדת לכל קטע.
    final printableByLine = <List<Link>>[];
    if (_includeCommentaries) {
      for (var i = selectedStart; i < selectedEnd; i++) {
        final printable = <Link>[];
        for (final link in await getLinksforIndexs(
          indexes: [i],
          links: linksByLine[i + 1] ?? const [],
          commentatorsToShow: _selectedCommentators,
        )) {
          // מפרש עם מגבלת הדפסה נחתך לפי הקטעים שלו לאורך כל העבודה.
          final selected = await limit.take(link);
          if (selected != null) printable.add(selected);
        }
        printableByLine.add(printable);
      }
      final pending = printableByLine.expand((links) => links).toList();
      for (var i = 0; i < pending.length; i += _commentaryLoadBatch) {
        await Future.wait([
          for (final link in pending.skip(i).take(_commentaryLoadBatch))
            _getCommentaryContent(link, keepHtml: keepHtml),
        ]);
      }
    }

    final paragraphLines = <String>[];
    int? paragraphItem;

    void flushParagraph() {
      if (paragraphLines.isEmpty) return;
      if (wordParagraphs != null && paragraphLines.length > 1) {
        wordParagraphs[blocks.length] = List.of(paragraphLines);
      }
      blocks.add({'kind': 'text', 'text': paragraphLines.join(' ')});
      paragraphLines.clear();
    }

    for (var i = selectedStart; i < selectedEnd; i++) {
      final lineNumber1Based = i + 1;
      final commentaryBlocks = <Map<String, String>>[];
      final printedLinks = <Link>[];

      if (_includeCommentaries) {
        final printable = printableByLine[i - selectedStart];
        if (printable.isNotEmpty) {
          commentaryBlocks.add({'kind': 'commentaryTitle', 'title': 'מפרשים'});

          // קיבוץ לפי מפרש (כמו בתצוגת PDF): כותרת לכל מפרש, ומתחתיה כל הקטעים שלו
          String? currentGroupTitle;
          for (final link in printable) {
            final commentatorTitle = getTitleFromPath(link.path2);
            if (currentGroupTitle != commentatorTitle) {
              currentGroupTitle = commentatorTitle;
              commentaryBlocks.add({
                'kind': 'commentaryGroupTitle',
                'title': commentatorTitle,
              });
            }

            final content = await _getCommentaryContent(
              link,
              keepHtml: keepHtml,
            );
            if (content.trim().isEmpty) continue;
            printedLinks.add(link);
            commentaryBlocks.add({
              'kind': 'commentary',
              'text': content,
            });
          }
        }
      }

      final rawLine = rangeLines[i - selectedStart];
      final preparedLine =
          _includeCommentaryMarkers && widget.book?.versionTitle == null
          ? withPrintCommentaryMarkers(
              rawLine: rawLine,
              lineIndex: i,
              printedLinks: printedLinks,
              notes: _bookNotes,
              names: _divineNames,
            )
          : _withStoredLineData(rawLine, i);
      final line = _applyTextTransforms(preparedLine);
      final notes = keepHtml
          ? const <PrintBookNote>[]
          : bookNotesForExport(line);
      final text = keepHtml
          ? line
          : stripHtmlIfNeeded(stripBookNotesForExport(line, notes));

      // כמו בקורא: שורה מאותו פריט מצטרפת לפסקה, חתוכה ואחרי רווח; שורת
      // בלוק (כותרת, הדרן, שורה ממורכזת) עומדת לבדה וחוצה את הפסקה.
      final item = layout?.itemForLine(i);
      if (item != null && !isReaderBlockLine(rawLine)) {
        if (item != paragraphItem) flushParagraph();
        paragraphItem = item;
        paragraphLines.add(text.trim());
      } else {
        flushParagraph();
        blocks.add({'kind': 'text', 'text': item == null ? text : text.trim()});
      }

      // תוכן שמודפס אחרי שורה מסיים את הפסקה שלה.
      if (notes.isNotEmpty) {
        flushParagraph();
        blocks.add({'kind': 'noteTitle', 'title': 'הערות'});
        for (final note in notes) {
          blocks.add({'kind': 'note', 'text': bookNotePlainText(line, note)});
        }
      }
      if (commentaryBlocks.isNotEmpty) {
        flushParagraph();
        blocks.addAll(commentaryBlocks);
      }

      if (_includePersonalNotes) {
        final notes = notesByLine[lineNumber1Based] ?? const <PersonalNote>[];
        if (notes.isNotEmpty) {
          flushParagraph();
          blocks.add({'kind': 'noteTitle', 'title': 'הערות אישיות'});
          for (final note in notes) {
            var noteText = note.contentPlain.trim().isNotEmpty
                ? note.contentPlain
                : _normalizeLegacyNoteText(note.content);
            if (shouldReplaceHolyNames) {
              noteText = replaceHolyNames(noteText, style: _holyNameStyle);
            }
            blocks.add({'kind': 'note', 'text': noteText});
          }
        }
      }
    }
    flushParagraph();

    PrintingScreen.debugOnPrintBlocks?.call(blocks);
    return blocks;
  }

  Future<PreparedPrintDocument> _prepareWordDocument() async {
    await _divineNamesReady;
    if (widget.prebuiltBlocks != null) {
      final blocks = widget.prebuiltBlocks!
          .map((block) {
            switch (block.kind) {
              case PrintBlockKind.heading:
              case PrintBlockKind.text:
              case PrintBlockKind.commentary:
                return PrintBlock(
                  kind: block.kind,
                  text: _applyTextTransforms(
                    block.text,
                    commentary: block.kind == PrintBlockKind.commentary,
                  ),
                  headingLevel: block.headingLevel,
                  footnotes: block.footnotes,
                );
              case PrintBlockKind.commentaryTitle:
              case PrintBlockKind.commentaryGroupTitle:
                return block;
            }
          })
          .toList(growable: false);
      return PreparedPrintDocument(
        bookName: widget.documentTitle ?? widget.bookId,
        blocks: blocks,
      );
    }
    final dataString = await _dataFuture;

    final shouldReplaceHolyNames = _shouldReplaceHolyNames;

    // שומרים את תגיות ה-HTML — WordExportService ממיר אותן לעיצוב במסמך
    final totalLines = _lineCounts.of(dataString);
    var bookName = stripHtmlIfNeeded(
      stripBookNotesForExport(
        _applyTextTransforms(
          _withStoredLineData(linesInRange(dataString, 0, 1).first, 0),
        ),
      ),
    );
    if (bookName.trim().isEmpty) {
      bookName = widget.bookId;
    }

    final selectedStart = startLine.clamp(0, totalLines);
    final selectedEnd = _limitPrintEnd(
      selectedStart,
      endLine.clamp(selectedStart, totalLines),
    );
    final personalNotes = _includePersonalNotes
        ? await _getPersonalNotesForBook(widget.bookId)
        : const <PersonalNote>[];

    final wordParagraphs = <int, List<String>>{};
    final legacyBlocks = await _buildPrintBlocks(
      rangeLines: linesInRange(dataString, selectedStart, selectedEnd),
      selectedStart: selectedStart,
      selectedEnd: selectedEnd,
      shouldReplaceHolyNames: shouldReplaceHolyNames,
      personalNotes: personalNotes,
      keepHtml: true,
      wordParagraphs: wordParagraphs,
    );

    return PreparedPrintDocument(
      bookName: bookName,
      blocks: _foldPersonalNoteBlocks(legacyBlocks, wordParagraphs),
    );
  }

  PrintBlock _mapPrintBlock(Map<String, String> block, List<String> lines) {
    final kindName = block['kind'] ?? 'text';
    final kind = switch (kindName) {
      'commentaryTitle' => PrintBlockKind.commentaryTitle,
      'commentaryGroupTitle' => PrintBlockKind.commentaryGroupTitle,
      'commentary' => PrintBlockKind.commentary,
      'heading' => PrintBlockKind.heading,
      _ => PrintBlockKind.text,
    };

    return PrintBlock(
      kind: kind,
      text: block['text'] ?? block['title'] ?? '',
      paragraphLines: lines,
      headingLevel: int.tryParse(block['headingLevel'] ?? ''),
      footnotes: (block['footnotes'] ?? '')
          .split('\u241E')
          .where((item) => item.isNotEmpty)
          .map((item) => PrintFootnote(text: item))
          .toList(growable: false),
    );
  }

  List<PrintBlock> _foldPersonalNoteBlocks(
    List<Map<String, String>> blocks,
    Map<int, List<String>> wordParagraphs,
  ) {
    final folded = <(Map<String, String>, List<String>)>[];
    Map<String, String>? currentTarget;

    for (final (index, block) in blocks.indexed) {
      final kind = block['kind'];
      if (kind == 'text' || kind == 'heading') {
        final copy = Map<String, String>.from(block);
        folded.add((copy, wordParagraphs[index] ?? const []));
        currentTarget = copy;
        continue;
      }

      if (kind == 'noteTitle') {
        continue;
      }

      if (kind == 'note' && currentTarget != null) {
        final normalized = _normalizeLegacyNoteText(block['text'] ?? '');
        if (normalized.isNotEmpty) {
          final existing = currentTarget['footnotes'];
          final combined = <String>[
            if (existing != null && existing.isNotEmpty)
              ...existing.split('\u241E').where((item) => item.isNotEmpty),
            normalized,
          ];
          currentTarget['footnotes'] = combined.join('\u241E');
        }
        continue;
      }

      folded.add((block, const []));
    }

    return [for (final (block, lines) in folded) _mapPrintBlock(block, lines)];
  }

  String _normalizeLegacyNoteText(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return '';

    if (!trimmed.startsWith('[')) {
      return trimmed;
    }

    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List) {
        final buffer = StringBuffer();
        for (final item in decoded) {
          if (item is Map && item['insert'] is String) {
            buffer.write(item['insert'] as String);
          }
        }
        final normalized = buffer.toString().trim();
        if (normalized.isNotEmpty) {
          return normalized;
        }
      }
    } catch (_) {
      // Leave raw text when old note payload is not valid Delta JSON.
    }

    return trimmed;
  }

  /// הערה קבועה מתחת לבחירת הטווח כשהמו"ל הגביל את ההדפסה.
  Widget? _buildPrintLimitHint(ColorScheme colorScheme) {
    final mainLimit = _mainProtection.maxPrintSegments;
    final text = mainLimit != null
        ? PdfMessages.printLimitedByPublisher(mainLimit)
        : _anyIncludedCommentatorLimited
        ? PdfMessages.commentaryPrintLimitedByPublisher(
            BookProtection.printSegmentLimit,
          )
        : null;
    if (text == null) return null;
    return Padding(
      padding: kPrintingRowPadding,
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// מבצע את הפעולה לפי היעד הנבחר: הדפסה למדפסת, או שמירה ל-PDF/Word.
  Future<void> _performDestinationAction(BuildContext context) async {
    // Guard before the first await, including the protection/password dialogs.
    if (_destinationActionPending) return;
    final requested = _destination;
    final route = ModalRoute.of(context);
    if (route != null) dismissAnchoredAppMenus(route);
    final cancellation = requested == _PrintDestination.printer
        ? null
        : PdfExportCancellationToken();
    setState(() {
      _destinationActionPending = true;
      _exportCancellation = cancellation;
    });
    try {
      await _performDestinationActionChecked(context, requested);
    } finally {
      cancellation?.dispose();
      _exportCancellation = null;
      if (mounted) setState(() => _destinationActionPending = false);
    }
  }

  Future<void> _performDestinationActionChecked(
    BuildContext context,
    _PrintDestination requested,
  ) async {
    try {
      await _protectionReady;
    } catch (error) {
      debugPrint('Print protection lookup failed: $error');
    }
    if (!mounted || !context.mounted || _preview.isStopped) return;
    if (_includeCommentaries && widget.prebuiltBlocks == null) {
      await _loadCommentaryProtection(
        await _loadLinksForPrintRange(startLine, endLine),
      );
    }
    if (!mounted || !context.mounted || _preview.isStopped) return;
    setState(_syncDestinationWithProtection);
    // יעד שנחסם אחרי הבחירה — הרשימה התעדכנה, והמשתמש יבחר שוב.
    if (_destination != requested) {
      UiSnack.show(PdfMessages.exportFormatRestrictedByPublisher);
      return;
    }
    switch (_destination) {
      case _PrintDestination.printer:
        if (_isPrinting) return;
        setState(() => _printProgress = PdfMessages.printPreparing);
        var layoutFailed = false;
        final bool printed;
        try {
          printed = await printPdfWithSaferMode(
            context: context,
            name: widget.bookId,
            usePrinterSettings: true,
            onLayout: (format) async {
              try {
                return await _createOutputPdf(format);
              } catch (_) {
                layoutFailed = true;
                rethrow;
              }
            },
            format: format,
            onSpooling: (_) {
              if (mounted) {
                setState(() => _printProgress = PdfMessages.printSending);
              }
            },
          );
        } catch (e, stack) {
          if (mounted) setState(() => _printProgress = null);
          UiSnack.showError(PdfMessages.printError);
          // כשל ב-onLayout כבר דווח על ידי printing, עם החריגה המקורית.
          if (!layoutFailed) {
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: e,
                stack: stack,
                library: 'printing',
              ),
            );
          }
          return;
        }
        if (mounted) setState(() => _printProgress = null);
        if (printed) UiSnack.show(PdfMessages.printSent);
        if (printed && context.mounted) {
          _closeWithSuccess(context);
        }
      case _PrintDestination.pdf:
        if (await _saveToFile(_ExportFormat.pdf) && context.mounted) {
          _closeWithSuccess(context);
        }
      case _PrintDestination.word:
        if (!_supportsWord) {
          UiSnack.showError(PdfMessages.editableExportRestricted);
          return;
        }
        if (await _saveToFile(_ExportFormat.word) && context.mounted) {
          _closeWithSuccess(context);
        }
    }
  }

  void _closeWithSuccess(BuildContext context) {
    final route = ModalRoute.of(context);
    final navigator = route?.navigator;
    if (route == null || navigator == null || !route.isActive) return;
    dismissAnchoredAppMenus(route);
    if (route.isCurrent) {
      navigator.pop(true);
    } else {
      navigator.removeRoute(route, true);
    }
  }

  static PrintBlock _withWordBookNotes(PrintBlock block) {
    if (block.paragraphLines.isNotEmpty ||
        (block.kind != PrintBlockKind.heading &&
            block.kind != PrintBlockKind.text)) {
      return block;
    }
    final notes = bookNotesForExport(block.text);
    if (notes.isEmpty) return block;
    return PrintBlock(
      kind: block.kind,
      text: block.text,
      headingLevel: block.headingLevel,
      footnotes: block.footnotes,
      sourceLink: block.sourceLink,
      bookNotes: notes,
    );
  }

  static Future<Uint8List> _renderWordDocument(
    PreparedPrintDocument prepared, {
    required bool extractBookNotes,
    required PdfPageFormat format,
    required bool isLandscape,
    required double pageMargin,
    required String fontFamily,
    required double fontSize,
  }) => Isolate.run(
    () => WordExportService.createWordDocument(
      title: prepared.bookName,
      blocks: extractBookNotes
          ? prepared.blocks.map(_withWordBookNotes).toList(growable: false)
          : prepared.blocks,
      format: format,
      isLandscape: isLandscape,
      pageMargin: pageMargin,
      fontFamily: fontFamily,
      fontSize: fontSize,
    ),
  );

  Future<bool> _saveToFile(_ExportFormat selectedFormat) async {
    final cancellation = _exportCancellation!;
    if (!mounted || cancellation.isCancelled) return false;
    if (!await verifySaferModePassword(context)) return false;
    if (!mounted || cancellation.isCancelled) return false;
    try {
      final selectedExtension = selectedFormat.extension;
      final fileName = '${_sanitizeFileName(widget.bookId)}.$selectedExtension';
      final directoryPurpose = 'printing.export.$selectedExtension';
      if (selectedFormat == _ExportFormat.pdf) {
        await _divineNamesReady;
        if (!mounted || cancellation.isCancelled) return false;
        final plan = _captureFileExport();
        final mobile = _mobileExports;
        if (mobile.isSupported) {
          return await _saveMobilePdf(mobile, plan, cancellation, fileName);
        }
        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
          final target = await chooseDesktopSaveTarget(
            context: context,
            dialogTitle: 'ייצוא קובץ',
            fileName: fileName,
            extension: selectedExtension,
            isCancelled: () => _fileExportCancelled(plan, cancellation),
            directoryPurpose: directoryPurpose,
          );
          if (target == null || _fileExportCancelled(plan, cancellation)) {
            return false;
          }
          final captureValidity = widget.capturePdfOutputValidity;
          final validate = captureValidity == null
              ? null
              : await captureValidity();
          final saved = await publishFileAtomically(
            target: target,
            isCancelled: () => _fileExportCancelled(plan, cancellation),
            checkTarget: validate == null ? null : (_) async => validate(),
            producer: (path) => _writeOutputPdfToFile(plan, cancellation, path),
          );
          if (saved) {
            await FilePickerDirectoryHistory.remember(
              directoryPurpose,
              p.dirname(target.path),
            );
            if (mounted) UiSnack.showSuccess(PdfMessages.pdfFileSaved);
          }
          return saved;
        }
      }

      // The remaining output contracts still require complete bytes.
      final Uint8List bytes;
      final String successMessage;
      if (selectedFormat == _ExportFormat.word) {
        final prepared = await _prepareWordDocument();
        final rememberedFontReady = _rememberedFontReady;
        if (rememberedFontReady != null) await rememberedFontReady;
        bytes = await _renderWordDocument(
          prepared,
          extractBookNotes: widget.prebuiltBlocks == null,
          format: format,
          isLandscape: orientation == pw.PageOrientation.landscape,
          pageMargin: pageMargin,
          fontFamily: fontName,
          fontSize: fontSize,
        );
        successMessage = PdfMessages.wordFileSaved;
      } else {
        bytes = await _createOutputPdf(
          format,
          isCancelled: () => !mounted || cancellation.isCancelled,
        );
        successMessage = PdfMessages.pdfFileSaved;
      }
      if (!mounted || cancellation.isCancelled) return false;
      final path = await saveFileWithExtension(
        context: context,
        dialogTitle: 'ייצוא קובץ',
        fileName: fileName,
        extension: selectedExtension,
        bytes: bytes,
        directoryPurpose: directoryPurpose,
      );
      if (path == null) return false;
      if (mounted) UiSnack.showSuccess(successMessage);
      return true;
    } on PdfExportCancelledException {
      return false;
    } on FileSystemException catch (e) {
      if (!mounted || cancellation.isCancelled) return false;
      if (_isLockedFileException(e)) {
        UiSnack.showError(PdfMessages.fileLockedByAnotherApp);
        return false;
      }
      UiSnack.showError(PdfMessages.fileExportFailed(e.message));
      return false;
    } catch (e) {
      if (!mounted || cancellation.isCancelled) return false;
      UiSnack.showError(PdfMessages.fileExportFailed(e));
      return false;
    }
  }

  void _cancelFileExport() {
    _exportCancellation?.cancel();
    final operation = _mobileExport;
    if (operation != null) unawaited(_cancelMobileExport(operation));
  }

  Future<void> _cancelMobileExport(MobilePdfExportOperation operation) async {
    try {
      await operation.cancel();
    } catch (error, stack) {
      debugPrint('Mobile PDF cancellation request failed: $error\n$stack');
    }
  }

  Future<bool> _saveMobilePdf(
    MobilePdfExportService service,
    _PdfFileExport plan,
    PdfExportCancellationToken cancellation,
    String fileName,
  ) async {
    final window = AppWindowKeys.of(context);
    MobilePdfExportOperation? operation;
    try {
      operation = service.start(
        fileName: fileName,
        producer: (path) async {
          final captureValidity = widget.capturePdfOutputValidity;
          final validate = captureValidity == null
              ? null
              : await captureValidity();
          await _writeOutputPdfToFile(plan, cancellation, path);
          validate?.call();
        },
        onCancelRequested: cancellation.cancel,
      );
      _mobileExport = operation;
      final pending = operation.result;
      // Only the original result releases staging; cancel merely requests it.
      // The idle barrier observes completion; the await below reports errors.
      _trackFileCleanup(
        pending.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      final result = await pending;
      if (result.cleanupError != null) {
        debugPrint('Mobile PDF export cleanup: ${result.cleanupError}');
      }
      if (result.residualDocument != null) {
        UiSnack.showWarning(
          PdfMessages.mobilePdfExportResidual(result.residualDisplayName),
          window: window,
        );
        return false;
      }
      if (result.status == MobilePdfExportStatus.saved) {
        final name = result.displayName;
        UiSnack.showSuccess(
          name != null && name != fileName
              ? PdfMessages.pdfFileSavedAs(name)
              : PdfMessages.pdfFileSaved,
          window: window,
        );
        return !_fileExportCancelled(plan, cancellation);
      }
      if (result.status == MobilePdfExportStatus.failed) {
        debugPrint(
          'Mobile PDF export failed: ${result.errorCode}: ${result.errorMessage}',
        );
        if (mounted && !cancellation.isCancelled) {
          UiSnack.showError(PdfMessages.mobilePdfSaveFailed, window: window);
        }
      }
      return false;
    } catch (error, stack) {
      debugPrint('Mobile PDF export failed: $error\n$stack');
      if (mounted && !cancellation.isCancelled) {
        UiSnack.showError(PdfMessages.mobilePdfSaveFailed, window: window);
      }
      return false;
    } finally {
      if (identical(_mobileExport, operation)) _mobileExport = null;
    }
  }

  String _sanitizeFileName(String value) {
    final sanitized = value.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
    return sanitized.isEmpty ? 'output' : sanitized;
  }

  bool _isLockedFileException(FileSystemException error) {
    final message = '${error.message} ${error.osError?.message ?? ''}'
        .toLowerCase();
    return message.contains('used by another process') ||
        message.contains('being used by another process') ||
        message.contains('access is denied') ||
        message.contains('permission denied');
  }

  Future<String> _getCommentaryContent(
    Link link, {
    bool keepHtml = false,
  }) async {
    // המפתח כולל את דגלי הניקוד/טעמים/שמות-קודש: אחרת החלפת "הדפסה עם ניקוד"
    // הייתה מחזירה תוכן מפרש מוטרנספרם קודם (באג: הניקוד לא התעדכן).
    final commentaryProfile = _screenProfile(commentary: true);
    final key = printCommentaryContentCacheKey(
      link,
      removeNikud: _removeNikud,
      removeTaamim: _removeTaamim,
      replaceHolyNames: commentaryProfile.replaceHolyNames,
      keepHtml: keepHtml,
      holyNameStyle: commentaryProfile.holyNameStyle,
      substituteDivineNames: _substituteDivineNames,
    );
    final cached = _commentaryContentCache[key];
    if (cached != null) return cached;

    var text = _applyTextTransforms(
      await contentWithBookNotes(link),
      commentary: true,
    );
    if (!keepHtml) {
      text = stripHtmlIfNeeded(text);
    }

    _commentaryContentCache[key] = text;
    return text;
  }

  Future<List<PersonalNote>> _getPersonalNotesForBook(String bookId) async {
    if (_personalNotesCache != null) return _personalNotesCache!;
    // התצוגה המקדימה וייצוא Word עשויים לבקש את אותן הערות במקביל.
    return _pendingPersonalNotes ??= _loadPersonalNotes(bookId)
        .whenComplete(() {
          _pendingPersonalNotes = null;
        });
  }

  Future<List<PersonalNote>> _loadPersonalNotes(String bookId) async {
    try {
      final loadNotes =
          PrintingScreen.debugLoadPersonalNotes ??
          PersonalNotesRepository().loadNotes;
      final book = widget.book;
      final all = await loadNotes(
        book != null ? personalNotesBookKey(book) : bookId,
        categoryId: widget.book?.categoryId,
      );
      final located = all.where((n) => n.hasLocation).toList();
      _personalNotesCache = located;
      return located;
    } catch (e) {
      // לא שומרים בקאש — כשל חולף לא ישמיט את ההערות מכל ההדפסות בדיאלוג
      debugPrint('[Print] personal notes load failed for "$bookId": $e');
      return const <PersonalNote>[];
    }
  }

  /// שם הצ'יפ (סוג העוגן) — לתוויות הסינון בתפריט ולבחירת הצ'יפ הפעיל בפתיחתו.
  String _kindChipLabel(_AnchorKind kind) => switch (kind) {
    _AnchorKind.header => 'כותרות',
    _AnchorKind.altHeader => 'כותרות משנה',
    _AnchorKind.line => 'שורות',
  };

  /// התווית המוצגת בשדה הסגור עבור עוגן (חישוב O(1), בלי סריקת כל הפריטים).
  String _anchorLabel(_RangeAnchor? anchor) {
    if (anchor == null) return '';
    switch (anchor.kind) {
      case _AnchorKind.header:
        return anchor.index < _flatHeaders.length
            ? _flatHeaders[anchor.index].fullText
            : '';
      case _AnchorKind.altHeader:
        return anchor.index < _flatAltHeaders.length
            ? _flatAltHeaders[anchor.index].fullText
            : '';
      case _AnchorKind.line:
        return 'שורה ${anchor.index + 1}';
    }
  }

  /// בונה (ושומר במטמון) את פריטי התפריט: כל הכותרות, כותרות המשנה והשורות.
  List<AppMenuEntry<_RangeAnchor>> _anchorMenuEntries(int totalLines) {
    final cached = _anchorEntries;
    if (cached != null) return cached;

    final entries = <AppMenuEntry<_RangeAnchor>>[];
    for (var i = 0; i < _flatHeaders.length; i++) {
      entries.add(
        AppMenuEntry(
          value: _RangeAnchor(_AnchorKind.header, i),
          label: _flatHeaders[i].fullText,
        ),
      );
    }
    for (var i = 0; i < _flatAltHeaders.length; i++) {
      entries.add(
        AppMenuEntry(
          value: _RangeAnchor(_AnchorKind.altHeader, i),
          label: _flatAltHeaders[i].fullText,
        ),
      );
    }
    for (var i = 0; i < totalLines; i++) {
      entries.add(
        AppMenuEntry(
          value: _RangeAnchor(_AnchorKind.line, i),
          label: 'שורה ${i + 1}',
        ),
      );
    }
    _anchorEntries = entries;
    return entries;
  }

  /// תוויות הסינון (הצ'יפים) והפרדיקטים שלהן — רק לסוגים שקיימים בספר.
  (List<String>, List<bool Function(AppMenuEntry<_RangeAnchor>)?>)
  _anchorFilters() {
    final labels = <String>[];
    final predicates = <bool Function(AppMenuEntry<_RangeAnchor>)?>[];
    if (_flatHeaders.isNotEmpty) {
      labels.add(_kindChipLabel(_AnchorKind.header));
      predicates.add((e) => e.value.kind == _AnchorKind.header);
    }
    if (_flatAltHeaders.isNotEmpty) {
      labels.add(_kindChipLabel(_AnchorKind.altHeader));
      predicates.add((e) => e.value.kind == _AnchorKind.altHeader);
    }
    labels.add(_kindChipLabel(_AnchorKind.line));
    predicates.add((e) => e.value.kind == _AnchorKind.line);
    return (labels, predicates);
  }

  /// שורת בורר עבור נקודת קצה אחת (התחלה/עד). התפריט מאחד כותרות/כותרות
  /// משנה/שורות עם צ'יפים לסינון, ונפתח על הצ'יפ שמתאים לסוג הבחירה הנוכחית.
  Widget _buildAnchorDropdownRow({
    required String label,
    required _RangeAnchor? anchor,
    required bool isStart,
    required int totalLines,
  }) {
    final (labels, predicates) = _anchorFilters();
    final initialFilter = anchor == null
        ? 0
        : max(0, labels.indexOf(_kindChipLabel(anchor.kind)));

    return PrintingDropdownRow(
      label: label,
      child: AppDropdownField<_RangeAnchor>(
        value: anchor,
        enableSearch: true,
        entries: _anchorMenuEntries(totalLines),
        filterLabels: labels,
        filterPredicates: predicates,
        initialFilter: initialFilter,
        selectedBuilder: (context, value) => Text(
          _anchorLabel(value),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onSelected: (value) {
          if (value == null) return;
          _onAnchorSelected(
            isStart: isStart,
            anchor: value,
            totalLines: totalLines,
          );
        },
      ),
    );
  }

  /// מעדכן את נקודת הקצה שנבחרה, ומיישר את הקצה השני אם הטווח התהפך או התרוקן.
  void _onAnchorSelected({
    required bool isStart,
    required _RangeAnchor anchor,
    required int totalLines,
  }) {
    if (isStart) {
      _startAnchor = anchor;
      final s = _anchorStartLine(anchor, totalLines);
      final e = _anchorEndLine(_endAnchor, totalLines);
      if (s != null && e != null && isEmptyLineRange(s, e)) {
        _endAnchor = anchor;
      }
    } else {
      _endAnchor = anchor;
      final s = _anchorStartLine(_startAnchor, totalLines);
      final e = _anchorEndLine(anchor, totalLines);
      if (s != null && e != null && isEmptyLineRange(s, e)) {
        _startAnchor = anchor;
      }
    }
    _updateRangeFromAnchors();
  }

  Widget _marginRow({required double min}) => PrintingSliderRow(
    label: 'שוליים',
    value: pageMargin,
    min: min,
    max: 100,
    displayValue: '${pageMargin.toInt()} px',
    onChanged: (value) => setState(() => pageMargin = value),
    onChangeEnd: (value) {
      pageMargin = value;
      PrintChoices.remember(margin: value);
      setState(_refreshPreview);
    },
  );

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isCustomPdfMode = _isPdfSource;
    final isPrebuiltMode = widget.prebuiltBlocks != null;

    // הקוראים פותחים עם barrierDismissible: false — לחיצה בחוץ לא סוגרת, ESC כן.
    // ה-Focus מחזיק פוקוס בדיאלוג כדי שה-DismissIntent יגיע למסגרת.
    final dialog = AnimatedBuilder(
      animation: _preview,
      builder: (context, body) {
        final sheetCount = _navigableSheetCount();
        return AppDialogFrame(
          icon: FluentIcons.print_24_regular,
          title: 'הדפסה — ${widget.book?.title ?? widget.bookId}',
          fitTitle: true,
          leading: sheetCount == null ? null : _buildTopBarNav(sheetCount),
          size: AppDialogSize.full,
          padding: EdgeInsets.zero,
          backgroundColor: AppSurfaces.panelBackground(context),
          closeEnabled: !_isPrinting,
          child: body!,
        );
      },
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: Column(
          children: [
            Expanded(
              child: FutureBuilder(
                future: _dataFuture,
                builder: (context, snapshot) {
                  if (isCustomPdfMode) {
                    return _PrintLayout(
                      narrow: _isNarrowLayout(context),
                      settingsEnabled: _exportCancellation == null,
                      preview: _buildImagePreview(colorScheme),
                      settings: _buildCustomPdfSettings(colorScheme),
                      footer: _buildPrintExportFooter(context),
                    );
                  }

                  if (snapshot.connectionState == ConnectionState.done) {
                    final totalLines = _lineCounts.of(snapshot.data!);
                    return _PrintLayout(
                      narrow: _isNarrowLayout(context),
                      settingsEnabled: _exportCancellation == null,
                      preview: _buildImagePreview(colorScheme),
                      settings: _buildTextSettings(
                        colorScheme,
                        totalLines: totalLines,
                        isPrebuiltMode: isPrebuiltMode,
                      ),
                      footer: _buildPrintExportFooter(context),
                    );
                  }

                  return const LoadingIndicator(message: 'טוען נתונים...');
                },
              ),
            ),
          ],
        ),
      ),
    );
    // המסגרת שומרת על הרשאת הסגירה; עוצרים את הרינדור מיד כשהנתיב נסגר,
    // לפני dispose שמגיע רק בסוף אנימציית הסגירה.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        _renderGeneration++;
        _previewRefreshTimer?.cancel();
        _preview.stop();
        _releasePreviewBase();
        _cancelFileExport();
      },
      child: dialog,
    );
  }

  /// הגדרות ההדפסה של PDF מוכן: טווח עמודים והגדרות דף.
  List<Widget> _buildCustomPdfSettings(ColorScheme colorScheme) => [
    _buildDestinationCard(context),
    if (_totalPdfPages > 0) ...[
      PrintingSectionCard(
        title: 'טווח עמודים',
        icon: FluentIcons.document_page_number_24_regular,
        children: [
          PrintingDropdownRow(
            label: 'מעמוד',
            child: AppDropdownField<int>(
              value: _pdfStartPage,
              enableSearch: true,
              entries: List.generate(
                _pdfEndPage,
                (i) => AppMenuEntry(
                  value: i + 1,
                  label: _labelForPage(i + 1),
                ),
              ),
              onSelected: (int? value) {
                if (value == null) return;
                setState(() {
                  _pdfStartPage = value;
                  if (_pdfEndPage < _pdfStartPage) {
                    _pdfEndPage = _pdfStartPage;
                  }
                  _refreshPreview();
                });
              },
            ),
          ),
          PrintingDropdownRow(
            label: 'עד עמוד',
            child: AppDropdownField<int>(
              value: _pdfEndPage,
              enableSearch: true,
              entries: List.generate(
                _totalPdfPages - _pdfStartPage + 1,
                (i) => AppMenuEntry(
                  value: _pdfStartPage + i,
                  label: _labelForPage(
                    _pdfStartPage + i,
                  ),
                ),
              ),
              onSelected: (int? value) {
                if (value == null) return;
                setState(() {
                  _pdfEndPage = value;
                  _refreshPreview();
                });
              },
            ),
          ),
          Padding(
            padding: kPrintingRowPadding,
            child: Text(
              pdfPageRangeSummary(
                startPage: _pdfStartPage,
                endPage: _pdfEndPage,
                totalPages: _totalPdfPages,
                pagesPerSheet: _pagesPerSheet,
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    ],
    PrintingSectionCard(
      title: 'הגדרות דף',
      icon: FluentIcons.options_24_regular,
      children: [
        if (widget.createPdfOverrideWithMargin != null) _marginRow(min: 0),
        PrintingDropdownRow(
          label: 'גודל דף',
          child: AppDropdownField<PdfPageFormat>(
            value: format,
            entries: formats.entries
                .map(
                  (entry) => AppMenuEntry(value: entry.key, label: entry.value),
                )
                .toList(),
            onSelected: (PdfPageFormat? value) {
              if (value == null) {
                return;
              }
              PrintChoices.remember(pageFormat: formats[value]);
              setState(() {
                format = value;
                _refreshPreview();
              });
            },
          ),
        ),
        PrintingOrientationDropdownRow(
          value: orientation,
          onChanged: (value) {
            orientation = value;
            PrintChoices.remember(orientation: value.name);
            setState(_refreshPreview);
          },
        ),
        PrintingPagesPerSheetDropdownRow(
          value: _pagesPerSheet,
          onChanged: _setPagesPerSheet,
        ),
      ],
    ),
  ];

  /// סיכום הטווח הנבחר; כשהטווח הוא הספר כולו אומרים זאת במפורש.
  String _rangeSummary(int totalLines) {
    final selected = (_limitPrintEnd(startLine, endLine) - startLine).clamp(
      0,
      totalLines,
    );
    return totalLines > 0 && selected == totalLines
        ? 'כל הספר נבחר ($totalLines שורות)'
        : '$selected שורות נבחרו מתוך $totalLines';
  }

  /// הגדרות ההדפסה של טקסט: טווח, טקסט ועמוד.
  List<Widget> _buildTextSettings(
    ColorScheme colorScheme, {
    required int totalLines,
    required bool isPrebuiltMode,
  }) => [
    _buildDestinationCard(context),

    // כותרת טווח הדפסה — מוסתר במצב בלוקים מוכנים (מפרשים)
    if (!isPrebuiltMode) ...[
      PrintingSectionCard(
        title: 'טווח הדפסה',
        icon: FluentIcons.document_page_number_24_regular,
        children: [
          Padding(
            padding: kPrintingRowPadding,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                _rangeSummary(totalLines),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          _buildAnchorDropdownRow(
            label: 'התחלה',
            anchor: _startAnchor,
            isStart: true,
            totalLines: totalLines,
          ),
          _buildAnchorDropdownRow(
            label: 'עד',
            anchor: _endAnchor,
            isStart: false,
            totalLines: totalLines,
          ),
          ?_buildPrintLimitHint(colorScheme),
          PrintingSwitchRow(
            label: 'כלול מפרשים',
            value: _includeCommentaries,
            onChanged: (value) {
              PrintChoices.remember(includeCommentaries: value);
              setState(() {
                _includeCommentaries = value;
                _syncDestinationWithProtection();
                _refreshPreview();
              });
            },
          ),
          if (_includeCommentaries && widget.book?.versionTitle == null)
            PrintingSwitchRow(
              label: context.settingsText('כלול ציוני מפרשים'),
              value: _includeCommentaryMarkers,
              onChanged: (value) => setState(() {
                PrintChoices.remember(includeCommentaryMarkers: value);
                _includeCommentaryMarkers = value;
                _refreshPreview();
              }),
            ),
          if (_includeCommentaries &&
              widget.availableCommentators?.isNotEmpty == true)
            FilterChipsSelector<String>(
              items: widget.availableCommentators!,
              selectedItems: _selectedCommentators,
              labelBuilder: (name) => name,
              onSelectionChanged: (selected) => setState(() {
                _selectedCommentators = List.of(selected);
                _syncDestinationWithProtection();
                _refreshPreview();
              }),
            ),
          if (widget.supportsContinuousText)
            PrintingSwitchRow(
              label: 'טקסט רציף',
              value: _continuousText,
              onChanged: (value) => setState(() {
                _continuousText = value;
                _refreshPreview();
              }),
            ),
          PrintingSwitchRow(
            label: 'כלול הערות אישיות',
            value: _includePersonalNotes,
            onChanged: (value) {
              PrintChoices.remember(includePersonalNotes: value);
              setState(() {
                _includePersonalNotes = value;
                if (!value) {
                  _personalNotesCache = null;
                }
                _refreshPreview();
              });
            },
          ),
        ],
      ),
    ],

    // הגדרות טקסט
    PrintingSectionCard(
      title: 'הגדרות טקסט',
      icon: FluentIcons.text_font_24_regular,
      children: [
        // בוררי הגופן והגודל מוסתרים כשהיעד Word.
        if (_destination != _PrintDestination.word) ...[
          PrintingSliderRow(
            label: 'גודל גופן',
            value: fontSize,
            min: 10,
            max: 50,
            displayValue: fontSize.toInt().toString(),
            onChanged: (value) {
              setState(() {
                fontSize = value;
              });
            },
            onChangeEnd: (value) {
              fontSize = value;
              PrintChoices.remember(fontSize: value);
              setState(_refreshPreview);
            },
          ),
          PrintingDropdownRow(
            label: 'גופן',
            child: AppDropdownField<String>(
              value: fontName,
              enableSearch: true,
              decoration: const InputDecoration(
                hintText: 'חיפוש גופן',
              ),
              entries: fontNames.entries
                  .map(
                    (entry) => AppMenuEntry(
                      value: entry.key,
                      label: entry.value,
                    ),
                  )
                  .toList(),
              onSelected: (value) {
                if (value == null) return;
                PrintChoices.remember(font: value);
                _rememberedFontReady = null;
                setState(() {
                  fontName = value;
                  _refreshPreview();
                });
              },
            ),
          ),
        ],
        PrintingSwitchRow(
          label: 'הדפסה עם ניקוד',
          value: !_removeNikud,
          onChanged: (value) {
            setState(() {
              _removeNikud = !value;
              _refreshPreview();
            });
          },
        ),
        PrintingSwitchRow(
          label: 'הדפסה עם טעמים',
          value: !_removeTaamim,
          onChanged: (value) {
            setState(() {
              _removeTaamim = !value;
              _refreshPreview();
            });
          },
        ),
        PrintingDropdownRow(
          label: 'שם הוי"ה',
          child: AppDropdownField<HolyNameDisplay>(
            value: _holyName,
            entries: [
              AppMenuEntry(
                value: HolyNameDisplay.asIs,
                label: 'ככתבו',
              ),
              AppMenuEntry(
                value: HolyNameDisplay.kufKuf,
                label: 'יקוק',
              ),
              AppMenuEntry(
                value: HolyNameDisplay.daletDalet,
                label: 'ידוד',
              ),
              AppMenuEntry(
                value: HolyNameDisplay.hehApostrophe,
                label: "ה'",
              ),
              AppMenuEntry(
                value: HolyNameDisplay.doubleYod,
                label: 'יי',
              ),
            ],
            onSelected: (value) {
              if (value == null) return;
              setState(() {
                _holyName = value;
                _refreshPreview();
              });
            },
          ),
        ),
        if (!_divineNames.isEmpty)
          PrintingSwitchRow(
            label: 'שאר שמות הקודש בכינוי',
            value: _substituteDivineNames,
            onChanged: (value) {
              setState(() {
                _divineNamesDisplay = value
                    ? DivineNamesDisplay.substitute
                    : DivineNamesDisplay.asIs;
                _refreshPreview();
              });
            },
          ),
      ],
    ),

    // הגדרות עמוד
    PrintingSectionCard(
      title: 'הגדרות עמוד',
      icon: FluentIcons.document_24_regular,
      children: [
        _marginRow(min: 10),
        PrintingDropdownRow(
          label: 'גודל עמוד',
          child: AppDropdownField<PdfPageFormat>(
            value: format,
            entries: formats.entries
                .map(
                  (entry) => AppMenuEntry(
                    value: entry.key,
                    label: entry.value,
                  ),
                )
                .toList(),
            onSelected: (PdfPageFormat? value) {
              if (value == null) {
                return;
              }
              PrintChoices.remember(pageFormat: formats[value]);
              setState(() {
                format = value;
                _refreshPreview();
              });
            },
          ),
        ),
        PrintingOrientationDropdownRow(
          value: orientation,
          onChanged: (value) {
            PrintChoices.remember(orientation: value.name);
            setState(() {
              orientation = value;
              _refreshPreview();
            });
          },
        ),
        // N-up לא רלוונטי לייצוא Word.
        if (_destination != _PrintDestination.word)
          PrintingPagesPerSheetDropdownRow(
            value: _pagesPerSheet,
            onChanged: _setPagesPerSheet,
          ),
      ],
    ),
  ];

  /// שורת הפעולות (ייצא/הדפסה) בתחתית פאנל ההגדרות — קבועה מחוץ לאזור הגלילה.
  Widget _buildPrintExportFooter(BuildContext context) {
    final isPrint = _destination == _PrintDestination.printer;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Row(
        children: [
          Expanded(
            child: ActionButton.neutral(
              text: 'ביטול',
              onPressed: _isPrinting ? null : () => Navigator.of(context).pop(),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _isPrinting
                ? ActionButton.recommended(
                    text: _printProgress!,
                    iconWidget: SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    onPressed: null,
                  )
                : ActionButton.recommended(
                    text: isPrint ? 'הדפסה' : 'שמירה',
                    icon: isPrint
                        ? FluentIcons.print_24_regular
                        : FluentIcons.save_24_regular,
                    onPressed: () => _performDestinationAction(context),
                  ),
          ),
        ],
      ),
    );
  }

  /// כרטיס בחירת יעד ההדפסה — בראש הפאנל. הכפתור התחתון והפאנל מתעדכנים לפיו.
  Widget _buildDestinationCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PrintingSectionCard(
          title: 'שמור לקובץ או הדפס',
          icon: FluentIcons.print_24_regular,
          children: [
            Padding(
              padding: kPrintingRowPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'בחר יעד הדפסה',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  AppDropdownField<_PrintDestination>(
                    value: _destination,
                    entries: [
                      const AppMenuEntry(
                        value: _PrintDestination.printer,
                        label: 'הדפס',
                      ),
                      if (_supportsPdf)
                        const AppMenuEntry(
                          value: _PrintDestination.pdf,
                          label: 'שמור ל-PDF',
                        ),
                      if (_supportsWord)
                        const AppMenuEntry(
                          value: _PrintDestination.word,
                          label: 'שמור ל-Word',
                        ),
                    ],
                    onSelected: (value) {
                      if (value != null) _setDestination(value);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  /// תצוגה מקדימה של עמודי ההדפסה כתמונות מרוסטרות. נמנעת משימוש ב-PdfViewer
  /// כדי שלא להעסיק את ה-worker היחיד של pdfrx בזמן רסטור.
  Widget _buildImagePreview(ColorScheme colorScheme) {
    // פריסת ה-N-up: מספר עמודי-מקור בכל גיליון.
    final (rows, cols) = switch (_pagesPerSheet) {
      2 => (1, 2),
      4 => (2, 2),
      _ => (1, 1),
    };
    final cells = rows * cols;

    return ClipRRect(
      borderRadius: AppTokens.borderRadiusAll,
      child: AnimatedBuilder(
        animation: _preview,
        builder: (context, _) {
          if (_preview.failed) {
            return const OtzariaErrorState(
              title: 'לא ניתן להכין תצוגה מקדימה',
              isCompact: true,
            );
          }

          final pageCount = _preview.pageCount;

          // אין עדיין תמונות — מציגים אינדיקטור טעינה (גם בזמן busy וגם בריק).
          if (pageCount == 0) {
            if (_preview.busy) {
              // נגלל: בפריסה צרה אזור התצוגה נמוך מהאינדיקטור וההסבר.
              return Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: colorScheme.primary),
                      const SizedBox(height: 16),
                      Text(
                        'מכין תצוגה מקדימה...',
                        style: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SlowPreviewHint(),
                    ],
                  ),
                ),
              );
            }
            return Center(
              child: Text(
                'אין תצוגה מקדימה',
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
            );
          }

          final sheetCount = cells <= 1
              ? pageCount
              : (pageCount + cells - 1) ~/ cells;
          final list = ScrollablePositionedListScrollbar(
            scrollController: _itemScrollController,
            itemCount: sheetCount,
            child: ScrollablePositionedList.separated(
              itemScrollController: _itemScrollController,
              itemPositionsListener: _itemPositionsListener,
              padding: const EdgeInsets.all(16),
              itemCount: sheetCount,
              separatorBuilder: (_, _) => const SizedBox(height: 16),
              itemBuilder: (context, index) {
                return Center(
                  child: _buildSheet(
                    index,
                    rows,
                    cols,
                    colorScheme,
                  ),
                );
              },
            ),
          );

          return Row(
            children: [
              // חלונית הניווט נפתחת/נסגרת ברוחב מונפש.
              AnimatedSize(
                duration: AppMotion.duration(context, AppTokens.animNormal),
                curve: Curves.easeInOut,
                child: _showThumbnails
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildThumbnailsPane(
                            rows,
                            cols,
                            colorScheme,
                          ),
                          VerticalDivider(
                            width: 1,
                            color: colorScheme.outlineVariant,
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
              Expanded(child: list),
            ],
          );
        },
      ),
    );
  }

  /// מספר הגיליונות בתצוגה המקדימה, או null כשאין בין מה לנווט.
  /// הניווט זמין ברגע שמספר הגיליונות ידוע, גם לפני רינדורם.
  int? _navigableSheetCount() {
    final cells = switch (_pagesPerSheet) {
      2 => 2,
      4 => 4,
      _ => 1,
    };
    final pageCount = _preview.pageCount;
    final sheetCount = cells <= 1
        ? pageCount
        : (pageCount + cells - 1) ~/ cells;
    return sheetCount > 1 ? sheetCount : null;
  }

  /// פקדי ניווט בסרגל העליון: כפתור "ניווט" (מחליף תצוגה מוקטנת) ובורר "עמוד".
  Widget _buildTopBarNav(int sheetCount) {
    final currentSheet = _currentPreviewItem.clamp(
      0,
      sheetCount > 0 ? sheetCount - 1 : 0,
    );
    final colorScheme = Theme.of(context).colorScheme;

    void toggleThumbnails() {
      setState(() => _showThumbnails = !_showThumbnails);
      if (!_showThumbnails) _preview.showSheets({}, thumbnails: true);
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _showThumbnails
            ? ActionButton.recommended(
                text: 'ניווט',
                icon: FluentIcons.navigation_24_regular,
                onPressed: toggleThumbnails,
              )
            : ActionButton.neutral(
                text: 'ניווט',
                icon: FluentIcons.navigation_24_regular,
                onPressed: toggleThumbnails,
              ),
        const SizedBox(width: 12),
        Text(
          'עמוד',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: AppTokens.spaceSM),
        SizedBox(
          width: 96,
          child: AppDropdownField<int>(
            value: currentSheet + 1,
            enableSearch: true,
            entries: List.generate(
              sheetCount,
              (i) => AppMenuEntry(value: i + 1, label: '${i + 1}'),
            ),
            onSelected: (value) {
              if (value == null || !_itemScrollController.isAttached) {
                return;
              }
              AppMotion.scroll(
                context,
                AppTokens.animPanelSlide,
                animate: (duration) => _itemScrollController.scrollTo(
                  index: value - 1,
                  duration: duration,
                  curve: Curves.easeInOut,
                ),
                jump: () => _itemScrollController.jumpTo(index: value - 1),
              );
            },
          ),
        ),
      ],
    );
  }

  /// חלונית תצוגות מוקטנות של הגיליונות כפי שיודפסו (כולל פריסת N-up); לחיצה
  /// מנווטת לגיליון.
  Widget _buildThumbnailsPane(
    int rows,
    int cols,
    ColorScheme colorScheme,
  ) {
    final cells = rows * cols;
    final sheetCount = cells <= 1
        ? _preview.pageCount
        : (_preview.pageCount + cells - 1) ~/ cells;
    // רקע מובחן מהתצוגה, כדי שהרצועה תיקרא כסרגל צד ולא כחלק מהדף.
    return ColoredBox(
      color: colorScheme.surfaceContainer,
      child: SizedBox(
        width: 132,
        child: ScrollablePositionedList.separated(
          itemPositionsListener: _thumbnailPositionsListener,
          padding: const EdgeInsets.all(8),
          itemCount: sheetCount,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            final selected = i == _currentPreviewItem;
            return Semantics(
              button: true,
              selected: selected,
              label: 'גיליון ${i + 1}',
              excludeSemantics: true,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () {
                    if (!_itemScrollController.isAttached) return;
                    AppMotion.scroll(
                      context,
                      AppTokens.animPanelSlide,
                      animate: (duration) => _itemScrollController.scrollTo(
                        index: i,
                        duration: duration,
                        curve: Curves.easeInOut,
                      ),
                      jump: () => _itemScrollController.jumpTo(index: i),
                    );
                  },
                  child: Column(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: selected
                                ? colorScheme.primary
                                : colorScheme.outlineVariant,
                            width: selected ? 2 : 1,
                          ),
                        ),
                        child: _buildSheet(
                          i,
                          rows,
                          cols,
                          colorScheme,
                          thumbnail: true,
                        ),
                      ),
                      Text(
                        '${i + 1}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: selected
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// עוטף תוכן גיליון ברקע לבן + צל.
  Widget _decoratedSheet(Widget child, ColorScheme colorScheme) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.pageWhite,
        boxShadow: AppShadows.floating(colorScheme),
      ),
      child: child,
    );
  }

  /// בונה את הגיליון מספר [sheetIndex] כפי שיודפס בפועל — עמוד יחיד, או פריסת
  /// [rows]x[cols] של N-up (הראשון מימין, כל עמוד ממורכז בתאו), תואם ל-_composeNUp.
  /// משותף לתצוגה הראשית ולחלונית התצוגות המוקטנות.
  Widget _buildSheet(
    int sheetIndex,
    int rows,
    int cols,
    ColorScheme colorScheme, {
    bool thumbnail = false,
  }) {
    final cells = rows * cols;
    if (cells <= 1) {
      return _decoratedSheet(
        _buildPreviewPage(sheetIndex, thumbnail: thumbnail),
        colorScheme,
      );
    }
    final start = sheetIndex * cells;
    final sheetFormat = _effectivePageFormat(format);
    return _decoratedSheet(
      AspectRatio(
        aspectRatio: sheetFormat.width / sheetFormat.height,
        child: Column(
          children: List.generate(rows, (row) {
            return Expanded(
              child: Row(
                children: List.generate(cols, (col) {
                  final index = start + row * cols + col;
                  if (index >= _preview.pageCount) {
                    return const Expanded(child: SizedBox());
                  }
                  return Expanded(
                    child: Center(
                      child: _buildPreviewPage(index, thumbnail: thumbnail),
                    ),
                  );
                }),
              ),
            );
          }),
        ),
      ),
      colorScheme,
    );
  }

  Widget _buildPreviewPage(int index, {required bool thumbnail}) {
    final size = _preview.pageSize(index);
    final image = _preview.image(index, thumbnail: thumbnail);
    return AspectRatio(
      aspectRatio: size.width / size.height,
      child: image == null
          ? const Center(
              child: LoadingIndicator(size: AppTokens.iconMD, strokeWidth: 2),
            )
          : RawImage(
              image: image,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
            ),
    );
  }

  // שימוש בקבועים מ-AppFonts
  Map<String, String> get fonts => AppFonts.fontPaths;
  Map<String, String> get fontNames {
    // כולל את כל הגופנים הזמינים, גם מהמערכת, אך לא גופנים לתצוגה בלבד
    // (iOS): להדפסה צריך את בתי הגופן.
    final Map<String, String> allFonts = {};
    for (final font in AppFonts.fontsWithFiles) {
      allFonts[font.value] = font.label;
    }
    return allFonts;
  }

  /// גדלי הדף, אותם בהדפסת PDF מוכן ובהדפסת טקסט.
  final Map<PdfPageFormat, String> formats = {
    PdfPageFormat.a4: 'A4',
    PdfPageFormat.letter: 'Letter',
    PdfPageFormat.legal: 'Legal',
    PdfPageFormat.a5: 'A5',
    PdfPageFormat.a3: 'A3',
  };
}

enum _ExportFormat {
  word('docx'),
  pdf('pdf');

  final String extension;
  const _ExportFormat(this.extension);
}

/// יעד הפעולה מהפאנל: הדפסה למדפסת, שמירה ל-PDF או שמירה ל-Word.
/// הסדר קבוע — האינדקס נשמר ב-Settings.
enum _PrintDestination { pdf, word, printer }

/// קישורי [links] לפי שורת מקור (1-based) בטווח [first, last], בסדרם המקורי:
/// כל שורה בהדפסה מסננת רק את קישוריה ולא את כל קישורי הטווח.
@visibleForTesting
Map<int, List<Link>> groupLinksBySourceLine(
  List<Link> links,
  int first,
  int last,
) {
  final byLine = <int, List<Link>>{};
  for (final link in links) {
    final start = link.index1;
    if (start >= first && start <= last) (byLine[start] ??= []).add(link);
    final end = min(link.index1End ?? start, last);
    for (var line = max(start + 1, first); line <= end; line++) {
      (byLine[line] ??= []).add(link);
    }
  }
  return byLine;
}

/// קישורי הטווח להדפסה — אותו מקור של חלונית המפרשים: קישורי הספר לפי מקורו,
/// קישורי המשתמש וקישורים חוצי-מסדים.
@visibleForTesting
Future<List<Link>> loadPrintRangeLinks(
  TextBook book, {
  required int startIndex,
  required int endIndex,
  required List<String> targetBookTitles,
  required List<Link> fallback,
  TextBookRepository? repository,
}) async {
  try {
    return await (repository ??
            TextBookRepository(fileSystem: FileSystemData.instance))
        .getBookLinksInRange(
          book,
          startIndex: startIndex,
          endIndex: endIndex,
          targetBookTitles: targetBookTitles,
        );
  } catch (e) {
    // fallback אינו מסונן לטווח שנבחר — הכשל חייב להיות גלוי בלוג.
    debugPrint('[Print] range links load failed for "${book.title}": $e');
    return fallback;
  }
}
