import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show HolyNameStyle, removeAttachedMarks;
import 'package:otzaria/widgets/smart_text/render_settings.dart';

({String text, int offset})? mapPersonalNoteSourceSelection({
  required String bookId,
  required int lineIndex,
  required String rawLine,
  required RenderSettings settings,
  required String selectedText,
  int? startHint,
}) {
  final selection = const ReaderSelectionService().buildFromRenderedSelection(
    bookId: bookId,
    bookTitle: bookId,
    sectionIndex: lineIndex,
    rawText: rawLine,
    settings: settings,
    selectedText: selectedText,
    startHint: startHint,
  );
  if (selection == null) return null;
  return (
    text: selection.sourceSelectedText,
    offset: selection.sourceRange.start.utf16,
  );
}

/// כמו [mapPersonalNoteSourceSelection], כשהגדרות התצוגה אינן ידועות: התצוגה
/// הראשונה שבה [selectedText] מוצג ב-[startHint], ואם אין — הראשונה שבה הוא מוצג.
({String text, int offset})? findPersonalNoteSourceSelection({
  required String rawLine,
  required String selectedText,
  required bool punctuationHidden,
  int? startHint,
}) {
  final selected = selectedText.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (selected.isEmpty) return null;
  final displays = [
    for (final holyNames in [null, ...HolyNameStyle.values])
      for (final nikud in [false, true])
        for (final teamim in [false, true])
          RenderSettings(
            removeNikud: nikud,
            removeTeamim: teamim,
            removePunctuation: punctuationHidden,
            replaceHolyNames: holyNames != null,
            holyNameStyle: holyNames ?? HolyNameStyle.kufKuf,
          ),
  ];
  RenderSettings? shown;
  for (final settings in displays) {
    final line = renderSelectionLine(rawText: rawLine, settings: settings);
    // סימן שממשיך את האות האחרונה: בתצוגה הזו הבחירה הייתה נגמרת אחריו.
    bool shownAt(int at) {
      final end = at + selected.length;
      return at >= 0 &&
          end <= line.length &&
          line.startsWith(selected, at) &&
          (end == line.length || removeAttachedMarks(line[end]).isNotEmpty);
    }

    if (startHint != null && shownAt(startHint)) {
      shown = settings;
      break;
    }
    if (shown == null && shownAt(line.indexOf(selected))) shown = settings;
  }
  return shown == null
      ? null
      : mapPersonalNoteSourceSelection(
          bookId: '',
          lineIndex: 0,
          rawLine: rawLine,
          settings: shown,
          selectedText: selected,
          startHint: startHint,
        );
}
