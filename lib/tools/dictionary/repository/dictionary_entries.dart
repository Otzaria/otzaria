import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

/// מייצג התאמה במילון ראשי התיבות.
class AcronymDictionaryEntry {
  const AcronymDictionaryEntry({
    required this.acronym,
    required this.meanings,
  });

  final String acronym;
  final List<String> meanings;
}

/// רשומת קטלוג ראשי תיבות לחיפוש: התווית המקורית לתצוגה, לצד המפתח המנורמל
/// שכבר חושב פעם אחת בזמן הטעינה (ראו [DictionaryLookupRepository.getAcronymSearchCatalog]).
class AcronymCatalogEntry {
  const AcronymCatalogEntry({
    required this.displayAcronym,
    required this.normalizedKey,
    required this.meanings,
    this._numberVariants = const [],
  });

  final String displayAcronym;
  final String normalizedKey;
  final List<String> meanings;
  final List<String> _numberVariants;

  /// בודק אם השאילתה מופיעה בפירוש או בכתיב חלופי של מספר.
  bool matchesMeaning(String query) =>
      meanings.any((meaning) => meaning.contains(query)) ||
      _numberVariants.any((variant) => variant.contains(query));
}

/// מייצג רשומה במילון ארמי-עברי.
class AramaicDictionaryEntry {
  const AramaicDictionaryEntry({
    required this.aramaic,
    required this.hebrew,
    this.dictionary = peshitaDictionary,
  });

  /// המילון הראשי: ערכיו קודמים לשאר המילונים בתוצאות ובדירוג.
  static const String peshitaDictionary = 'מילון פשיטא';

  final String aramaic;
  final String hebrew;

  /// שם המילון שממנו הערך, כפי שהוא מופיע בקובץ הנתונים.
  final String dictionary;
}

/// מייצג ערך במילון לעזי רש"י (ספר "אוצר לעזי רש"י").
class LaazDictionaryEntry {
  const LaazDictionaryEntry({
    required this.entryNumber,
    required this.sourceReference,
    required this.lemma,
    required this.laazHebrew,
    required this.laazLatin,
    required this.meaning,
    this.note,
    this.english,
    this.sourceLineIndex = 0,
  });

  /// אינדקס השורה במקור (1-based) בספר לעזי רש"י שממנה נותח הערך.
  /// חובה לקישור קישורי-הלעז: parseLines מדלגת על כותרות, ולכן מיקום הערך
  /// ברשימה אינו שווה למספר השורה שאליה מפנה index1 בקישור.
  final int sourceLineIndex;

  /// המספר הרץ של הערך בספר.
  final String entryNumber;

  /// המקור ברש"י (למשל "ברכות ט:" או "בראשית א,ב").
  final String sourceReference;

  /// מילת הערך מדברי רש"י.
  final String lemma;

  /// הלעז בתעתיק עברי, כולל גרשיים כפי שמודפס.
  final String laazHebrew;

  /// הלעז באותיות לטיניות (עשוי להיות ריק).
  final String laazLatin;

  /// הפירוש העברי (עשוי להיות ריק בערכים חריגים).
  final String meaning;

  /// הערת העורך, אם קיימת.
  final String? note;

  /// תרגום אנגלי, אם קיים.
  final String? english;

  static final RegExp _htmlTag = RegExp(r'<[^>]*>');
  static final RegExp _bold = RegExp(r'<b>(.*?)</b>', dotAll: true);
  static final RegExp _small = RegExp(r'<small>(.*?)</small>', dotAll: true);
  static final RegExp _ltrSpan = RegExp(
    r'<span[^>]*>(.*?)</span>',
    dotAll: true,
  );
  static final RegExp _latinLetter = RegExp(r'[a-zA-Z]');
  static final RegExp _hebrewLetter = RegExp('[א-ת]');
  static final RegExp _joinedLatinAndHebrew = RegExp(
    r'^([^א-ת]*[a-zA-Z])([א-ת].*)$',
  );

  /// מפרק את כל שורות הספר לערכי מילון; שורות כותרת ושורות לא-תקינות מדולגות.
  /// כל ערך נושא את [sourceLineIndex] (1-based) של שורת המקור שלו — נדרש כדי
  /// לקשר לפי index1 שבקישורי הספר, שאינו זהה למיקום ברשימה המסוננת.
  static List<LaazDictionaryEntry> parseLines(List<String> lines) {
    final entries = <LaazDictionaryEntry>[];
    for (var i = 0; i < lines.length; i++) {
      final entry = parseLine(lines[i], sourceLineIndex: i + 1);
      if (entry != null) entries.add(entry);
    }
    return List<LaazDictionaryEntry>.unmodifiable(entries);
  }

  /// מפרק שורת ערך בודדת; מחזיר null לשורת כותרת או שורה שאינה ערך.
  static LaazDictionaryEntry? parseLine(
    String line, {
    int sourceLineIndex = 0,
  }) {
    // פענוח ישויות HTML לפני הפירוק, כדי שלא ידלפו לשדות או ישבשו את המפריד.
    final trimmed = line
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .trim();
    if (trimmed.isEmpty || trimmed.startsWith('<h')) return null;
    if (!trimmed.contains(' / ')) return null;

    final parts = trimmed.split(' / ');
    if (parts.length < 3) return null;

    final entryNumber = _stripTags(parts[0]);
    var sourceReference = parts[1].trim();
    if (sourceReference.startsWith('(') && sourceReference.endsWith(')')) {
      sourceReference = sourceReference
          .substring(1, sourceReference.length - 1)
          .trim();
    }

    final note = _matchGroup(_small, trimmed);
    final english = _cleanEnglish(_matchGroup(_ltrSpan, trimmed));

    final headField = _removeTrailingBlocks(parts[2]);
    final lemmaMatch = _bold.firstMatch(headField);
    if (lemmaMatch == null) return null;
    final lemma = _stripTags(lemmaMatch.group(1) ?? '');
    if (lemma.isEmpty) return null;
    final afterLemma = _stripTags(
      headField.replaceRange(lemmaMatch.start, lemmaMatch.end, ' '),
    );

    var laazHebrew = afterLemma;
    var laazLatin = '';
    var meaning = '';

    if (parts.length >= 5) {
      final middleField = _stripTags(parts[3]);
      final meaningField = _removeTrailingBlocks(parts.sublist(4).join(' / '));
      final trailingField =
          _matchGroup(_bold, meaningField) ?? _stripTags(meaningField);
      final headIsLatin =
          _latinLetter.hasMatch(afterLemma) &&
          !_hebrewLetter.hasMatch(afterLemma);
      final middleHasHebrew = _hebrewLetter.hasMatch(middleField);
      final trailingIsLatin =
          _latinLetter.hasMatch(trailingField) &&
          !_hebrewLetter.hasMatch(trailingField);

      if (headIsLatin && middleHasHebrew) {
        laazHebrew = middleField;
        laazLatin = afterLemma;
        meaning = trailingField;
      } else if (middleHasHebrew &&
          (trailingField.isEmpty || trailingIsLatin)) {
        laazLatin = trailingField;
        meaning = middleField;
      } else {
        laazLatin = middleField;
        meaning = trailingField;
      }
    } else if (parts.length == 4) {
      final lastField = _removeTrailingBlocks(parts[3]);
      final boldLast = _matchGroup(_bold, lastField) ?? _stripTags(lastField);
      final joinedFields = _joinedLatinAndHebrew.firstMatch(boldLast);
      if (joinedFields != null) {
        laazLatin = joinedFields.group(1)?.trim() ?? '';
        meaning = joinedFields.group(2)?.trim() ?? '';
      } else if (_latinLetter.hasMatch(boldLast)) {
        // וריאנט שבו הלטינית מודגשת בשדה האחרון והפירוש נגרר אחרי התעתיק.
        laazLatin = boldLast;
        final split = _splitTranslitAndMeaning(afterLemma);
        laazHebrew = split.translit;
        meaning = split.meaning;
      } else {
        meaning = boldLast;
      }
    }

    return LaazDictionaryEntry(
      entryNumber: entryNumber,
      sourceReference: sourceReference,
      lemma: lemma,
      laazHebrew: laazHebrew,
      laazLatin: laazLatin,
      meaning: meaning,
      note: note,
      english: english,
      sourceLineIndex: sourceLineIndex,
    );
  }

  /// מפריד תעתיק מפירוש נגרר: מילות התעתיק מזוהות לפי גרשיים.
  static ({String translit, String meaning}) _splitTranslitAndMeaning(
    String text,
  ) {
    final tokens = text.split(RegExp(r'\s+'));
    var translitEnd = 0;
    while (translitEnd < tokens.length &&
        (tokens[translitEnd].contains('"') ||
            tokens[translitEnd].contains('״'))) {
      translitEnd++;
    }
    if (translitEnd == 0) translitEnd = 1;

    return (
      translit: tokens.take(translitEnd).join(' '),
      meaning: tokens.skip(translitEnd).join(' '),
    );
  }

  static String _removeTrailingBlocks(String text) {
    return text.replaceAll(_small, ' ').replaceAll(_ltrSpan, ' ');
  }

  static String? _matchGroup(RegExp pattern, String text) {
    final value = _stripTags(pattern.firstMatch(text)?.group(1) ?? '');
    return value.isEmpty ? null : value;
  }

  static String? _cleanEnglish(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceFirst('✭', '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static String _stripTags(String text) {
    return text
        .replaceAll(_htmlTag, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}

/// מייצג פירוש בודד לאחר פענוח סימוני העיצוב של המילון.
class ParsedAramaicMeaning {
  const ParsedAramaicMeaning({
    required this.mainText,
    String? hebrewText,
    this.expression,
    this.expansion,
  }) : hebrewText = hebrewText ?? mainText;

  final String mainText;

  /// התרגום לחיפוש, בלי הביטוי או ההרחבה הארמית.
  final String hebrewText;
  final String? expression;
  final String? expansion;

  /// כל חלקי הפירוש המוצגים, להעתקה (בלי סימוני הדגשה).
  String get text => AramaicDictionaryEntryPresentation.stripBold(
    [
      ?expression,
      if (mainText.isNotEmpty) mainText,
      if (expansion != null) '(=$expansion)',
    ].join(' '),
  );
}

/// מייצג ערך מלא במילון לאחר חלוקה לפירושים.
class AramaicDictionaryEntryPresentation {
  const AramaicDictionaryEntryPresentation({
    required this.meanings,
  });

  final List<ParsedAramaicMeaning> meanings;

  static final RegExp _alternativeSeparator = RegExp('[,;]');
  static final RegExp _quotes = RegExp("[\"'״׳]");
  static final RegExp _meaningSeparator = RegExp(r'(?<!\*)\*\*\*(?!\*)');
  static final RegExp _bullet = RegExp(r'^\*(?!\*) *', multiLine: true);
  static final RegExp _tripleQuoteBold = RegExp(r"'''(?!\s)(.+?)(?<!\s)'''");

  /// הדגשת `**טקסט**`; תוכן חייב להתחיל ולהסתיים בתו שאינו רווח, כדי שלא
  /// להתבלבל עם `***`, מפריד הפירושים.
  static final RegExp boldMarkup = RegExp(r'\*\*(?!\s)(.+?)(?<!\s)\*\*');

  static String stripBold(String text) =>
      text.replaceAllMapped(boldMarkup, (match) => match[1]!);

  /// סימוני ויקי גולמיים: `<br>` לשורה חדשה, `*` בתחילת שורה לנקודת רשימה,
  /// ו-`'''טקסט'''` להדגשה אחידה `**טקסט**`.
  static String _normalizeMarkup(String raw) {
    final lines = utils
        .stripHtmlPreservingBreaks(raw)
        .replaceAllMapped(_tripleQuoteBold, (match) => '**${match[1]}**')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    return lines.join('\n').replaceAll(_bullet, '• ');
  }

  /// בלי פירוש שכל חלקיו (מופרדים בפסיק) כבר הופיעו בפירוש קודם, כדי שערך
  /// שמוזג מכמה מילונים לא יחזור על עצמו ("ארץ, קרקע" ואחריו "קרקע").
  AramaicDictionaryEntryPresentation withoutRepeatedMeanings() {
    final seen = <String>{};
    final kept = <ParsedAramaicMeaning>[];
    for (final meaning in meanings) {
      final parts =
          AramaicDictionaryEntryPresentation.stripBold(meaning.mainText)
              .split(_alternativeSeparator)
              .map(
                (part) =>
                    utils.removeVolwels(part).replaceAll(_quotes, '').trim(),
              )
              .where((part) => part.isNotEmpty)
              .toList();
      final repeated =
          parts.isNotEmpty &&
          meaning.expansion == null &&
          parts.every(seen.contains);
      if (repeated) continue;

      seen.addAll(parts);
      kept.add(meaning);
    }
    return AramaicDictionaryEntryPresentation(meanings: kept);
  }

  static AramaicDictionaryEntryPresentation parse(String raw) {
    final parts = raw
        .split(_meaningSeparator)
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .map(_parseMeaning)
        .toList();

    if (parts.isEmpty) {
      return const AramaicDictionaryEntryPresentation(
        meanings: <ParsedAramaicMeaning>[
          ParsedAramaicMeaning(mainText: ''),
        ],
      );
    }

    return AramaicDictionaryEntryPresentation(meanings: parts);
  }

  static ParsedAramaicMeaning _parseMeaning(String rawMeaning) {
    final raw = _normalizeMarkup(rawMeaning);
    final expressionMatch =
        RegExp(r'^\{([^{}]+)\}\s*').firstMatch(raw) ??
        RegExp(r'^(\S+)(?=\(=)').firstMatch(raw);
    final expression = expressionMatch?.group(1)?.trim();
    var remaining = expressionMatch == null
        ? raw.trim()
        : raw.substring(expressionMatch.end).trim();

    var hebrewText = remaining;
    String? expansion;
    final expansionAtStart = RegExp(
      r'^\(=\s*([^)]+?)\)\s*',
    ).firstMatch(remaining);
    if (expansionAtStart != null) {
      expansion = expansionAtStart.group(1)?.trim();
      remaining = remaining.substring(expansionAtStart.end).trim();
      // הרחבה בתחילת פירוש היא ארמית, אלא אם היא הפירוש היחיד.
      hebrewText = remaining.isEmpty ? expansion! : remaining;
    } else {
      final inlineExpansion = RegExp(
        r'\s+\(=\s*([^)]+?)\)\s*',
      ).firstMatch(remaining);
      if (inlineExpansion != null) {
        expansion = inlineExpansion.group(1)?.trim();
        final before = remaining.substring(0, inlineExpansion.start).trim();
        final after = remaining.substring(inlineExpansion.end).trim();
        remaining = [before, after].where((part) => part.isNotEmpty).join(' ');
      }
    }

    return ParsedAramaicMeaning(
      mainText: remaining,
      hebrewText: stripBold(hebrewText),
      expression: expression,
      expansion: expansion,
    );
  }
}
