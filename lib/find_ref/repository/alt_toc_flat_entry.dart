import 'package:otzaria/find_ref/book_name_match.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

export 'package:otzaria/find_ref/repository/global_alt_toc_selection.dart'
    show
        AltTocResultKey,
        GlobalAltTocRequest,
        decodeAltTocResultKey,
        encodeAltTocResultKey,
        globalAltTocDiversityCap,
        globalAltTocPerBookCap,
        selectGlobalAltTocMatches;

/// רשומת AltToc בקאש הגלובלי. הטוקנים מחושבים פעם אחת בבניית הקאש,
/// כדי שהסינון לכל שאילתה יעבור רק על הרשומות המנורמלות.
class AltTocFlatEntry {
  /// מזהה הספר ב-DB.
  final int bookId;

  /// שם הספר (כפי שמופיע ב-`book.title`).
  final String bookTitle;

  /// `book.orderIndex` של הספר — משמש למיון תוצאות, בלי לחפש שוב ב-cache.
  final double bookOrderIndex;

  /// הנתיב המלא של הערך, יחסי לספר (ללא שם הספר). למשל:
  ///   "פרשת לך לך עליה ו"
  final String reference;

  /// ה-`lineIndex` בספר שאליו יש לנווט; 0 אם הערך אינו מקושר לשורה.
  final int segment;

  /// רמת הערך (1 = שורש, 2 = ילד, ...).
  final int level;

  /// `line.id` הגלובלי של השורה המקושרת, אם קיים; 0 אם לא.
  final int dbLineId;

  final int? chapter;

  /// טוקנים מנורמלים של [reference], המחושבים פעם אחת בבניית הקאש.
  final List<String> refTokens;

  const AltTocFlatEntry({
    required this.bookId,
    required this.bookTitle,
    required this.bookOrderIndex,
    required this.reference,
    required this.segment,
    required this.level,
    required this.dbLineId,
    required this.refTokens,
    this.chapter,
  });
}

/// מילת שאילתה מול טוקני AltToc. עם [variants]: גם ו/י אחת בפנים המילה ("חידושי" =
/// "חדושי") וה"א שלפני ראשי-תיבות ("הרן" = "רן"), אך לא הכפלה ("דיינים" אינו "דינים").
final class AltTocQueryWord {
  AltTocQueryWord(this.text, {this.variants = false})
    : canComeFromTitle = text.length >= 3 || text == 'על',
      isWord = text.length >= 3 && !_isHebrewNumeral(text);

  final String text;
  final bool variants;

  /// רק מילה כזו יכולה לבוא משם הספר המארח.
  final bool canComeFromTitle;

  /// מילה ולא מספר מיקום ("קיט") — הערך עצמו חייב לכסות מילה כזו.
  final bool isWord;

  bool matches(String token) {
    if (token == text) return true;
    if (!variants) return false;
    final diff = token.length - text.length;
    if (diff == 1) return _spellsWithExtra(token, text);
    if (diff == -1) return _spellsWithExtra(text, token);
    return false;
  }

  bool inTokens(List<String> tokens) {
    if (!variants) return tokens.contains(text);
    for (final token in tokens) {
      if (matches(token)) return true;
    }
    return false;
  }
}

const int _he = 0x05D4, _vav = 0x05D5, _yod = 0x05D9;

/// [longer] הוא [shorter] עם ה"א לפני ראשי-תיבות, או עם ו/י אחת בפנים המילה.
bool _spellsWithExtra(String longer, String shorter) {
  final n = shorter.length;
  if (n == 0) return false;
  if (longer.codeUnitAt(0) == _he && longer.endsWith(shorter)) {
    return sagesTakingDefiniteArticle.contains(shorter);
  }
  if (n < 3) return false;
  var k = 0;
  while (k < n && longer.codeUnitAt(k) == shorter.codeUnitAt(k)) {
    k++;
  }
  // לא בראש המילה ולא בסופה, ולא ליד אותה אות (הכפלה).
  if (k == 0 || k >= n) return false;
  final c = longer.codeUnitAt(k);
  if (c != _vav && c != _yod) return false;
  if (longer.codeUnitAt(k - 1) == c || longer.codeUnitAt(k + 1) == c) {
    return false;
  }
  for (var j = k; j < n; j++) {
    if (longer.codeUnitAt(j + 1) != shorter.codeUnitAt(j)) return false;
  }
  return isBookTitleSpellingVariant(longer, shorter);
}

/// מספר עברי תקין ("קיט", "רמב", "טו"): מאות, עשרות ואחדות בסדר יורד.
bool _isHebrewNumeral(String token) {
  if (token.endsWith('טו') || token.endsWith('טז')) {
    return token.length == 2 ||
        _isHebrewNumeral(token.substring(0, token.length - 2));
  }
  var last = 1000;
  for (var i = 0; i < token.length; i++) {
    final v = _letterValue(token.codeUnitAt(i));
    if (v == 0) return false;
    // ת חוזרת במאות (תת); בעשרות ובאחדות אות אחת לכל היותר.
    if (v > last ||
        (v == last && v != 400) ||
        (v < 100 && last < 100 && _place(v) == _place(last))) {
      return false;
    }
    last = v;
  }
  return true;
}

int _place(int v) => v >= 100 ? 2 : (v >= 10 ? 1 : 0);

int _letterValue(int c) {
  const values = [
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    0,
    20,
    30,
    0,
    40,
    0,
    50,
    60,
    70,
    0,
    80,
    0,
    90,
    100,
    200,
    300,
    400,
  ];
  final i = c - 0x05D0;
  return i < 0 || i >= values.length ? 0 : values[i];
}

/// האם מילים משם הספר המארח ("פסחים" ב"קובץ שיטות קמאי על פסחים") יכולות
/// להשלים את השאילתה: רק כשהערך עצמו מכסה שתי מילות שאילתה, אחת מהן מילה.
bool altTocHostTitleMayComplete({
  required int pathCovered,
  required bool pathCoversWord,
}) => pathCovered >= 2 && pathCoversWord;

/// מילות השאילתה ([AltTocQueryWord.canComeFromTitle]) שבנושא הספר המארח — מה שאחרי "על"
/// האחרון בשמו, או כל השם — ורק כשהשאילתה קוראת לנושא כולו ("בבא" אינו "בבא קמא").
/// גם ה"על" שבשאילתה מיד לפני הנושא, כמו בשם ("חידושי הר"ן על פסחים", #8424).
Set<String> altTocHostTitleWords(
  List<String> queryTokens,
  List<String> titleTokens, {
  bool variants = false,
}) {
  final on = titleTokens.lastIndexOf('על');
  final subject = on >= 0 && on + 1 < titleTokens.length
      ? titleTokens.sublist(on + 1)
      : titleTokens;
  final words = [
    for (final token in queryTokens) AltTocQueryWord(token, variants: variants),
  ];
  final named = <String>{};
  for (final part in subject) {
    var found = false;
    for (final word in words) {
      if (!word.matches(part)) continue;
      found = true;
      if (word.canComeFromTitle) named.add(word.text);
    }
    if (!found) return const {};
  }
  if (on >= 0 && on + 1 < titleTokens.length) {
    for (var i = 0; i + 1 < words.length; i++) {
      if (words[i].text == 'על' && words[i + 1].matches(subject.first)) {
        named.add('על');
        break;
      }
    }
  }
  return named;
}

/// מילות [hostTitleWords] שאינן בנתיב הערך — מה שהגיע בפועל משם הספר. [reference]
/// כמו ב-[qualifyAltTocReference].
Set<String> altTocSuppliedTitleWords(
  Set<String> hostTitleWords,
  String title,
  String reference,
) {
  if (hostTitleWords.isEmpty) return const {};
  final path = reference.startsWith('$title ')
      ? reference.substring(title.length + 1)
      : reference == title
      ? ''
      : reference;
  final tokens = normalizeForFindRefMatch(path).split(' ');
  final supplied = {
    for (final word in hostTitleWords)
      if (!AltTocQueryWord(word, variants: true).inTokens(tokens)) word,
  };
  return supplied.isEmpty ? const {} : supplied;
}

/// התאמות חדשות חייבות לשמור על מספר הדף שבסיומת, גם בלי "דף" בשאילתה.
bool altTocExpandedDafMatches(
  List<String> refTokens,
  List<String> queryTokens,
) {
  if (!refTokens.contains('דף') || queryTokens.contains('דף')) return true;
  final tokens = queryTokens.where((t) => t != 'עמוד').toList();
  bool isNumber(String token) =>
      hebrewTokenAlternatives(token).any(_isHebrewNumeral);
  if (tokens.isEmpty) return true;
  const units = [
    'כלל',
    'מאמר',
    'פרק',
    'משנה',
    'פסוק',
    'הלכה',
    'דין',
    'אות',
    'פסקה',
    'סק',
    'סעיף',
    'קטן',
    'סימן',
    'סי',
    'חלק',
    'שער',
    'כרך',
    'שאלה',
    'תשובה',
    'פרשה',
    'פרשת',
    'עליה',
  ];

  bool isUnit(String token) =>
      AltTocQueryWord(token, variants: true).inTokens(units);
  var start = tokens.length - 1;
  if (start > 0 &&
      (tokens.last == 'א' || tokens.last == 'ב') &&
      !isUnit(tokens[start - 1]) &&
      isNumber(tokens[start - 1])) {
    start--;
  }
  if (!isNumber(tokens[start]) || start > 0 && isUnit(tokens[start - 1])) {
    return true;
  }
  final citation = parseDafCitation(tokens.sublist(start));
  return citation == null || nearestDafInPathMatches(refTokens, citation);
}

/// פילטר גלובלי משותף ל-main ול-worker; [hostTitleWords] רק בלי [maxRefTokens], ו-[dafCitation]
/// מחייב התאמה מיקומית. [variants] רק כשהכתיב שבשאילתה לא מצא דבר ([altTocFlatMatchesAll]).
bool altTocFlatMatches(
  List<String> refTokens,
  List<String> queryTokens, {
  int? maxRefTokens,
  DafCitation? dafCitation,
  FindRefVolumeDaf? volumeDaf,
  Set<String> hostTitleWords = const {},
  List<String> hostTitleTokens = const [],
  bool variants = false,
}) {
  if (maxRefTokens != null && literalTokenCount(refTokens) > maxRefTokens) {
    return false;
  }
  if (dafCitation != null && !nearestDafInPathMatches(refTokens, dafCitation)) {
    return false;
  }
  final covered = <String>{};
  var fromTitle = false;
  for (final token in queryTokens) {
    // הסיומת נבדקה מיקומית; כתיבים שקולים של דף/עמוד אינם טוקנים זהים.
    if (dafCitation != null && token == 'דף') break;
    final word = AltTocQueryWord(token, variants: variants);
    if (word.inTokens(refTokens)) {
      covered.add(token);
    } else if (maxRefTokens == null && hostTitleWords.contains(token)) {
      fromTitle = true;
    } else {
      return false;
    }
  }
  if (volumeDaf != null && refTokens.contains('דף')) {
    if (!findRefVolumesMatch(
      volumeDaf.volumes,
      refTokens,
      bookTitleTokens: hostTitleTokens,
    )) {
      return false;
    }
    if (dafCitation == null &&
        !nearestDafInPathMatches(refTokens, volumeDaf.citation)) {
      return false;
    }
  }
  if ((fromTitle || variants) &&
      !altTocExpandedDafMatches(refTokens, queryTokens)) {
    return false;
  }
  return !fromTitle ||
      altTocHostTitleMayComplete(
        // ה"דף" שנבדק מיקומית הוא מילה שהערך מכסה.
        pathCovered: covered.length + (dafCitation == null ? 0 : 1),
        pathCoversWord: covered.any((t) => AltTocQueryWord(t).isWord),
      );
}

/// התאמות [match] בכתיב שבשאילתה, ורק אם אין כאלה — גם בכתיב מלא/חסר, כדי שכתיב
/// זהה ("שלוח", "דינים") לא יפנה מקום לחלופי.
List<T> altTocFlatMatchesAll<T>(List<T> Function(bool variants) match) {
  final exact = match(false);
  return exact.isNotEmpty ? exact : match(true);
}

/// מחפש לפי מספר פרק שמור רק כשאין התאמה לכותרת ככתבה.
List<T> altTocFlatMatchChapter<T>(
  List<String> queryTokens,
  List<T> Function(List<String>) match,
) {
  final literal = match(queryTokens);
  if (literal.isNotEmpty) return literal;
  final chapterTokens = altTocChapterQueryTokens(queryTokens);
  return chapterTokens == null ? literal : match(chapterTokens);
}

/// מצרף את שם הספר ל-reference יחסי מ-AltToc, אלא אם כבר מתחיל בו.
String qualifyAltTocReference(String bookTitle, String reference) {
  if (bookTitle.isEmpty) return reference;
  if (reference == bookTitle) return reference;
  // "מתחיל ב-'$bookTitle '" בלי לבנות מחרוזת לכל ערך.
  if (reference.length > bookTitle.length &&
      reference.codeUnitAt(bookTitle.length) == 0x20 &&
      reference.startsWith(bookTitle)) {
    return reference;
  }
  return '$bookTitle $reference';
}
