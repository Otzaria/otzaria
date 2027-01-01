import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/utils/reader_context_menu.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/bookmarks/utils/section_bookmark.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/core/share/shared_selection.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/personal_notes/utils/create_personal_note.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_selection.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_dispatcher.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/text_book/utils/reader_paragraph_copy.dart';
import 'package:otzaria/text_book/utils/reader_plugin_menu_entries.dart';
import 'package:otzaria/text_book/utils/text_mark_selection.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart'
    show buildPageShapePluginSelectionPayload;
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/text_book/view/selection/plugin_selection_payload.dart';
import 'package:otzaria/text_book/view/selection/selected_text_print.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_display/view/copy_as_menu.dart';
import 'package:otzaria/tools/dictionary/dictionary_context_menu_entries.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../repository/daf_selection_sources.dart';
import '../repository/daf_source_coverage.dart';
import '../utils/fixed_page_source_index.dart';

/// מה שתחת המצביע בפתיחת תפריט ההקשר: הבחירה, מקור הקטע, המילה ומספרה במקור.
typedef DafMenuTarget = ({
  DafSelectionController selection,
  List<DafTextSource> sources,
  String? word,
  int? sourceWord,
});

/// בחירה שנמצאה במדויק בשורות הספר כפי שהן מוצגות בקורא הרגיל: משורה [line]
/// בעמודה [column] עד שורה [lineEnd]; ב-[text] מעבר שורה בין שורות הספר.
typedef DafBookSelection = ({int line, int lineEnd, int column, String text});

/// מילות מקור אחד שהבחירה מכסה, וטקסט העמוד שנבחר מתוכו.
typedef DafSourceSelection = ({DafSourceRange range, String text});

/// פעולות הבחירה שהמארח מספק לקורא: העתקה, גרירה החוצה ותפריט הקשר.
abstract interface class DafSelectionHost {
  Future<void> copy(DafSelectionController selection);
  Future<SelectedTextDragContent?> dragContent(
    DafSelectionController selection,
  );
  Future<bool> prepareContextMenu(DafSelectionController selection);
  List<AppContextMenuEntry> contextMenu(
    BuildContext context,
    Offset position,
    DafMenuTarget target,
  );
}

/// שורות [book] שהמקורות נוגעים בהן, ממוינות. [complete] כשכל המקורות ממנו.
@visibleForTesting
({List<int> lines, bool complete}) dafBookLines(
  List<DafTextSource> sources,
  TextBook book,
  int lineCount,
) {
  final lines = <int>{};
  for (final source in sources) {
    final line = source.lineIndex;
    if (_isBookSource(source, book) &&
        line != null &&
        line >= 0 &&
        line < lineCount) {
      lines.add(line);
    }
  }
  return (
    lines: lines.toList()..sort(),
    complete: lines.isNotEmpty && lines.length == sources.length,
  );
}

/// על מה הדיווח מצביע: שורה בספר הפתוח ([source] null), או שורה בספר אחר
/// שכל המקורות ממנו (מפרש, #8631).
typedef DafReportTarget = ({DafCoveredSource? source, int line});

/// ספר המפרש ושורתו הגולמית, לטופס הדיווח.
typedef DafReportSource = ({TextBook book, String line});

/// ספר רשמי לפי זהות המקור, כולל ספרי מפרשים שאינם מוצגים בעץ.
@visibleForTesting
TextBook? dafReportBook(Library library, DafCoveredSource source) => library
    .getIndexableBooks()
    .whereType<TextBook>()
    .where(
      (b) =>
          b.runtimeType == TextBook &&
          b.id == source.bookId &&
          b.title == source.title &&
          b.versionTitle == null &&
          b.isOfficialLibraryBook,
    )
    .firstOrNull;

/// הספר והשורה לדיווח על טעות. null כשאין ספר ושורה ודאיים: בחירה בלי
/// מקור, בחירה שחלקה מהספר וחלקה ממפרש, או מכמה ספרים — כדי שהטופס לא
/// יסמן מילים בטקסט אחר.
@visibleForTesting
DafReportTarget? dafReportTarget({
  required TextBook book,
  required List<DafTextSource> sources,
  required int? exactLine,
  required int line,
  required bool hasText,
}) {
  if (exactLine != null) return (source: null, line: exactLine);
  final others = [
    for (final s in sources)
      if (!_isBookSource(s, book)) s,
  ];
  if (others.isEmpty) {
    return sources.isEmpty && hasText ? null : (source: null, line: line);
  }
  if (others.length != sources.length) return null;
  final covered = others.whereType<DafCoveredTextSource>().toList();
  if (covered.length != others.length ||
      covered.map((s) => s.bookId).toSet().length != 1) {
    return null;
  }
  final lines = covered.map((s) => s.lineIndex).whereType<int>().toList()
    ..sort();
  if (lines.isEmpty) return null;
  return (source: covered.first.covered, line: lines.first);
}

/// המקורות שהבחירה מכסה, מאוחדים על פני העמודים, עם הטקסט שנבחר מכל אחד.
/// null כשחלק מהטקסט שנבחר אינו מקושר למקור, או כשעמוד בבחירה אינו רשום.
@visibleForTesting
List<DafSourceSelection>? dafSelectionSourceTexts(
  DafSelectionController selection,
) {
  final start = selection.start, end = selection.end;
  if (start == null || end == null) return null;
  final ranges = <(String, String?, int?), DafSourceRange>{};
  final pieces = <(String, String?, int?), List<String>>{};
  for (var page = start.page; page <= end.page; page++) {
    final index = selection.indexOf(page);
    if (index == null) return null;
    for (final MapEntry(key: element, value: (from, to))
        in selection.ranges(page).entries) {
      final fragment = index.fragments[element]!;
      var covered = from;
      for (final span in fragment.sources) {
        final a = math.max(from, span.start), b = math.min(to, span.end);
        if (a >= b) continue;
        if (fragment.text.substring(covered, a).trim().isNotEmpty ||
            span.source.ref.isEmpty) {
          return null;
        }
        covered = b;
        final text = fragment.text.substring(a, b);
        if (text.trim().isEmpty) continue;
        for (final r in index.sourcesForRange(DafTextRange(element, a, b))) {
          final key = (r.source.ref, r.source.title, r.source.lineIndex);
          final old = ranges[key];
          ranges[key] = old == null
              ? r
              : DafSourceRange(
                  old.source,
                  old.sourceIndex,
                  math.min(old.wordStart, r.wordStart),
                  math.max(old.wordEnd, r.wordEnd),
                );
          (pieces[key] ??= []).add(text);
        }
      }
      if (fragment.text.substring(covered, to).trim().isNotEmpty) return null;
    }
  }
  return [
    for (final MapEntry(:key, value: range) in ranges.entries)
      (
        range: range,
        text: pieces[key]!.join(' ').replaceAll(_space, ' ').trim(),
      ),
  ];
}

// רווח לפי כלל המילים של DAF-FORMAT ([isSpaceUnit]); ה-\s של Dart מחמיץ את U+0085.
final _space = RegExp(r'[\s\u0085]+');

bool _isBookSource(DafTextSource source, TextBook book) =>
    source is DafCoveredTextSource
    ? matchesFixedPageSource(book, source.covered)
    : source.title == book.title;

/// שורת המקור של [source] ב-[book] כפי שהיא מוצגת, או null.
(int, String)? _bookLine(
  DafTextSource source,
  TextBook book,
  String? Function(int line) renderedLine,
) {
  final line = source.lineIndex;
  if (!_isBookSource(source, book) || line == null || line < 0) return null;
  final text = renderedLine(line);
  return text == null ? null : (line, text);
}

/// מקום הבחירה בשורות [book] המוצגות. כל מקור הוא שורת ספר, וטקסט כל אחד
/// נמצא פעם אחת בדיוק בין מילותיו; השורות רצופות, והבחירה רציפה ביניהן.
/// בחירה שכוללת מקור מספר אחר (רש"י, תוספות) היא null: לשורותיו אין עמודות
/// בספר הפתוח, ותוסף או הערה היו מקבלים עוגן לחלק מהבחירה בלבד.
@visibleForTesting
DafBookSelection? dafExactBookSelection({
  required List<DafSourceSelection>? sources,
  required TextBook book,
  required String? Function(int line) renderedLine,
}) {
  if (sources == null || sources.isEmpty) return null;
  final found = <({int line, int start, int end, String text, String row})>[];
  for (final (:range, :text) in sources) {
    final at = _bookLine(range.source, book, renderedLine);
    final tokens = [
      for (final (a, b) in wordRanges(text)) text.substring(a, b),
    ];
    if (at == null || tokens.isEmpty) return null;
    final (line, row) = at;
    final words = wordRanges(row);
    if (range.wordStart < 0 ||
        range.wordEnd > words.length ||
        range.wordStart >= range.wordEnd) {
      return null;
    }
    final from = words[range.wordStart].$1;
    final span = row.substring(from, words[range.wordEnd - 1].$2);
    final pattern = RegExp(tokens.map(RegExp.escape).join(_space.pattern));
    final matches = pattern.allMatches(span).toList();
    if (matches.length != 1) return null;
    final m = matches.single;
    found.add((
      line: line,
      start: from + m.start,
      end: from + m.end,
      text: m.group(0)!,
      row: row,
    ));
  }
  found.sort((a, b) => a.line.compareTo(b.line));
  for (var i = 0; i < found.length; i++) {
    final f = found[i];
    if (i > 0 && f.line != found[i - 1].line + 1) return null;
    final words = wordRanges(f.row);
    if (i > 0 && f.start != words.first.$1) return null;
    if (i < found.length - 1 && f.end != words.last.$2) return null;
  }
  return (
    line: found.first.line,
    lineEnd: found.last.line,
    column: found.first.start,
    text: found.map((f) => f.text).join('\n'),
  );
}

/// עמודת המילה [word] של [source] בשורת הספר, כשהמילה שם זהה ל-[text].
@visibleForTesting
int? dafExactWordColumn({
  required DafTextSource? source,
  required int? word,
  required String? text,
  required TextBook book,
  required String? Function(int line) renderedLine,
}) {
  if (source == null || word == null || text == null) return null;
  final found = _bookLine(source, book, renderedLine);
  if (found == null) return null;
  final words = wordRanges(found.$2);
  if (word < 0 || word >= words.length) return null;
  final (a, b) = words[word];
  return found.$2.substring(a, b) == text.trim() ? a : null;
}

/// הודעת המשתמש לכשל בהכנת הדפסת בחירה: מגבלת המו"ל רק כשזו הסיבה.
@visibleForTesting
({String text, bool isError}) dafPrintErrorMessage(Object error) =>
    switch (error) {
      DafPrintLimitError(maxLines: final max?) => (
        text: PdfMessages.printLimitedByPublisher(max),
        isError: false,
      ),
      DafPrintLimitError() => (
        text: PdfMessages.printSelectionRangeUnavailable,
        isError: false,
      ),
      _ => (text: CommonMessages.loadFailed, isError: true),
    };

/// הבחירה בצורת הדף עוברת דרך מסלולי הקורא הרגיל: דיווח ללשונית, העתקה
/// בפרופיל ההעתקה, תפריט ההקשר והדפסת קטע.
class DafSelectionActions implements DafSelectionHost {
  DafSelectionActions({
    required this.tab,
    required this.settings,
    required this.coveredText,
    required this.fallbackLine,
    required this.showSegmentCommentary,
    required this.openSidebarTab,
    this.onSelectedTextChanged,
    this.openLeftPaneTab,
    this.currentSelection,
    this.verifiedSources,
    this.completeReportSources,
  });

  final TextBookTab tab;
  final SettingsState Function() settings;

  /// טקסט הבחירה אחרי אימות מגבלות המו"ל של כל מקור, עם ההגנה המשולבת.
  final Future<DafCoveredText> Function(
    DafSelectionController selection, {
    bool forPrint,
  })
  coveredText;

  /// שורת הספר לכותרת ההעתקה כשהבחירה אינה ממופה לספר (למשל ברש"י).
  final int Function() fallbackLine;
  final ValueChanged<List<DafTextSource>> showSegmentCommentary;
  final ValueChanged<int> openSidebarTab;
  final void Function(String? text, int? lineIndex, int? column)?
  onSelectedTextChanged;
  final void Function(int, {String? searchText})? openLeftPaneTab;
  final DafSelectionController? Function()? currentSelection;
  final Future<List<DafTextSource>> Function()? verifiedSources;
  final Future<List<DafTextSource>> Function()? completeReportSources;

  String? _text;
  DafBookSelection? _exact;
  List<DafTextSource> _sources = const [];
  Object? _checkedSelection;
  ({Object key, DafReportTarget target})? _preparedReport;
  Object? _pendingSelection;
  Future<void>? _pendingCheck;
  int _revision = 0;
  bool _reported = false;
  bool _disposed = false;
  bool _printPending = false;

  /// נקרא כשהקורא נסגר: פעולה שעוד ממתינה לא תדווח ללשונית ולא תציג הודעה.
  void dispose() {
    _disposed = true;
    _revision++;
  }

  /// הטקסט המסומן כפי שדווח ללשונית: מיפוי מדויק לספר, או טקסט שעבר את
  /// מגבלות כל מקורותיו. null כשהבחירה חורגת ממגבלה או עוד לא נבדקה.
  @visibleForTesting
  String? get selectedText => _text;

  /// מקום הבחירה בשורת הספר, כשהוא ידוע במדויק.
  @visibleForTesting
  DafBookSelection? get bookSelection => _exact;

  RenderSettings _renderSettings(TextBookLoaded state) =>
      RenderSettings.fromProfile(state.bodyDisplayProfile);

  String? Function(int line) _renderedLine(TextBookLoaded state) {
    final settings = _renderSettings(state);
    String? render(int line, RenderSettings settings) =>
        line < state.content.length && state.isContentLineLoaded(line)
        ? renderSelectionLine(
            rawText: readerLineWithDivineNames(
              state,
              state.content[line],
              line,
            ),
            settings: settings,
          )
        : null;
    if (!settings.removePunctuation) return (line) => render(line, settings);
    // פיסוק עצמאי שהוסתר מזיז את מספור המילים שבמקורות העמוד.
    final unhidden = settings.copyWith(removePunctuation: false);
    return (line) {
      final row = render(line, settings);
      final full = render(line, unhidden);
      return row == null ||
              full == null ||
              wordRanges(row).length != wordRanges(full).length
          ? null
          : row;
    };
  }

  TextBookLoaded? get _state => switch (tab.bloc.state) {
    final TextBookLoaded state => state,
    _ => null,
  };

  static Object? _keyOf(DafSelectionController selection) {
    final a = selection.anchor, e = selection.extent;
    if (a == null || e == null) return null;
    return (
      a.page,
      a.element,
      a.offset,
      e.page,
      e.element,
      e.offset,
      selection.selectedPage,
      selection,
    );
  }

  bool _isCurrent(DafSelectionController selection, Object? key) =>
      !_disposed &&
      _keyOf(selection) == key &&
      (currentSelection == null || identical(currentSelection!(), selection));

  /// מעדכן את הלשונית בבחירה החדשה; קליק בלי בחירה מנקה אותה. תוספים,
  /// קישור ישיר ו-getSelection מקבלים רק טקסט שעבר את מדיניות כל מקור.
  Future<void> selectionChanged(
    DafSelectionController selection,
    List<DafTextSource> sources,
  ) async {
    if (_disposed) return;
    _sources = sources;
    if (!selection.hasSelection) {
      _revision++;
      _checkedSelection = null;
      _pendingSelection = null;
      _report(null, null);
      return;
    }
    final key = _keyOf(selection);
    if (key == _checkedSelection) return;
    if (key == _pendingSelection) {
      await _pendingCheck;
      return;
    }
    final pending = _checkSelection(selection, sources, key, ++_revision);
    _pendingSelection = key;
    _pendingCheck = pending;
    try {
      await pending;
    } finally {
      if (identical(_pendingCheck, pending)) {
        _pendingSelection = null;
        _pendingCheck = null;
      }
    }
  }

  Future<void> _checkSelection(
    DafSelectionController selection,
    List<DafTextSource> sources,
    Object? key,
    int revision,
  ) async {
    final exact = _exactOf(selection);
    final DafCoveredText covered;
    try {
      covered = await coveredText(selection);
    } catch (_) {
      if (revision == _revision && _isCurrent(selection, key)) {
        _checkedSelection = key;
        _report(null, null);
      }
      return;
    }
    if (revision != _revision || !_isCurrent(selection, key)) return;
    _checkedSelection = key;
    final text = covered.text;
    final verifiedLines = covered.exclusiveBookLines;
    if (exact != null &&
        verifiedLines.length == exact.lineEnd - exact.line + 1 &&
        Iterable<int>.generate(
          verifiedLines.length,
          (offset) => exact.line + offset,
        ).every(verifiedLines.contains)) {
      _report(exact.text, exact.line, exact);
      return;
    }
    final state = _state;
    final line = state == null
        ? null
        : dafBookLines(
            sources,
            state.book,
            state.content.length,
          ).lines.firstOrNull;
    _report(text.trim().isEmpty ? null : text, line);
  }

  DafBookSelection? _exactOf(DafSelectionController selection) {
    final state = _state;
    if (state == null) return null;
    return dafExactBookSelection(
      sources: dafSelectionSourceTexts(selection),
      book: state.book,
      renderedLine: _renderedLine(state),
    );
  }

  /// מונע מהתפריט ומקיצורים לפעול על טקסט של בחירה קודמת.
  Future<bool> flush(
    DafSelectionController selection, {
    bool verifyCaret = false,
  }) async {
    final key = _keyOf(selection);
    if (!_isCurrent(selection, key)) return false;
    if (selection.hasSelection && _checkedSelection == key) return true;
    _report(null, null);
    final verify = verifiedSources;
    List<DafTextSource> sources = const [];
    if (verify == null) {
      sources = selection.selectedSourcesNow() ?? const [];
    } else if (selection.hasSelection || verifyCaret) {
      try {
        sources = await verify();
      } catch (_) {
        // בלי זהות מאומתת אין פסקת מקור לפעולה.
      }
      if (!_isCurrent(selection, key)) return false;
    }
    await selectionChanged(selection, sources);
    return _isCurrent(selection, key);
  }

  void _report(String? text, int? line, [DafBookSelection? exact]) {
    if (_disposed) return;
    if (_reported && text == null && _text == null) return;
    _reported = true;
    _text = text;
    _exact = text == null ? null : exact;
    if (exact != null && text != null) {
      onSelectedTextChanged?.call(exact.text, exact.line, exact.column);
      _emitSelectionChanged(exact.text, exact.line, exact);
    } else {
      // מעבר שורה בטקסט המדווח מסמן לתוספים בחירה מדויקת בכמה שורות ספר.
      final flat = text?.replaceAll(_space, ' ');
      onSelectedTextChanged?.call(flat, text == null ? null : line, null);
      if (flat != null) _emitSelectionChanged(flat, line, null);
    }
  }

  /// `reader.selection_changed` כמו בשאר הקוראים, רק עם טקסט שנבדק.
  void _emitSelectionChanged(String text, int? line, DafBookSelection? exact) {
    final state = _state;
    if (state == null) return;
    final limited = limitTextToCopySegments(state.protection, text.trim());
    if (limited.isEmpty) return;
    final index = line ?? fallbackLine();
    unawaited(
      PluginRuntimeDispatcher.instance.dispatchEvent(
        'reader.selection_changed',
        _pluginSelectionPayload(state, limited, index, exact: exact),
      ),
    );
  }

  Map<String, dynamic> _pluginSelectionPayload(
    TextBookLoaded state,
    String text,
    int line, {
    DafBookSelection? exact,
  }) => withSelectionEventDivineNames(
    buildPageShapePluginSelectionPayload(
      selectedText: limitTextToCopySegments(state.protection, text),
      bookTitle: state.book.title,
      sectionIndex: line,
      currentRef: state.currentTitle,
      bookDbId: state.book.id,
      bookType: PluginBookIdentity.typeOf(state.book),
      bookSource: PluginBookIdentity.sourceOf(state.book),
    ),
    state: state,
    lines: state.content,
    paragraphIndex: line,
    anchor: exact == null
        ? null
        : (
            lineStart: exact.line,
            lineEnd: exact.lineEnd,
            startColumn: exact.column,
            pointerColumn: null,
          ),
    settings: _renderSettings(state),
  );

  /// נקרא כשהקורא נפתח: בחירה מתצוגה קודמת אינה שייכת לעמוד.
  void reset() {
    _revision++;
    _sources = const [];
    _checkedSelection = null;
    _preparedReport = null;
    _pendingSelection = null;
    _reported = false;
    _report(null, null);
  }

  void _showCopyError(Object error) {
    if (_disposed) return;
    if (error is DafCopyLimitError) {
      UiSnack.show(TextBookMessages.copyLimitedByPublisher(error.maxLines));
    } else {
      UiSnack.showError(CommonMessages.textCopyError);
    }
  }

  Future<_Covered?> _covered(
    DafSelectionController selection,
    TextBookLoaded state, {
    bool forPrint = false,
  }) async {
    final result = await Future.wait<Object>([
      selection.selectedSources(),
      coveredText(selection, forPrint: forPrint),
    ]);
    final sources = result[0] as List<DafTextSource>;
    final covered = result[1] as DafCoveredText;
    if (covered.text.trim().isEmpty) return null;
    final mapped = dafBookLines(sources, state.book, state.content.length);
    return (
      text: covered.text,
      protection: covered.protection,
      lines: mapped.lines,
      complete: mapped.complete,
      sources: sources,
    );
  }

  /// תוכן ההעתקה והגרירה. כותרת: ספר הבסיס, ובלי שורה ממנו — המקור היחיד,
  /// או בלי כותרת כשהמקור אינו חד-משמעי.
  Future<(({String plainText, String htmlText}), SettingsState)?> _buildCopy(
    DafSelectionController selection,
    TextBookLoaded state, {
    TextDisplayProfile? profile,
  }) async {
    final covered = await _covered(selection, state);
    if (covered == null || _disposed) return null;
    var settingsState = settings();
    TextBook? headerBook;
    int? headerLine;
    if (covered.lines.isEmpty) {
      final titles = {
        for (final s in covered.sources)
          if (s.title?.isNotEmpty == true) s.title!,
      };
      if (titles.length == 1) {
        headerBook = TextBook(title: titles.single);
        headerLine = covered.sources
            .where((s) => s.title == titles.single)
            .map((s) => s.lineIndex)
            .whereType<int>()
            .firstOrNull;
      } else {
        settingsState = settingsState.copyWith(copyWithHeaders: 'none');
      }
    }
    final content = await buildSelectedTextCopy(
      plainText: covered.text,
      selectedIndex: covered.lines.firstOrNull ?? fallbackLine(),
      selectionLineStart: covered.complete ? covered.lines.first : null,
      selectionLineEnd: covered.complete ? covered.lines.last : null,
      sourceContent: state.content,
      textBookState: state,
      settingsState: settingsState,
      headerBookOverride: headerBook,
      headerContentOverride: headerBook == null ? null : const [],
      headerIndexOverride: headerLine,
      copyProfile: profile,
      copyTarget: TextTarget.body,
    );
    return content == null ? null : (content, settingsState);
  }

  @override
  Future<void> copy(
    DafSelectionController selection, {
    TextDisplayProfile? profile,
    bool plainTextOnly = false,
  }) async {
    final state = _state;
    if (_disposed || state == null || !selection.hasSelection) return;
    try {
      final built = await _buildCopy(selection, state, profile: profile);
      if (built == null || _disposed) return;
      final (content, settingsState) = built;
      await writeSelectedTextCopy(
        content,
        fontFamily: settingsState.fontFamily,
        fontSize: state.fontSize,
        plainTextOnly: plainTextOnly,
      );
    } catch (error) {
      _showCopyError(error);
    }
  }

  @override
  Future<SelectedTextDragContent?> dragContent(
    DafSelectionController selection,
  ) async {
    final state = _state;
    if (_disposed || state == null) return null;
    try {
      final built = await _buildCopy(selection, state);
      if (built == null) return null;
      final (content, settingsState) = built;
      return (
        plainText: content.plainText,
        htmlText: content.htmlText,
        fontFamily: settingsState.fontFamily,
        fontSize: state.fontSize,
      );
    } catch (error) {
      _showCopyError(error);
      return null;
    }
  }

  /// מעתיק את שורת הספר [line] כמו "העתק את כל הפסקה" בקורא הרגיל.
  Future<void> copyParagraph(
    int line, {
    TextDisplayProfile? profile,
    bool plainTextOnly = false,
  }) async {
    final state = _state;
    if (_disposed ||
        state == null ||
        line < 0 ||
        line >= state.content.length ||
        !state.isContentLineLoaded(line)) {
      return;
    }
    final text = state.content[line];
    if (text.trim().isEmpty || !ensureCopyAllowed(state.protection, 1)) return;
    final settingsState = settings();
    final copyProfile =
        profile ??
        state.displayProfile(
          target: TextTarget.body,
          channel: TextChannel.copy,
        );
    try {
      await copyParagraphToClipboard(
        processedText: applyTextDisplayProfile(text, copyProfile),
        index: line,
        copyWithHeaders: settingsState.copyWithHeaders,
        copyHeaderFormat: settingsState.copyHeaderFormat,
        headerBook: state.book,
        bookContent: state.content,
        isLineLoaded: state.isContentLineLoaded,
        tableOfContents: state.tableOfContents,
        fontFamily: settingsState.fontFamily,
        fontSize: state.fontSize,
        plainTextOnly: plainTextOnly,
      );
    } catch (_) {
      if (!_disposed) UiSnack.showError(CommonMessages.paragraphCopyError);
    }
  }

  /// קיצורי "העתק עם..." של הלשונית (DynamicShortcutDispatcher).
  Future<void> handleDynamicCopy(
    DynamicCopyRequest request,
    DafSelectionController? selection,
  ) async {
    switch (request.kind) {
      case DynamicShortcutKind.copySelectionWith:
        if (selection != null) {
          unawaited(
            copy(
              selection,
              profile: request.profile,
              plainTextOnly: request.plainTextOnly,
            ),
          );
        }
      case DynamicShortcutKind.copyParagraphWith:
        if (selection == null || !await flush(selection, verifyCaret: true)) {
          return;
        }
        final state = _state;
        if (state == null) return;
        final line = dafBookLines(
          _sources,
          state.book,
          state.content.length,
        ).lines.firstOrNull;
        if (line != null) {
          unawaited(
            copyParagraph(
              line,
              profile: request.profile,
              plainTextOnly: request.plainTextOnly,
            ),
          );
        }
      case DynamicShortcutKind.setTextDisplay:
        break;
    }
  }

  /// מדפיס את הטקסט המסומן במסלול הדפסת הקטע של הקורא הרגיל.
  /// בקשת הדפסת הבחירה, עם ההגנה המשולבת של כל מקורותיה (כיתוב וייצוא).
  @visibleForTesting
  Future<SelectedTextPrintRequest?> preparePrint(
    DafSelectionController selection,
  ) async {
    final state = _state;
    if (_disposed || state == null || !selection.hasSelection) return null;
    final covered = await _covered(selection, state, forPrint: true);
    if (covered == null || _disposed) return null;
    return SelectedTextPrintRequest.capture(
      state: state,
      selectedText: covered.text,
      lineStart: covered.complete ? covered.lines.first : null,
      lineEnd: covered.complete ? covered.lines.last : null,
      verifiedProtection: covered.protection,
    );
  }

  Future<bool> printSelection(
    BuildContext context,
    DafSelectionController selection,
  ) async {
    if (_disposed || _state == null || !selection.hasSelection) return false;
    if (_printPending) return true;
    _printPending = true;
    try {
      final SelectedTextPrintRequest? request;
      try {
        request = await preparePrint(selection);
      } catch (error) {
        if (!_disposed) {
          final message = dafPrintErrorMessage(error);
          if (message.isError) {
            UiSnack.showError(message.text);
          } else {
            UiSnack.show(message.text);
          }
        }
        return true;
      }
      if (request == null || _disposed || !context.mounted) {
        return request != null;
      }
      await showSelectedTextPrintingScreen(context, request);
      return true;
    } finally {
      _printPending = false;
    }
  }

  Future<void> _share(DafSelectionController selection) async {
    final state = _state;
    if (state == null) return;
    try {
      final covered = await _covered(selection, state);
      if (covered != null && !_disposed) await shareSelectedText(covered.text);
    } catch (error) {
      _showCopyError(error);
    }
  }

  Future<void> _addNote(
    BuildContext context,
    TextBookLoaded state,
    String? text,
    int line,
    DafBookSelection? exact,
  ) {
    final selected = text?.trim();
    final source = exact == null
        ? null
        : mapPersonalNoteSourceSelection(
            bookId: personalNotesBookKey(state.book),
            lineIndex: exact.line,
            rawLine: state.content[exact.line],
            settings: _renderSettings(state),
            selectedText: exact.text,
            startHint: exact.column,
          );
    return createPersonalNote(
      context,
      isNotesPanelOpen: false,
      bookId: personalNotesBookKey(state.book),
      categoryId: state.book.categoryId,
      lineNumber: line + 1,
      referenceText: selected?.isNotEmpty == true ? selected : null,
      selectedText: selected?.isNotEmpty == true ? selected : null,
      selectionColumn: exact?.column,
      sourceSelectedText: source?.text,
      sourceSelectionOffset: source?.offset,
      punctuationHidden: state.removePunctuation,
    );
  }

  /// ספר מפרש ושורתו הגולמית מהמסד לפי המזהה המאומת; בדיקות מחליפות אותו.
  @visibleForTesting
  static Future<DafReportSource?> Function(DafCoveredSource source, int line)
  debugLoadReportSource = _loadReportSource;

  static Future<DafReportSource?> _loadReportSource(
    DafCoveredSource source,
    int line,
  ) async {
    final library = await DataRepository.instance.library;
    final book = dafReportBook(library, source);
    if (book == null) return null;
    final row = (await DbReadWorker.lines(
      SqliteDataProvider.instance.dbPath,
      source.bookId,
      line,
      line,
    )).firstOrNull;
    return row == null ? null : (book: book, line: row.content);
  }

  /// דיווח על טעות בספר שהבחירה ממנו: הספר הפתוח, או המפרש עם השורה שלו.
  @visibleForTesting
  Future<void> reportError(
    BuildContext context,
    TextBookLoaded state,
    String selectedText,
    DafReportTarget target,
  ) async {
    final source = target.source;
    if (source == null) {
      return showReportDialog(
        context,
        state: state,
        selectedText: selectedText,
        line: target.line,
      );
    }
    final DafReportSource? loaded;
    try {
      loaded = await debugLoadReportSource(source, target.line);
    } catch (_) {
      if (context.mounted && !_disposed) {
        UiSnack.showError(ReportMessages.cannotIdentifyReportedBook);
      }
      return;
    }
    if (!context.mounted || _disposed) return;
    if (loaded == null) {
      UiSnack.showError(ReportMessages.cannotIdentifyReportedBook);
      return;
    }
    return showReportDialog(
      context,
      state: state,
      selectedText: selectedText,
      line: target.line,
      reportBook: loaded.book,
      // הטופס קורא רק את שורת הדיווח; שאר השורות של המפרש לא נטענות.
      reportContent: [
        for (var i = 0; i <= target.line; i++)
          i == target.line ? loaded.line : '',
      ],
    );
  }

  @visibleForTesting
  Future<void> showReportDialog(
    BuildContext context, {
    required TextBookLoaded state,
    required String selectedText,
    required int line,
    TextBook? reportBook,
    List<String>? reportContent,
  }) => ErrorReportHelper.showErrorReportDialog(
    context: context,
    selectedText: selectedText,
    state: state,
    fontSize: state.fontSize,
    bookTitle: (reportBook ?? state.book).title,
    savedSelectedIndex: line,
    reportBook: reportBook,
    reportContent: reportContent,
  );

  @override
  Future<bool> prepareContextMenu(DafSelectionController selection) async {
    _preparedReport = null;
    final key = _keyOf(selection);
    if (!await flush(selection)) return false;
    final verify = completeReportSources;
    final state = _state;
    if (key != null &&
        selection.hasSelection &&
        verify != null &&
        _sources.isNotEmpty &&
        state != null &&
        state.book.isOfficialLibraryBook) {
      final report = dafReportTarget(
        book: state.book,
        sources: _sources,
        exactLine: _exact?.line,
        line:
            dafBookLines(
              _sources,
              state.book,
              state.content.length,
            ).lines.firstOrNull ??
            fallbackLine(),
        hasText: _text?.trim().isNotEmpty == true,
      );
      if (report != null) {
        try {
          final sources = await verify();
          if (_isCurrent(selection, key) && sources.isNotEmpty) {
            _preparedReport = (key: key, target: report);
          }
        } catch (_) {
          // שאר פעולות התפריט זמינות גם כשאין יעד ודאי לדיווח.
        }
      }
    }
    return _isCurrent(selection, key);
  }

  @override
  List<AppContextMenuEntry> contextMenu(
    BuildContext context,
    Offset position,
    DafMenuTarget target,
  ) {
    final selection = target.selection;
    final state = _state;
    if (state == null) return const [];
    final hasSelection = selection.hasSelection;
    final text = hasSelection ? _text : null;
    final sources = hasSelection ? _sources : target.sources;
    final mapped = dafBookLines(sources, state.book, state.content.length);
    final exact = hasSelection ? _exact : null;
    final line = exact?.line ?? mapped.lines.firstOrNull ?? fallbackLine();
    final settings = _renderSettings(state);
    final pointerColumn = dafExactWordColumn(
      source: target.sources.singleOrNull,
      word: target.sourceWord,
      text: target.word,
      book: state.book,
      renderedLine: _renderedLine(state),
    );
    final menuSelection = ReaderMenuSelection(text);
    final hasText = text?.trim().isNotEmpty == true;
    final selectionKey = _keyOf(selection);
    final preparedReport = _preparedReport;
    final report = !state.book.isOfficialLibraryBook
        ? null
        : hasSelection && completeReportSources != null
        ? (preparedReport?.key == selectionKey ? preparedReport?.target : null)
        : dafReportTarget(
            book: state.book,
            sources: sources,
            exactLine: exact?.line,
            line: line,
            hasText: hasText,
          );
    final dictionary = buildDictionaryContextMenuEntries(
      context: context,
      selectedText: text ?? target.word,
      repository: DictionaryLookupRepository.instance,
    );
    return buildReaderContextMenu(
      actionsRow: buildTextBookActionsRow(
        context: context,
        selection: menuSelection,
        book: state.book,
        paragraphIndex: line,
        selectedText: text,
        sourceSelectedText: exact?.text,
        markSelection: exact == null
            ? null
            : buildReaderTextMarkSelection(
                state: state,
                lines: state.content,
                paragraphIndex: exact.line,
                selectedText: exact.text,
                lineStart: exact.line,
                lineEnd: exact.lineEnd,
                startColumn: exact.column,
                settings: settings,
              ),
        protection: state.protection,
        onCopy: () => unawaited(copy(selection)),
        onAddNote: () => unawaited(_addNote(context, state, text, line, exact)),
        onShare: DeviceChrome.isMobile && hasText
            ? () => unawaited(_share(selection))
            : null,
      ),
      copyAsEntry: buildCopyAsMenuEntry(
        base: state.displayProfile(
          target: TextTarget.body,
          channel: TextChannel.copy,
        ),
        selectedText: text,
        onCopy: (profile) => unawaited(copy(selection, profile: profile)),
      ),
      searchLabel: readerSearchInBookLabel(menuSelection),
      searchIcon: FluentIcons.search_24_regular,
      onSearchInBook: () => openLeftPaneTab?.call(
        1,
        searchText: menuSelection.hasText ? menuSelection.cleaned : null,
      ),
      commentatorsLabel: kParagraphCommentatorsMenuLabel,
      commentatorsEnabled: sources.isNotEmpty,
      commentatorChildren: [
        AppContextMenuEntry(
          label: 'הצג מפרשים לקטע זה בחלונית',
          icon: FluentIcons.panel_right_24_regular,
          onTap: () => showSegmentCommentary(sources),
        ),
      ],
      linksEntry: AppContextMenuEntry(
        label: kReaderLinksMenuLabel,
        icon: kReaderLinksMenuIcon,
        onTap: () => openSidebarTab(kLinksTabIndex),
      ),
      dictionaryEntries: dictionary.isEmpty
          ? const []
          : [const AppContextMenuEntry.divider(), ...dictionary],
      bookmarkLabel: 'הוסף סימניה לקטע זה',
      onAddBookmark: () =>
          unawaited(addTextSectionBookmark(context, state, line)),
      onReportError: report == null
          ? null
          : () {
              if (context.mounted &&
                  !_disposed &&
                  (!hasSelection || _isCurrent(selection, selectionKey))) {
                unawaited(reportError(context, state, text ?? '', report));
              }
            },
      copyParagraph: (
        enabled: mapped.lines.isNotEmpty,
        onTap: () => unawaited(copyParagraph(line)),
      ),
      pluginEntries: buildReaderPluginMenuEntries(
        root: context.findRenderObject(),
        state: state,
        lines: state.content,
        paragraphIndex: line,
        hasSelection: hasText,
        selectedText: text,
        selectionPayload: exact == null && text != null
            ? _pluginSelectionPayload(state, text, line)
            : null,
        anchor: (
          lineStart:
              exact?.line ?? (mapped.complete ? mapped.lines.first : null),
          lineEnd:
              exact?.lineEnd ?? (mapped.complete ? mapped.lines.last : null),
          startColumn: exact?.column,
          pointerColumn: pointerColumn,
        ),
        settings: () => settings,
        tapPosition: position,
        menuContext: context,
        tabId: readerBookTabId(tab, state),
      ),
    );
  }
}

typedef _Covered = ({
  String text,
  BookProtection protection,
  List<int> lines,
  bool complete,
  List<DafTextSource> sources,
});
