enum PrintBlockKind {
  heading,
  text,
  commentaryTitle,
  commentaryGroupTitle,
  commentary,
}

class PrintFootnote {
  final String text;

  const PrintFootnote({required this.text});

  Map<String, Object?> toJson() {
    return {
      'text': text,
    };
  }

  factory PrintFootnote.fromJson(Map<String, Object?> json) {
    return PrintFootnote(
      text: json['text'] as String? ?? '',
    );
  }
}

/// מיקומי גוף ההערה וסימן המקור שלה בתוך ה-HTML שב-[PrintBlock.text].
typedef PrintBookNote = ({
  int start,
  int end,
  int? markerStart,
  int? markerEnd,
});

class PrintBlock {
  final PrintBlockKind kind;
  final String text;
  final int? headingLevel;
  final List<PrintFootnote> footnotes;
  final List<PrintBookNote> bookNotes;
  final String? sourceLink;

  /// HTML של שורות המקור בפסקה רציפה. כל שורה מפוענחת בנפרד בייצוא ל-Word.
  final List<String> paragraphLines;

  const PrintBlock({
    required this.kind,
    required this.text,
    this.headingLevel,
    this.footnotes = const [],
    this.bookNotes = const [],
    this.sourceLink,
    this.paragraphLines = const [],
  });

  Map<String, Object?> toJson() {
    return {
      'kind': kind.name,
      'text': text,
      'headingLevel': headingLevel,
      'footnotes': footnotes.map((footnote) => footnote.toJson()).toList(),
      if (bookNotes.isNotEmpty)
        'bookNotes': [
          for (final note in bookNotes)
            {
              'start': note.start,
              'end': note.end,
              'markerStart': note.markerStart,
              'markerEnd': note.markerEnd,
            },
        ],
      if (sourceLink != null) 'sourceLink': sourceLink,
      if (paragraphLines.isNotEmpty) 'paragraphLines': paragraphLines,
    };
  }

  factory PrintBlock.fromJson(Map<String, Object?> json) {
    final footnotesJson = json['footnotes'] as List<dynamic>? ?? const [];
    final bookNotesJson = json['bookNotes'] as List<dynamic>? ?? const [];
    return PrintBlock(
      kind: PrintBlockKind.values.byName(json['kind']! as String),
      text: json['text'] as String? ?? '',
      headingLevel: json['headingLevel'] as int?,
      sourceLink: json['sourceLink'] as String?,
      paragraphLines:
          (json['paragraphLines'] as List<dynamic>?)
              ?.whereType<String>()
              .toList(growable: false) ??
          const [],
      bookNotes: [
        for (final note in bookNotesJson.whereType<Map<String, Object?>>())
          (
            start: note['start'] as int,
            end: note['end'] as int,
            markerStart: note['markerStart'] as int?,
            markerEnd: note['markerEnd'] as int?,
          ),
      ],
      footnotes: footnotesJson
          .whereType<Map<String, Object?>>()
          .map(PrintFootnote.fromJson)
          .toList(growable: false),
    );
  }
}

class PreparedPrintDocument {
  final String bookName;
  final List<PrintBlock> blocks;

  const PreparedPrintDocument({
    required this.bookName,
    required this.blocks,
  });
}
