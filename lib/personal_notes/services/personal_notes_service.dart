import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/note_anchor_utils.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';
import 'package:otzaria/personal_notes/utils/note_text_utils.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

class PersonalNotesService {
  final PersonalNotesDatabase _database;
  final Random _random;

  PersonalNotesService({PersonalNotesDatabase? database, Random? random})
    : _database = database ?? PersonalNotesDatabase.instance,
      _random = random ?? Random();

  /// טוען תוכן דרך [loadBookContent] רק ליישוב הערות טקסט; בהיעדרו משתמש
  /// ב-[bookContent]. הערות על הספר כולו ועוגני PDF אינם דורשים תוכן.
  Future<List<PersonalNote>> loadNotes({
    required String bookId,
    String bookContent = '',
    Future<String> Function()? loadBookContent,
  }) async {
    var notes = await _database.loadNotes(bookId);
    if (notes.isEmpty) return notes;
    final needsContent = notes.any(
      (note) => !note.isBookNote && note.pdfAnchor == null,
    );
    var content = bookContent;
    if (needsContent && loadBookContent != null) {
      content = await loadBookContent();
      // ייבוא שומר כתיבות לפני פרסום ההתראות, ולכן צריך snapshot עדכני.
      notes = await _database.loadNotes(bookId);
    }
    final lines = needsContent
        ? splitBookContentIntoLines(content)
        : const <String>[];

    final changedNotes = <PersonalNote>[];
    final reconciled = <PersonalNote>[];

    for (final note in notes) {
      final updated = _reconcileLocation(note, lines, bookId);
      if (updated != note) {
        changedNotes.add(updated);
      }
      reconciled.add(updated);
    }

    // Batch update changed notes
    if (changedNotes.isNotEmpty) {
      await _database.batchUpdateNotes(changedNotes);
    }

    return sortPersonalNotes(reconciled);
  }

  Future<List<PersonalNote>> addNote({
    required String bookId,
    required String bookContent,
    required int? lineNumber,
    required String content,
    required String contentPlain,
    required PersonalNoteContentFormat contentFormat,
    List<String> tags = const [],
    String? selectedText,
    int? selectionColumn,
    String? sourceSelectedText,
    int? sourceSelectionOffset,
    bool punctuationHidden = false,
    PdfNoteAnchor? pdfAnchor,
    int? occurrenceIndex,
    bool requireWordAnchor = false,
    int? endLineNumber,
  }) async {
    await createNote(
      bookId: bookId,
      bookContent: bookContent,
      lineNumber: lineNumber,
      content: content,
      contentPlain: contentPlain,
      contentFormat: contentFormat,
      tags: tags,
      selectedText: selectedText,
      selectionColumn: selectionColumn,
      sourceSelectedText: sourceSelectedText,
      sourceSelectionOffset: sourceSelectionOffset,
      punctuationHidden: punctuationHidden,
      pdfAnchor: pdfAnchor,
      occurrenceIndex: occurrenceIndex,
      requireWordAnchor: requireWordAnchor,
      endLineNumber: endLineNumber,
    );
    return _database.loadNotes(bookId);
  }

  /// אישור השמירה תלוי בכתיבה בלבד; כשל ברענון אינו מצדיק הוספה חוזרת.
  ///
  /// [lineNumber] null — הערה על הספר כולו. [endLineNumber] — הערה על השורות
  /// [lineNumber]..[endLineNumber]; בחירה שחוצה שורות מזוהה גם בלעדיו.
  /// [occurrenceIndex] בוחר מופע של [selectedText] בשורה (מ-0). עם
  /// [requireWordAnchor] בחירה שלא אותרה בשורה זורקת [ArgumentError] במקום
  /// ליצור הערה על השורה כולה.
  Future<PersonalNote> createNote({
    required String bookId,
    required String bookContent,
    required int? lineNumber,
    required String content,
    required String contentPlain,
    required PersonalNoteContentFormat contentFormat,
    List<String> tags = const [],
    String? selectedText,
    int? selectionColumn,
    String? sourceSelectedText,
    int? sourceSelectionOffset,
    bool punctuationHidden = false,
    PdfNoteAnchor? pdfAnchor,
    int? occurrenceIndex,
    bool requireWordAnchor = false,
    int? endLineNumber,
  }) async {
    if (lineNumber == null) {
      return _insertNew(
        bookId: bookId,
        status: PersonalNoteStatus.book,
        content: content,
        contentPlain: contentPlain,
        contentFormat: contentFormat,
        tags: tags,
      );
    }
    if (bookId == PersonalNote.generalBookId) {
      throw ArgumentError.value(lineNumber, 'lineNumber', 'general note');
    }
    final lines = splitBookContentIntoLines(bookContent);
    // ספר ללא תוכן טקסטואלי (PDF): lineNumber הוא מספר עמוד ונשמר כפי שהוא,
    // אחרת כיווץ ל-1 היה מאחד את כל ההערות לעמוד הראשון.
    final normalizedLineNumber =
        pdfAnchor?.pageNumber ??
        (lines.isEmpty
            ? max(1, lineNumber)
            : lineNumber.clamp(1, lines.length));

    // Use selectedText if provided, otherwise extract display text from the line
    // Always remove nikud and te'amim from the display title
    final trimmedSelectedText = selectedText?.trim();
    final hasSelection =
        trimmedSelectedText != null && trimmedSelectedText.isNotEmpty;

    // עיגון לפי מילים: כשנבחר טקסט ספציפי, מחשבים offset והקשר בשורה הגולמית.
    // ללא בחירה — ההערה נחשבת הערת-שורה-שלמה (anchorText = null).
    final anchor = hasSelection && lines.isNotEmpty && pdfAnchor == null
        ? _wordAnchor(
            lines[normalizedLineNumber - 1],
            selectedText: sourceSelectedText ?? trimmedSelectedText,
            fromSource: sourceSelectedText != null,
            selectionColumn: selectionColumn,
            sourceSelectionOffset: sourceSelectionOffset,
            punctuationHidden: punctuationHidden,
            occurrenceIndex: occurrenceIndex,
          )
        : null;
    if (requireWordAnchor && anchor == null) {
      throw ArgumentError.value(selectedText, 'selectedText', 'not found');
    }
    final canSpan = lines.isNotEmpty && pdfAnchor == null && anchor == null;
    var lastLine = canSpan && endLineNumber != null
        ? endLineNumber.clamp(normalizedLineNumber, lines.length)
        : null;
    if (canSpan && lastLine == null && hasSelection) {
      lastLine = _selectionEndLine(
        lines,
        normalizedLineNumber,
        sourceSelectedText ?? trimmedSelectedText,
      );
    }
    final isRange = lastLine != null && lastLine > normalizedLineNumber;

    // כותרת של הערה על כמה שורות היא תחילת השורה הראשונה: לפיה ההערה מאותרת
    // מחדש כשהספר משתנה, וכל הבחירה אינה נמצאת בשורה אחת.
    final displayTitle = hasSelection && !isRange
        ? removeHebrewDiacritics(trimmedSelectedText)
        : pdfAnchor != null
        ? ''
        : extractDisplayTextFromLines(
            lines,
            normalizedLineNumber,
            excludeBookTitle: _bookTitle(bookId),
          );

    return _insertNew(
      bookId: bookId,
      status: PersonalNoteStatus.located,
      lineNumber: normalizedLineNumber,
      endLineNumber: isRange ? lastLine : null,
      displayTitle: displayTitle,
      anchor: anchor,
      pdfAnchor: pdfAnchor,
      content: content,
      contentPlain: contentPlain,
      contentFormat: contentFormat,
      tags: tags,
    );
  }

  Future<PersonalNote> _insertNew({
    required String bookId,
    required PersonalNoteStatus status,
    int? lineNumber,
    int? endLineNumber,
    String? displayTitle,
    _WordAnchor? anchor,
    PdfNoteAnchor? pdfAnchor,
    required String content,
    required String contentPlain,
    required PersonalNoteContentFormat contentFormat,
    required List<String> tags,
  }) async {
    final now = DateTime.now();
    final newNote = PersonalNote(
      id: _generateId(),
      bookId: bookId,
      lineNumber: lineNumber,
      endLineNumber: endLineNumber,
      displayTitle: displayTitle,
      anchorText: anchor?.text,
      anchorPrefix: anchor?.prefix,
      anchorSuffix: anchor?.suffix,
      anchorStart: anchor?.start,
      anchorEnd: anchor?.end,
      pdfAnchor: pdfAnchor,
      lastKnownLineNumber: null,
      status: status,
      content: content.trimRight(),
      contentPlain: contentPlain.trimRight(),
      contentFormat: contentFormat,
      tags: normalizePersonalNoteTags(tags),
      createdAt: now,
      updatedAt: now,
    );

    await _database.insertNote(newNote);
    return newNote;
  }

  /// השורה האחרונה של בחירה שמתחילה בשורה [start] וממשיכה בשורות הבאות.
  int? _selectionEndLine(List<String> lines, int start, String selected) {
    final needle = normalizeAnchorText(selected);
    if (needle.isEmpty) return null;
    final first = projectLine(lines[start - 1]).normalized.trim();
    final joined = StringBuffer(first);
    for (var end = start + 1; end <= lines.length; end++) {
      joined
        ..write(' ')
        ..write(projectLine(lines[end - 1]).normalized.trim());
      final text = joined.toString();
      final at = text.indexOf(needle);
      if (at >= 0) return at < first.length ? end : null;
      if (text.length - first.length > needle.length + 1) return null;
    }
    return null;
  }

  Future<List<PersonalNote>> updateNote({
    required String bookId,
    required String bookContent,
    required String noteId,
    String? content,
    String? contentPlain,
    PersonalNoteContentFormat? contentFormat,
    List<String>? tags,
  }) async {
    await persistNote(
      bookId: bookId,
      bookContent: bookContent,
      noteId: noteId,
      content: content,
      contentPlain: contentPlain,
      contentFormat: contentFormat,
      tags: tags,
    );
    return loadNotes(bookId: bookId, bookContent: bookContent);
  }

  /// העריכה נשמרת לפני אישור הסגירה, בלי לחייב רענון של יתר הערות הספר.
  Future<PersonalNote> persistNote({
    required String bookId,
    required String bookContent,
    required String noteId,
    String? content,
    String? contentPlain,
    PersonalNoteContentFormat? contentFormat,
    List<String>? tags,
  }) async {
    final note = await _database.getNote(noteId);
    if (note == null) {
      throw StateError(NotesMessages.noteNoLongerExists);
    }
    if (note.bookId != bookId) {
      throw StateError(NotesMessages.noteMovedToDifferentBook);
    }

    final nextTags = tags == null ? note.tags : normalizePersonalNoteTags(tags);
    final tagsChanged = !listEquals(nextTags, note.tags);
    if (tags != null &&
        (content ?? note.content) == note.content &&
        (contentPlain ?? note.contentPlain) == note.contentPlain &&
        (contentFormat ?? note.contentFormat) == note.contentFormat) {
      if (!tagsChanged) return note;
      final updatedNote = note.copyWith(
        tags: nextTags,
        updatedAt: DateTime.now(),
      );
      await _database.updateNote(updatedNote);
      return updatedNote;
    }

    final nextContent = content?.trimRight() ?? note.content;
    final nextContentPlain = contentPlain?.trimRight() ?? note.contentPlain;
    final nextContentFormat = contentFormat ?? note.contentFormat;
    final hasChanges =
        nextContent != note.content ||
        nextContentPlain != note.contentPlain ||
        nextContentFormat != note.contentFormat ||
        tagsChanged;
    final updatedNote = _reconcileLocation(
      note.copyWith(
        content: nextContent,
        contentPlain: nextContentPlain,
        contentFormat: nextContentFormat,
        tags: nextTags,
        // פתיחה ושמירה ללא שינוי אינן עריכה ואינן משנות את מועד העדכון.
        updatedAt: hasChanges ? DateTime.now() : note.updatedAt,
      ),
      splitBookContentIntoLines(bookContent),
      bookId,
    );

    await _database.updateNote(updatedNote);
    return updatedNote;
  }

  Future<List<PersonalNote>> deleteNote({
    required String bookId,
    required String noteId,
  }) async {
    await removeNote(noteId: noteId);
    return await _database.loadNotes(bookId);
  }

  /// אישור המחיקה אינו תלוי בקריאת הרשימה שאחריה.
  Future<void> removeNote({required String noteId}) =>
      _database.deleteNote(noteId);

  Future<List<PersonalNote>> repositionNote({
    required String bookId,
    required String bookContent,
    required String noteId,
    required int lineNumber,
    PdfNoteAnchor? pdfAnchor,
  }) async {
    await moveNote(
      bookId: bookId,
      bookContent: bookContent,
      noteId: noteId,
      lineNumber: lineNumber,
      pdfAnchor: pdfAnchor,
    );
    return _database.loadNotes(bookId);
  }

  /// מחזיר את ההערה לאחר כתיבת המיקום, בלי לטעון את יתר הערות הספר.
  Future<PersonalNote> moveNote({
    required String bookId,
    required String bookContent,
    required String noteId,
    required int lineNumber,
    PdfNoteAnchor? pdfAnchor,
  }) async {
    final note = await _database.getNote(noteId);
    if (note == null) {
      throw StateError(NotesMessages.noteNoLongerExists);
    }
    if (note.bookId != bookId) {
      throw StateError(NotesMessages.noteMovedToDifferentBook);
    }

    final lines = splitBookContentIntoLines(bookContent);
    // ספר ללא תוכן טקסטואלי (PDF): lineNumber הוא מספר עמוד ונשמר כפי שהוא,
    // אחרת כיווץ ל-1 היה מאחד את כל ההערות לעמוד הראשון.
    final normalizedLineNumber =
        pdfAnchor?.pageNumber ??
        (lines.isEmpty
            ? max(1, lineNumber)
            : lineNumber.clamp(1, lines.length));
    final newDisplayTitle = pdfAnchor != null
        ? ''
        : extractDisplayTextFromLines(
            lines,
            normalizedLineNumber,
            excludeBookTitle: _bookTitle(bookId),
          );
    final now = DateTime.now();

    final updatedNote = note.copyWith(
      lineNumber: normalizedLineNumber,
      displayTitle: newDisplayTitle,
      // מיקום ידני מחדש הופך את ההערה להערת-שורה-שלמה (אין עוד מילים מעוגנות).
      clearAnchor: true,
      clearEndLineNumber: true,
      pdfAnchor: pdfAnchor,
      clearPdfAnchor: pdfAnchor == null,
      clearLastKnownLineNumber: true,
      status: PersonalNoteStatus.located,
      updatedAt: now,
    );

    await _database.updateNote(updatedNote);
    return updatedNote;
  }

  /// משנה את מיקום [noteId] ל-[scope]: book — הספר כולו; lines — השורות
  /// [lineNumber]..[endLineNumber]; words — המילים [sourceText] בשורה
  /// [lineNumber], במיקום [sourceOffset] (utf16 בשורה בלי HTML) או במופע
  /// [occurrenceIndex]. מיקום שאינו בספר או מילים שלא אותרו: [ArgumentError].
  Future<PersonalNote> setNoteLocation({
    required String bookId,
    required String bookContent,
    required String noteId,
    required PersonalNoteScope scope,
    int? lineNumber,
    int? endLineNumber,
    String? sourceText,
    int? sourceOffset,
    int? occurrenceIndex,
  }) async {
    final note = await _database.getNote(noteId);
    if (note == null) {
      throw StateError(NotesMessages.noteNoLongerExists);
    }
    if (note.bookId != bookId) {
      throw StateError(NotesMessages.noteMovedToDifferentBook);
    }
    final cleared = note.copyWith(
      clearAnchor: true,
      clearPdfAnchor: true,
      clearLastKnownLineNumber: true,
      clearEndLineNumber: true,
      updatedAt: DateTime.now(),
    );
    final PersonalNote updated;
    if (scope == PersonalNoteScope.book) {
      updated = cleared.copyWith(
        status: PersonalNoteStatus.book,
        clearLineNumber: true,
        clearDisplayTitle: true,
      );
    } else {
      final lines = splitBookContentIntoLines(bookContent);
      final line = lineNumber ?? 0;
      final last = endLineNumber ?? line;
      if (line < 1 ||
          line > lines.length ||
          last < line ||
          last > lines.length) {
        throw ArgumentError.value(lineNumber, 'lineNumber', 'outside the book');
      }
      final text = sourceText?.trim() ?? '';
      final words = scope == PersonalNoteScope.words;
      final anchor = words && text.isNotEmpty
          ? _wordAnchor(
              lines[line - 1],
              selectedText: text,
              fromSource: occurrenceIndex == null,
              sourceSelectionOffset: sourceOffset,
              occurrenceIndex: occurrenceIndex,
            )
          : null;
      if (words && anchor == null) {
        throw ArgumentError.value(sourceText, 'sourceText', 'not found');
      }
      updated = cleared.copyWith(
        status: PersonalNoteStatus.located,
        lineNumber: line,
        endLineNumber: !words && last > line ? last : null,
        displayTitle: anchor != null
            ? removeHebrewDiacritics(text)
            : extractDisplayTextFromLines(
                lines,
                line,
                excludeBookTitle: _bookTitle(bookId),
              ),
        anchorText: anchor?.text,
        anchorPrefix: anchor?.prefix,
        anchorSuffix: anchor?.suffix,
        anchorStart: anchor?.start,
        anchorEnd: anchor?.end,
      );
    }
    await _database.updateNote(updated);
    return updated;
  }

  /// העוגן של [selectedText] ב-[rawLine], או null כשלא אותר. [fromSource] —
  /// הטקסט ו-[sourceSelectionOffset] נלקחו מהשורה בלי HTML ולא מהתצוגה.
  _WordAnchor? _wordAnchor(
    String rawLine, {
    required String selectedText,
    required bool fromSource,
    int? selectionColumn,
    int? sourceSelectionOffset,
    bool punctuationHidden = false,
    int? occurrenceIndex,
  }) {
    final computed = computeAnchorForSelection(
      rawLine: rawLine,
      selectedText: selectedText,
      selectionColumnHint: selectionColumn,
      sourceSelectionOffset: sourceSelectionOffset,
      sourceSelectionText: fromSource
          ? text_utils.stripHtmlIfNeeded(rawLine)
          : null,
      punctuationHidden: punctuationHidden,
      occurrenceIndex: occurrenceIndex,
    );
    if (computed == null) return null;
    final normalized = normalizeAnchorText(selectedText);
    return (
      text: normalized.isEmpty ? selectedText.trim() : normalized,
      prefix: computed.prefix,
      suffix: computed.suffix,
      start: computed.start,
      end: computed.end,
    );
  }

  PersonalNote _reconcileLocation(
    PersonalNote note,
    List<String> lines,
    String bookId,
  ) {
    // ספר ללא תוכן טקסטואלי (PDF): אין שורות לעגן אליהן — ה-lineNumber הוא
    // מספר עמוד ונשאר תקף, בלי לסמן 'חסר'.
    if (lines.isEmpty || note.pdfAnchor != null || note.isBookNote) {
      return note;
    }

    if (note.status == PersonalNoteStatus.missing) {
      final previousLine = note.lastKnownLineNumber ?? note.lineNumber;
      if (previousLine != null &&
          previousLine > 0 &&
          previousLine <= lines.length &&
          _noteMatchesLine(note, lines[previousLine - 1])) {
        return note.copyWith(
          lineNumber: previousLine,
          status: PersonalNoteStatus.located,
        );
      }
      return note;
    }
    if (note.lineNumber == null) return note;

    final lineIndex = note.lineNumber! - 1;
    if (lineIndex < 0 || lineIndex >= lines.length) {
      return note.copyWith(
        status: PersonalNoteStatus.missing,
        lastKnownLineNumber: note.lineNumber,
        clearLineNumber: true,
      );
    }

    // הטקסט המעוגן (בהערה בלי עוגן — הכותרת) עדיין בשורה: המיקום תקף.
    if (_noteMatchesLine(note, lines[lineIndex])) {
      return note;
    }

    // Fallback: check if line start matches (for notes without selected text)
    if (!_hasAnchor(note)) {
      final actualDisplayTitle = extractDisplayTextFromLines(
        lines,
        note.lineNumber!,
        excludeBookTitle: _bookTitle(bookId),
      );
      if (_displayTitleMatches(note.displayTitle, actualDisplayTitle)) {
        return note;
      }
    }

    // הערות מעוגנות יחפשו nearby לפי טקסט המקור; ישנות לפי כותרת.
    final match = _searchNearby(lines, note.lineNumber!, note, bookId);
    if (match != null) {
      // הערה על כמה שורות זזה כולה, באותו מספר שורות.
      final end = note.endLineNumber;
      return note.copyWith(
        lineNumber: match.line,
        endLineNumber: end == null
            ? null
            : min(end + match.line - note.lineNumber!, lines.length),
        lastKnownLineNumber: note.lineNumber,
        status: PersonalNoteStatus.located,
      );
    }

    return note.copyWith(
      status: PersonalNoteStatus.missing,
      lastKnownLineNumber: note.lineNumber,
      clearLineNumber: true,
    );
  }

  /// האם הטקסט שאליו [note] מעוגנת נמצא בשורה [lineNumber] של [lines].
  bool noteTextMatchesLine(
    PersonalNote note,
    List<String> lines,
    int lineNumber,
    String bookId,
  ) {
    if (lineNumber < 1 || lineNumber > lines.length) return false;
    if (_noteMatchesLine(note, lines[lineNumber - 1])) return true;
    if (_hasAnchor(note)) return false;
    final title = note.displayTitle;
    if (title == null || title.isEmpty) return false;
    return _displayTitleMatches(
      title,
      extractDisplayTextFromLines(
        lines,
        lineNumber,
        excludeBookTitle: _bookTitle(bookId),
      ),
    );
  }

  bool _hasAnchor(PersonalNote note) =>
      note.anchorText != null && note.anchorText!.isNotEmpty;

  bool _noteMatchesLine(
    PersonalNote note,
    String lineContent, {
    bool positionChanged = false,
  }) {
    if (_hasAnchor(note)) {
      final text = note.anchorText!;
      final anchor = normalizeAnchorText(text);
      if (anchor.isNotEmpty) return lineContainsAnchorText(lineContent, anchor);
      return locateAnchor(
            rawLine: lineContent,
            anchorText: text,
            prefix: note.anchorPrefix,
            suffix: note.anchorSuffix,
            hintStart: positionChanged ? null : note.anchorStart,
            requirePunctuationContext: true,
          ) !=
          null;
    }
    return _displayTitleExistsInLine(note.displayTitle, lineContent);
  }

  /// Check if the displayTitle text exists anywhere in the line
  bool _displayTitleExistsInLine(String? displayTitle, String lineContent) {
    if (displayTitle == null || displayTitle.isEmpty) {
      return false;
    }

    final normalizedTitle = normalizeAnchorText(displayTitle);
    if (normalizedTitle.isEmpty) return false;
    return lineContainsAnchorText(lineContent, normalizedTitle);
  }

  _LineMatch? _searchNearby(
    List<String> lines,
    int centerLine,
    PersonalNote note,
    String bookId,
  ) {
    final referenceTitle = note.displayTitle;
    if (_hasAnchor(note)) {
      final punctuationOnly = isPunctuationOnlyAnchor(note.anchorText!);
      _LineMatch? match;
      for (int offset = -5; offset <= 5; offset++) {
        if (offset == 0) continue;
        final candidateLine = centerLine + offset;
        if (candidateLine < 1 || candidateLine > lines.length) continue;
        if (_noteMatchesLine(
          note,
          lines[candidateLine - 1],
          positionChanged: true,
        )) {
          if (match != null) return null;
          match = _LineMatch(line: candidateLine);
          if (!punctuationOnly) return match;
        }
      }
      return match;
    }
    if (referenceTitle == null || referenceTitle.isEmpty) {
      return null;
    }

    for (int offset = -5; offset <= 5; offset++) {
      if (offset == 0) continue;
      final candidateLine = centerLine + offset;
      if (candidateLine < 1 || candidateLine > lines.length) {
        continue;
      }

      final lineIndex = candidateLine - 1;

      // First check if displayTitle exists anywhere in the line
      if (_displayTitleExistsInLine(referenceTitle, lines[lineIndex])) {
        return _LineMatch(line: candidateLine);
      }

      // Fallback: check line start match
      final candidateTitle = extractDisplayTextFromLines(
        lines,
        candidateLine,
        excludeBookTitle: _bookTitle(bookId),
      );
      if (_displayTitleMatches(referenceTitle, candidateTitle)) {
        return _LineMatch(line: candidateLine);
      }
    }
    return null;
  }

  /// Check if two display titles match (at least 80% word overlap)
  bool _displayTitleMatches(String? stored, String? actual) {
    if (stored == null || stored.isEmpty) {
      return actual == null || actual.isEmpty;
    }
    if (actual == null || actual.isEmpty) {
      return false;
    }

    final storedWords = stored
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final actualWords = actual
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();

    return computeWordOverlapRatio(storedWords, actualWords) >= 0.8;
  }

  // מילות הכותרת מוחרגות מתמצית השורה; סיומת המקור במפתח אינה חלק מהכותרת.
  static String _bookTitle(String bookId) =>
      parsePersonalNotesBookKey(bookId).title;

  String _generateId() {
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final randomPart = _random
        .nextInt(1 << 32)
        .toRadixString(16)
        .padLeft(8, '0');
    return 'pn_$timestamp$randomPart';
  }
}

typedef _WordAnchor = ({
  String text,
  String prefix,
  String suffix,
  int start,
  int end,
});

class _LineMatch {
  final int line;

  _LineMatch({required this.line});
}
