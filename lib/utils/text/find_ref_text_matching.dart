import 'dart:math' as math;
import 'dart:typed_data';

import 'numeral_formats.dart';

String normalizeForFindRefMatch(String input) {
  // שלב 1: כמו removeVolwels — מקף, פסק ו-| לרווח; ניקוד וטעמים נמחקים.
  final units = Uint16List(input.length);
  var n = 0;
  for (var i = 0; i < input.length; i++) {
    final c = input.codeUnitAt(i);
    if (c == 0x05BE || c == 0x05C0 || c == 0x7C) {
      units[n++] = 0x20;
    } else if (c < 0x0591 || c > 0x05C7) {
      units[n++] = c;
    }
  }

  // שלב 2: ציון עמוד, מחיקת גרשיים, החלפת תווים אסורים ואיחוד רווחים.
  final out = Uint16List(n + (n >> 1) + 1);
  var m = 0;
  var pendingSpace = false;
  void emit(int c) {
    if (_isFindRefQuote(c)) return;
    if (c >= 0x41 && c <= 0x5A) {
      c += 0x20;
    } else if (!((c >= 0x61 && c <= 0x7A) ||
        (c >= 0x30 && c <= 0x39) ||
        (c >= 0x0590 && c <= 0x05FF))) {
      pendingSpace = true;
      return;
    }
    if (pendingSpace) {
      if (m > 0) out[m++] = 0x20;
      pendingSpace = false;
    }
    out[m++] = c;
  }

  var i = 0;
  while (i < n) {
    final c = units[i];
    if (!_isHebrewLetter(c)) {
      emit(c);
      i++;
      continue;
    }
    // תמיד תחילת רצף אותיות: אות שקודמת לה אות כבר נצרכה בתוך הרצף.
    var end = i + 1;
    while (end < n && _isHebrewLetter(units[end])) {
      end++;
    }
    for (var k = i; k < end; k++) {
      emit(units[k]);
    }
    if (end - i <= 3 &&
        end < n &&
        (units[end] == 0x2E || units[end] == 0x3A) &&
        (end + 1 == n || _isRegExpWhitespace(units[end + 1])) &&
        (i == 0 || !_isFindRefQuote(units[i - 1]))) {
      pendingSpace = true;
      emit(units[end] == 0x2E ? 0x05D0 : 0x05D1);
      end++;
    }
    i = end;
  }
  return String.fromCharCodes(out, 0, m);
}

/// האם נקודה או נקודתיים בסוף השאילתה יצרו טוקן של עמוד בנרמול.
bool hasFindRefTrailingAmudMark(String query) {
  final ref = query.trimRight();
  if (!ref.endsWith('.') && !ref.endsWith(':')) return false;
  return normalizeForFindRefMatch(ref) !=
      normalizeForFindRefMatch(ref.substring(0, ref.length - 1));
}

bool _isHebrewLetter(int c) => c >= 0x05D0 && c <= 0x05EA;

bool _isFindRefQuote(int c) =>
    c == 0x22 || c == 0x27 || c == 0x05F3 || c == 0x05F4;

/// התווים ש-`\s` תופס ב-RegExp של Dart (תקן JS), לא ה-White_Space של trim.
bool _isRegExpWhitespace(int c) {
  if (c <= 0x20) return c == 0x20 || (c >= 0x09 && c <= 0x0D);
  if (c < 0xA0) return false;
  return c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000 ||
      c == 0xFEFF;
}

/// מחזיר את [titleToken] בלי אות-חיבור פותחת שהמשתמש עשוי לא להקליד —
/// ה' הידיעה ("הטור" → "טור") או ו' החיבור ("וברכת" → "ברכת") — או null
/// אם אין כזו.
///
/// הדרישה לאורך >= 3 מותירה שארית באורך >= 2, כדי שטוקן מיקום של אות בודדת
/// ("עמוד א") לא ייבלע. [allowVav] כבוי בטוקן הפותח את הכותרת: שם ו' היא
/// חלק מהשם ("ויקרא", "וזה לשונו", "וביום השבת") ולא אות חיבור.
String? titleTokenWithoutConjunction(
  String titleToken, {
  required bool allowVav,
}) {
  if (titleToken.length < 3) return null;
  final first = titleToken[0];
  if (first == 'ה' || (allowVav && first == 'ו')) {
    return titleToken.substring(1);
  }
  return null;
}

/// טוקני [normalizedTitle] בתוספת הגרסאות בלי אות-חיבור פותחת — לשאלה "האם
/// המילה הזו היא מילה מכותרת הספר". ראו [titleTokenWithoutConjunction].
Set<String> titleMatchTokens(String normalizedTitle) =>
    titleMatchTokensOf(normalizedTitle.split(' '));

/// [titleMatchTokens] לכותרת שכבר פוצלה לטוקנים.
Set<String> titleMatchTokensOf(List<String> tokens) {
  final result = <String>{...tokens};
  for (var i = 0; i < tokens.length; i++) {
    final bare = titleTokenWithoutConjunction(tokens[i], allowVav: i > 0);
    if (bare != null) result.add(bare);
  }
  return result;
}

/// ציטוט דף מנותח: מספר הדף ועמוד אופציונלי ("א"/"ב").
typedef DafCitation = ({String number, String? amud});

/// בשו"ת היחידה שמצוטטת "סימן" נקראת בתוכן העניינים לעתים "שאלה"/"תשובה".
const List<String> responsaUnitWords = ['שאלה', 'תשובה'];

/// שמות שונים לאותה רמה ממוספרת ("כלל לה" מול "שער לה", ס"ק מול "סעיף").
/// "פרק", "משנה" ו"סימן" אינם כאן: בספרים רבים יש תחתם רמה ממוספרת נוספת.
const List<Set<String>> _structureWordGroups = [
  {'שער', 'כלל', 'מאמר'},
  {'סעיף', 'סק', 'סעי', 'סע'},
  {'הלכה', 'דין', 'אות', 'פסקה'},
];

/// שם היחידה בציטוטים של ספר שתוכן העניינים שלו קורא לה אחרת: הש"ך מצטט
/// "משפטי שבועות שער א" לכותרת "חלק ראשון". המפתח הוא שם הספר המנורמל.
const Map<String, Map<String, String>> _bookHeadingUnitAliases = {
  'משפטי שבועות': {'חלק': 'שער'},
  'משפטי שבועות נוסח כתב היד': {'חלק': 'שער'},
};

/// טוקני כותרת בספר [bookTitleKey], עם שם היחידה המצוטט כשיש לספר כינוי כזה.
List<String> withBookHeadingUnitAlias(
  String bookTitleKey,
  List<String> tokens,
) {
  final alias = _bookHeadingUnitAliases[bookTitleKey]?[tokens.firstOrNull];
  return alias == null ? tokens : [...tokens, alias];
}

// שני טוקנים שומרים על סף השלמת שם הספר, והם לא נוצרים בנרמול טקסט.
const _altTocChapterPrefix = '\u0000פרק';
String _altTocChapterToken(int number) => '$_altTocChapterPrefix$number';

/// מפתח מבנה הפרשות בספרייה; כותרות השורש בו הן שם הפרשה לבדו ("בשלח").
const altTocParashaStructureKey = 'Parasha';

const _parashaKeyPrefix = '\u0000פרשת';

/// "פרשת X" כמפתח אחד, כדי ש"פרשת בשלח" ימצא את "בשלח" של מבנה הפרשות
/// ([parashaRoot]: כותרת שורש בו, ששמה כתוב לבדו), ו"פרשת בראשית" לא יתאים
/// לכל פרשה בספר "בראשית" (#8617).
List<String> withParashaKeys(List<String> tokens, {bool parashaRoot = false}) {
  final keys = [
    if (parashaRoot && tokens.isNotEmpty && tokens.first != 'פרשת')
      ..._parashaNameKeys(tokens, 0),
    for (var i = 0; i + 1 < tokens.length; i++)
      if (tokens[i] == 'פרשת') ..._parashaNameKeys(tokens, i + 1),
  ];
  return keys.isEmpty ? tokens : [...tokens, ...keys];
}

/// המילה השנייה של שם פרשה בן שתי מילים ("לך לך", "שלח לך", "כי תשא").
const _parashaNameTails = {'לך', 'שרה', 'תשא', 'מות', 'תצא', 'תבוא', 'הברכה'};

/// מפתחות לשם שמתחיל ב-[start], וגם לפרשה שמחוברת אליו ("פרשת תזריע מצורע",
/// "נצבים וילך", "חקת ובלק" — גם בלי ו החיבור, ואז גם המילה בלי הו).
Iterable<String> _parashaNameKeys(List<String> tokens, int start) sync* {
  yield '$_parashaKeyPrefix${tokens[start]}';
  final end = math.min(tokens.length, start + 4);
  for (var i = start + 1; i < end; i++) {
    final token = tokens[i];
    if (token == 'פרשת' || token.startsWith('\u0000')) return;
    if (_parashaNameTails.contains(token)) continue;
    yield '$_parashaKeyPrefix$token';
    if (token.length > 2 && token.startsWith('ו')) {
      // גם המילה עצמה: "פרשת בלק" מחפש את "בלק" לצד המפתח.
      yield token.substring(1);
      yield '$_parashaKeyPrefix${token.substring(1)}';
    }
  }
}

/// [withParashaKeys] לטוקני הנתיב של שורת AltToc; `parasha` = הנתיב מתחיל
/// בכותרת שורש של מבנה הפרשות.
List<String> withParashaKeysOf(Map<String, dynamic> row, List<String> tokens) =>
    withParashaKeys(tokens, parashaRoot: row['parasha'] == true);

/// "פרשת X" בשאילתה מחפש את המפתח של [withParashaKeys] במקום המילה "פרשת".
List<String> altTocParashaQueryTokens(List<String> tokens) {
  if (!tokens.contains('פרשת')) return tokens;
  return [
    for (var i = 0; i < tokens.length; i++)
      tokens[i] == 'פרשת' && i + 1 < tokens.length
          ? '$_parashaKeyPrefix${tokens[i + 1]}'
          : tokens[i],
  ];
}

/// מספר הטוקנים בלי המפתחות הפנימיים (פרק ממוספר, "פרשת X").
int literalTokenCount(List<String> tokens) {
  var count = 0;
  for (final token in tokens) {
    if (!token.startsWith('\u0000')) count++;
  }
  return count;
}

/// מפתח למספר פרק שנשמר לצד הכותרת בספרייה.
List<String> withChapterNumber(List<String> tokens, int? number) =>
    number == null || number < 1
    ? tokens
    : [...tokens, _altTocChapterPrefix, _altTocChapterToken(number)];

/// מחליף "פרק ג" במפתחות של מספר פרק שלא יכולים להתאים למספר פסוק או דף.
List<String>? altTocChapterQueryTokens(List<String> tokens) {
  final at = tokens.indexOf('פרק');
  if (at < 0 || at + 1 == tokens.length) return null;
  final text = _ordinalNumeral('פרק', tokens[at + 1]) ?? tokens[at + 1];
  final number = gematriaToNumber(text);
  if (number < 1 ||
      !hebrewTokenAlternatives(text).contains(toHebrewNumeral(number))) {
    return null;
  }
  return [
    ...tokens.take(at),
    _altTocChapterPrefix,
    _altTocChapterToken(number),
    ...tokens.skip(at + 2),
  ];
}

bool _isSiman(String token) => token == 'סימן' || token == 'סי';

/// מילת מבנה שיש לה שם חלופי בתוכן העניינים — ראו [matchesOtherStructureWord].
bool isStructureWord(String token) =>
    _isSiman(token) || _structureWordGroups.any((g) => g.contains(token));

/// האם כותרת הערך [ownTokens] נקראת בשם חלופי של מילת המבנה [token].
/// ל"סימן" החלופות הן [responsaUnitWords].
bool matchesOtherStructureWord(String token, List<String> ownTokens) {
  if (_isSiman(token)) return responsaUnitWords.any(ownTokens.contains);
  for (final group in _structureWordGroups) {
    if (group.contains(token)) {
      return ownTokens.any((t) => t != token && group.contains(t));
    }
  }
  return false;
}

/// [tokens] כש"שאלה"/"תשובה" שאחריה מספר נקראת "סימן" ("תשובה קלג" ←
/// "סימן קלג", #8486), או null כשאין כזו או ש"סימן" כתוב בשאילתה.
List<String>? responsaUnitAsSiman(List<String> tokens) {
  if (tokens.any(_isSiman)) return null;
  for (var i = 0; i + 1 < tokens.length; i++) {
    if (!responsaUnitWords.contains(tokens[i])) continue;
    final next = tokens[i + 1];
    if (hebrewTokenAlternatives(next).any(readsAsHebrewNumber) ||
        (next.isNotEmpty &&
            _thousandsWords.contains(next) &&
            i + 2 < tokens.length &&
            _thousandsRemainderValue(tokens[i + 2]) > 0)) {
      return [...tokens.take(i), 'סימן', ...tokens.skip(i + 1)];
    }
  }
  return null;
}

/// מחזיר טוקן + גרסת טרנספוזיציה לאותיות עבריות דו-תווניות.
/// לדוגמה: "טל" → ["טל", "לט"] (שתי שיטות מניין עבריות ל-39).
List<String> hebrewTokenAlternatives(String token) {
  final fullName = _structureAbbreviations[token];
  if (fullName != null) return [token, fullName];
  // "סק" הפוך הוא "קס" (160) — מילת מבנה אינה מספר.
  if (isStructureWord(token)) return [token];
  if (token.length == 2) {
    final c0 = token.codeUnitAt(0);
    final c1 = token.codeUnitAt(1);
    // אותיות עבריות U+05D0–U+05EA
    if (c0 >= 0x05D0 &&
        c0 <= 0x05EA &&
        c1 >= 0x05D0 &&
        c1 <= 0x05EA &&
        c0 != c1) {
      return [token, '${token[1]}${token[0]}'];
    }
  }
  return [token];
}

/// קיצור של מילת מבנה ושמה המלא ("סעי'" ← "סעיף").
const Map<String, String> _structureAbbreviations = {
  'סי': 'סימן',
  'סעי': 'סעיף',
  'סע': 'סעיף',
};

/// כתיב מקובל של מספר בכותרת ("סימן טו"ב" ל-17, "סימן יו"ד" ל-10); רק אחרי מילת מספור,
/// כי "יום טוב" ו"על יו"ד" אינם מספרים.
const Map<String, String> _conventionalNumeralSpellings = {
  'טוב': 'יז',
  'שדמ': 'שמד',
  'יוד': 'י',
};

const Set<String> _numeralSpellingUnitWords = {'סימן', 'סי', 'אות'};

const Map<String, String> _medialLetterForms = {
  'ך': 'כ',
  'ם': 'מ',
  'ן': 'נ',
  'ף': 'פ',
  'ץ': 'צ',
};

String? _conventionalNumeral(String token) {
  final spelling = _conventionalNumeralSpellings[token];
  if (spelling != null) return spelling;
  if (token.length != 2 ||
      token.codeUnitAt(0) < 0x05D0 ||
      token.codeUnitAt(0) > 0x05D8) {
    return null;
  }
  final tens = _medialLetterForms[token[1]];
  return tens == null ? null : '$tens${token[0]}';
}

const List<String> _thousandsLetters = ['', 'א', 'ב'];
const List<String> _thousandsWords = ['', 'אלף', 'אלפים'];

/// מספר מעל אלף אחרי "סימן"/"תשובה" נכתב בכותרות בשלושה כתיבים: "אלף כה",
/// "א כה" ו"תתרכה" (#8378). מחזיר את [tokens] בשני הכתיבים האחרים, כל אחד
/// עם המספר בכתיב שלו ([findRefHeadingHasNumber]), או ריק. כתיב באות
/// בשאילתה או בחלופה דורש אימות, כי "סימן א ב" יכול לציין גם טווח או סעיף.
List<({List<String> tokens, List<String> number, bool needsLetterThousands})>
findRefThousandsSpellings(List<String> tokens) {
  for (var i = 1; i < tokens.length; i++) {
    if (!_isNumberedUnit(tokens[i - 1])) continue;
    final token = tokens[i];
    final next = i + 1 < tokens.length ? tokens[i + 1] : '';
    final nextValue = _thousandsRemainderValue(next);
    var thousands = math.max(
      _thousandsLetters.indexOf(token),
      _thousandsWords.indexOf(token),
    );
    var rest = next;
    var length = 2;
    if (thousands <= 0 || nextValue <= 0 || nextValue >= 1000) {
      // כתיב "תת" בטוקן אחד.
      final value = readsAsHebrewNumber(token) ? gematriaToNumber(token) : 0;
      thousands = value ~/ 1000;
      rest = _hebrewNumeralWithTavs(value % 1000);
      length = 1;
      if (thousands < 1 || thousands > 2 || rest.isEmpty) continue;
    }
    final value = thousands * 1000 + gematriaToNumber(rest);
    return [
      for (final spelling in [
        [_thousandsLetters[thousands], rest],
        [_thousandsWords[thousands], rest],
        [_hebrewNumeralWithTavs(value)],
      ])
        if (spelling.length != length || spelling.first != token)
          (
            tokens: [
              ...tokens.take(i),
              ...spelling,
              ...tokens.skip(i + length),
            ],
            number: spelling,
            needsLetterThousands:
                (length == 2 && _thousandsLetters.contains(token)) ||
                (spelling.length == 2 &&
                    _thousandsLetters.contains(spelling.first)),
          ),
    ];
  }
  return const [];
}

bool _isNumberedUnit(String token) =>
    _isSiman(token) || responsaUnitWords.contains(token);

/// האם בכותרת [ownTokens] בא [number] מיד אחרי "סימן"/"תשובה" — כך "א א"
/// אינו נקרא 1001 בספר שבו "תשובה א" וסעיף "א" הם שתי רמות.
bool findRefHeadingHasNumber(List<String> ownTokens, List<String> number) {
  for (var i = 1; i + number.length <= ownTokens.length; i++) {
    if (!_isNumberedUnit(ownTokens[i - 1])) continue;
    var j = 0;
    while (j < number.length && ownTokens[i + j] == number[j]) {
      j++;
    }
    if (j == number.length ||
        (j == 1 &&
            number.length == 2 &&
            hebrewTokenAlternatives(number.last).contains(ownTokens[i + j]))) {
      return true;
    }
  }
  return false;
}

/// האם בכותרת [ownTokens] אלף כתוב באות אחרי "סימן"/"תשובה" ("תשובה א רא"),
/// או במילה ("סימן אלף א") כש-[word]. רק בספר שכותב אלף באות ולא במילה
/// "סימן א כה" נקרא 1025: בספר חסידים ובטעמי המנהגים, שכותבים "סימן תתרב",
/// "סימן א ב" הוא סימן א סעיף ב (#8378).
bool findRefHeadingHasLetterThousands(
  List<String> ownTokens, {
  bool word = false,
}) {
  final thousands = word ? _thousandsWords : _thousandsLetters;
  for (var i = 1; i + 1 < ownTokens.length; i++) {
    if (!_isNumberedUnit(ownTokens[i - 1]) ||
        thousands.indexOf(ownTokens[i]) <= 0) {
      continue;
    }
    final remainder = _thousandsRemainderValue(ownTokens[i + 1]);
    // כותרת "סימן ב ג" לבדה עשויה לציין טווח. גם מילה אחרי "סימן ב"
    // עשויה להיקרא כמספר; לכן מחפשים מספר דו־ספרתי ומעלה בסוף הכותרת.
    if (remainder < 1000 &&
        (word ? remainder > 0 : remainder >= 10 && i + 2 == ownTokens.length)) {
      return true;
    }
  }
  return false;
}

int _thousandsRemainderValue(String token) =>
    hebrewTokenAlternatives(token).any(readsAsHebrewNumber)
    ? gematriaToNumber(token)
    : 0;

/// מספר עברי שמאות מעל ת' שבו נכתבות בתוי"ן ("תתרכה" ל-1025).
String _hebrewNumeralWithTavs(int n) =>
    'ת' * (n ~/ 400) + (n % 400 == 0 ? '' : toHebrewNumeral(n % 400));

/// מילות יחידה שמספר סודר אחריהן ("חלק ראשון") שקול לאות-מספר ("חלק א").
const Set<String> _ordinalUnitWords = {
  'פרק',
  'שער',
  'חלק',
  'מאמר',
  'כלל',
  'דרך',
  'נר',
  'כרך',
  'מדור',
  'שורש',
  'ענף',
  'קונטרס',
  'היכל',
  'בית',
  'שמעתתא',
};

const Map<String, String> _ordinalNumerals = {
  'ראשון': 'א',
  'ראשונה': 'א',
  'שני': 'ב',
  'שניה': 'ב',
  'שנייה': 'ב',
  'שלישי': 'ג',
  'שלישית': 'ג',
  'רביעי': 'ד',
  'רביעית': 'ד',
  'חמישי': 'ה',
  'חמישית': 'ה',
  'ששי': 'ו',
  'שישי': 'ו',
  'ששית': 'ו',
  'שישית': 'ו',
  'שביעי': 'ז',
  'שביעית': 'ז',
  'שמיני': 'ח',
  'שמינית': 'ח',
  'תשיעי': 'ט',
  'תשיעית': 'ט',
  'עשירי': 'י',
  'עשירית': 'י',
};

String? _ordinalNumeralAfter(
  String previous,
  String token, {
  bool ordinals = true,
}) {
  if (_numeralSpellingUnitWords.contains(previous)) {
    return _conventionalNumeral(token);
  }
  return ordinals ? _ordinalNumeral(previous, token) : null;
}

/// מילת היחידה ב-[token], גם עם ה' הידיעה ("השער" ← "שער"); null כשאינה כזו.
String? _ordinalUnit(String token) => _ordinalUnitWords.contains(token)
    ? token
    : token.startsWith('ה') && _ordinalUnitWords.contains(token.substring(1))
    ? token.substring(1)
    : null;

String? _ordinalNumeral(String previous, String token) {
  if (!_ordinalUnitWords.contains(previous)) return null;
  return _ordinalNumerals[token] ??
      (token.startsWith('ה') ? _ordinalNumerals[token.substring(1)] : null);
}

String? _headingOrdinalNumeral(String previous, String token) {
  if (_ordinalUnit(previous) == null) return null;
  return _ordinalNumerals[token] ??
      (token.startsWith('ה') ? _ordinalNumerals[token.substring(1)] : null);
}

const Set<String> _volumeUnitWords = {'חלק', 'כרך'};

typedef FindRefVolume = ({String unit, int number, int index});
typedef FindRefVolumeDaf = ({
  DafCitation citation,
  List<FindRefVolume> volumes,
});

/// הציונים המפורשים של כרכים ב-[tokens] ("חלק א", "כרך שני").
Iterable<FindRefVolume> findRefVolumes(List<String> tokens) sync* {
  final numerals = findRefOrdinalsAsNumerals(tokens);
  for (var i = 0; i + 1 < numerals.length; i++) {
    final unit = numerals[i];
    if (!_volumeUnitWords.contains(unit)) continue;
    final token = numerals[i + 1];
    final number =
        int.tryParse(token, radix: 10) ??
        (hebrewTokenAlternatives(token).any(readsAsHebrewNumber)
            ? gematriaToNumber(token)
            : 0);
    if (number > 0) yield (unit: unit, number: number, index: i);
  }
}

/// האם [token] הוא "חלק" או "כרך" ו-[refTokens] קוראים לכרך בשם האחר.
bool matchesOtherVolumeWord(String token, List<String> refTokens) =>
    _volumeUnitWords.contains(token) &&
    refTokens.any((t) => t != token && _volumeUnitWords.contains(t));

/// האם כל כרך מ-[volumes] מצוין ב-[pathTokens] באותו מספר. "חלק" ו"כרך" שקולים:
/// בספר שמכיל כרך אחד בלבד, מספרו עשוי להופיע רק בשם הספר.
bool findRefVolumesMatch(
  List<FindRefVolume> volumes,
  List<String> pathTokens, {
  List<String> bookTitleTokens = const [],
}) {
  if (volumes.isEmpty) return true;
  final numbers = {for (final v in findRefVolumes(pathTokens)) v.number};
  if (numbers.isEmpty) {
    numbers.addAll(findRefVolumes(bookTitleTokens).map((v) => v.number));
  }
  return volumes.every((v) => numbers.contains(v.number));
}

/// האם [token] כתוב ב-[tokens] במפורש, ולא רק נגזר ממספר סודר שאחריו ("פרק ראשון" ל-"א").
bool findRefHasLiteralToken(List<String> tokens, String token) {
  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i] == token &&
        (i == 0 ||
            i + 1 == tokens.length ||
            _ordinalNumeral(tokens[i - 1], tokens[i + 1]) != token)) {
      return true;
    }
  }
  return false;
}

/// טוקני כותרת מנורמלים להתאמה; מספר סודר שפותח את הכותרת או פסוקית בה ("חלק ראשון") מוסיף גם את המספר.
/// [wholePath] - נתיב מחובר מכמה כותרות, שגבולות הכותרות בו אינם ידועים.
List<String> findRefHeadingTokens(String text, {bool wholePath = false}) {
  final tokens = <String>[];
  for (final clause in wholePath ? [text] : text.split(_headingClauseBreak)) {
    final clauseTokens = normalizeForFindRefMatch(clause).split(' ')
      ..removeWhere((t) => t.isEmpty);
    for (var i = clauseTokens.length - 1; i > 0; i--) {
      final ordinals = wholePath || i == 1;
      final numeral =
          _ordinalNumeralAfter(
            clauseTokens[i - 1],
            clauseTokens[i],
            ordinals: ordinals,
          ) ??
          (ordinals
              ? _headingOrdinalNumeral(clauseTokens[i - 1], clauseTokens[i])
              : null);
      if (numeral == null) continue;
      clauseTokens.insert(i, numeral);
      // "השער השלישי" נתפס גם ב"שער שלישי" / "שער ג".
      final unit = _ordinalUnit(clauseTokens[i - 1]);
      if (unit != null && unit != clauseTokens[i - 1]) {
        clauseTokens.insert(i, unit);
      }
    }
    tokens.addAll(clauseTokens);
  }
  return tokens;
}

// פוצל אחרי המפריד ולא עליו, כדי שנירמול של "כא:" לסימן עמוד לא ישתנה.
final RegExp _headingClauseBreak = RegExp(
  r'(?<=[,;()\[\]–—]|\s-\s)',
);

/// חלופה לשאילתת תוכן עניינים עם מספר סודר ("פרק שלישי" → "פרק ג").
/// כשאין מה להמיר מוחזרת הרשימה המקורית.
List<String> findRefOrdinalsAsNumerals(List<String> tokens) {
  List<String>? numerals;
  for (var i = 1; i < tokens.length; i++) {
    final number = _ordinalNumeral(tokens[i - 1], tokens[i]);
    if (number != null) (numerals ??= tokens.toList())[i] = number;
  }
  return numerals ?? tokens;
}

final RegExp _hebrewNumber = RegExp(
  r'^ת*[קרש]?(?:טו|טז|[יכלמנסעפצ]?[א-ט]?)$',
);

/// האם [token] כתוב כמספר עברי בסדר יורד, בכל אורך ("קמח", "תקמח", "תתקה").
bool readsAsHebrewNumber(String token) =>
    token.isNotEmpty && _hebrewNumber.hasMatch(token);

/// האם [token] הוא ראשי-תיבות של [words] — כל מילה תורמת תחילית רצופה
/// והצירוף שווה בדיוק לטוקן ("יוד" ← "יורה דעה", "אהע" ← "אבן העזר").
/// הסף (3 תווים, שתי מילים לפחות) מונע מטוקן-מיקום קצר להיתפס ככותרת.
bool hebrewAbbreviationMatchesWords(String token, List<String> words) {
  if (token.length < 3 || words.length < 2) return false;

  bool walk(int wordIndex, int pos) {
    if (wordIndex == words.length) return pos == token.length;
    final word = words[wordIndex];
    final remaining = token.length - pos;
    if (remaining <= 0) return false;
    final maxLen = word.length < remaining ? word.length : remaining;
    for (var len = 1; len <= maxLen; len++) {
      if (word.codeUnitAt(len - 1) != token.codeUnitAt(pos + len - 1)) break;
      if (walk(wordIndex + 1, pos + len)) return true;
    }
    return false;
  }

  return walk(0, 0);
}

/// מנתח טוקני-מיקום כציטוט דף בפורמט "מספר ואחריו עמוד אופציונלי" (אחרי הפשטת
/// "דף"/"עמוד"). מחזיר null אם אינו ציטוט דף נקי — אז המתקשר משתמש בהתאמה
/// הרגילה. הבחנה זו מונעת ש-"ב" בודד (מספר דף) ייתפס ע"י סימון צד ע"ב
/// (הנקודתיים שבנרמול הופכות ל-"ב") של כל דף במסכת.
DafCitation? parseDafCitation(List<String> tokens) {
  final loc = tokens
      .where((t) => t != 'דף' && t != 'עמוד')
      .toList(growable: false);
  if (loc.isEmpty) return null;

  // מספר דף: 1–3 אותיות עבריות בלבד (כדי לא לתפוס מילות-הקשר כמו "ראשון").
  final number = loc.first;
  if (number.isEmpty ||
      number.length > 3 ||
      !number.codeUnits.every((c) => c >= 0x05D0 && c <= 0x05EA)) {
    return null;
  }

  String? amud;
  if (loc.length >= 2) {
    if (loc[1] == 'א' || loc[1] == 'ב') {
      amud = loc[1];
    } else {
      return null; // טוקן מיקום שני שאינו עמוד — אינו ציטוט דף פשוט
    }
  }
  if (loc.length > (amud != null ? 2 : 1)) return null;
  return (number: number, amud: amud);
}

/// ציטוט דף מהטוקן "דף" ואילך, גם כששם קודם לו ("מאימתי דף ב"), או null.
DafCitation? parseDafCitationFromDafToken(List<String> tokens) {
  final dafAt = tokens.indexOf('דף');
  return dafAt < 0 ? null : parseDafCitation(tokens.sublist(dafAt));
}

/// ציון דף בכרך, עם "דף" מפורש או מיד אחרי מספר הכרך.
FindRefVolumeDaf? parseVolumeDafCitation(
  List<String> tokens,
  DafCitation? explicitDaf,
) {
  final dafAt = tokens.indexOf('דף');
  if (dafAt >= 0) {
    if (explicitDaf == null) return null;
    final volumes = findRefVolumes(tokens.sublist(0, dafAt)).toList();
    return volumes.isEmpty ? null : (citation: explicitDaf, volumes: volumes);
  }
  for (final volume in findRefVolumes(tokens)) {
    final citation = parseDafCitation(tokens.sublist(volume.index + 2));
    if (citation != null &&
        hebrewTokenAlternatives(citation.number).any(readsAsHebrewNumber)) {
      return (citation: citation, volumes: [volume]);
    }
  }
  return null;
}

/// התאמה מיקומית של טוקני ערך בפורמט "דף מספר עמוד" לציטוט דף [cite].
/// מחזיר null אם הערך אינו בפורמט "דף ..." (אז המתקשר משתמש בהתאמה הרגילה),
/// אחרת bool האם המספר (וגם העמוד, אם צוין בשאילתה) תואמים.
///
/// [implicitDaf] מקבל גם כותרת בלי "דף" — "ב." או "תלמוד ב." — ומיועד רק
/// לשאילתה עם "דף" בספר שבנוי מדפים; אחרת "ב." הוא סעיף ממוספר.
bool? matchDafCitation(
  List<String> ownTokens,
  DafCitation cite, {
  bool implicitDaf = false,
}) {
  var heading = ownTokens;
  if (implicitDaf && _isBareDafHeading(heading)) {
    heading = ['דף', ...heading.sublist(heading.length - 2)];
  }
  if (heading.length < 2 || heading.first != 'דף') return null;
  if (!hebrewTokenAlternatives(cite.number).contains(heading[1])) {
    return false;
  }
  if (cite.amud != null) {
    // "דף מג עמוד א": העמוד אחרי המילה "עמוד".
    final amudAt = heading.length > 3 && heading[2] == 'עמוד' ? 3 : 2;
    final entryAmud = heading.length > amudAt
        ? _amudToken(heading[amudAt])
        : null;
    if (cite.amud != entryAmud) return false;
  }
  return true;
}

/// עמוד כטוקן מנורמל: "א"/"ב" (מ-"."/":" או "עמוד א") או "עא"/"עב" (ע"א/ע"ב).
String? _amudToken(String token) => switch (token) {
  'א' || 'עא' => 'א',
  'ב' || 'עב' => 'ב',
  _ => null,
};

/// "ב." / "תלמוד ב." אחרי נרמול: מספר דף ועמוד, בלי "דף".
bool _isBareDafHeading(List<String> tokens) {
  final start = tokens.length == 3 && tokens.first == 'תלמוד' ? 1 : 0;
  if (tokens.length - start != 2) return false;
  final number = tokens[start];
  return number.length <= 3 &&
      number.codeUnits.every((c) => c >= 0x05D0 && c <= 0x05EA) &&
      (tokens[start + 1] == 'א' || tokens[start + 1] == 'ב');
}

/// האם כותרת ה"דף" הקרובה בנתיב (הערך עצמו או האב הקרוב) תואמת ל-[cite].
/// "ב" של "דף יב" או של תת-כותרת תחתיו אינו דף ב.
bool nearestDafInPathMatches(List<String> pathTokens, DafCitation cite) {
  final dafAt = pathTokens.lastIndexOf('דף');
  return dafAt >= 0 &&
      matchDafCitation(pathTokens.sublist(dafAt), cite) == true;
}

/// בודק אם כותרת TOC תואמת להפניה חופשית של תוסף (למשל "ס\"ד ע\"ב" ↔ "דף סד:").
/// תחילה התאמה גולמית, ואז התאמת טוקנים מנורמלים — כדי לגשר על פערי
/// גרשיים, "דף"/"עמוד", וסימון העמוד ("ע\"א/ע\"ב" מול ".":/":") שבין התוסף ל-TOC.
bool tocTextMatchesRef(String tocText, String ref) {
  if (ref.isEmpty) return false;
  if (tocText.contains(ref)) return true;
  final refTokens = _refMatchTokens(ref);
  if (refTokens.isEmpty) return false;
  final tocTokens = _refMatchTokens(tocText);
  // תת-רצף מסודר — הסדר מבדיל בין מספר הדף לציון העמוד,
  // כך ש"ב ע\"א" (ב,א) לא יתאים ל"דף א:" (א,ב).
  var ti = 0;
  for (final token in refTokens) {
    while (ti < tocTokens.length && tocTokens[ti] != token) {
      ti++;
    }
    if (ti == tocTokens.length) return false;
    ti++;
  }
  return true;
}

List<String> _refMatchTokens(String s) =>
    normalizeForFindRefMatch(s)
        .split(' ')
        .map((t) => t == 'עא' ? 'א' : (t == 'עב' ? 'ב' : t))
        .where((t) => t.isNotEmpty && t != 'דף' && t != 'עמוד')
        .toList();
