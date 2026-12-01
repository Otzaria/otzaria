/// מבנה ספר מקרא כפי ששמור במסד: שורת ספר (`<h1>`), שורת פרק (`<h2>`) ושורת
/// פסוק שמספרו באותיות בתחילתה (`(א) ...`), עם פתוחה/סתומה בסוף הפסוק.
///
/// במצב קריאה רציף של ספרי מקרא אין חלוקת פרקים בגוף הטקסט: כותרות הפרקים
/// ומספרי הפסוקים עוברים לגליון הצדדי, והפסקה נשברת רק בפתוחה ובשם ספר.
/// כמו כל מצב רציף, זה לתצוגה בלבד — הנוסח, השורות והאינדקסים אינם משתנים.
library;

import 'package:otzaria/text_book/utils/mikra_dorot.dart';
import 'package:otzaria/text_book/utils/mikra_songs.dart';
import 'package:otzaria/tools/tikkun_korim/data/aliyot_index.g.dart';
import 'package:otzaria/tools/tikkun_korim/data/tanach_structure.g.dart';
import 'package:otzaria/utils/text/numeral_formats.dart';

enum MikraLineKind { bookTitle, chapterTitle, verse, other }

/// ציון הגליון של שורת פסוק: הפרק מופיע רק בפסוק הראשון בפרק.
class MikraGutterLabel {
  const MikraGutterLabel({this.chapter, required this.verse});

  /// הפרק באותיות, או null כשהפסוק אינו ראשון בפרק.
  final String? chapter;
  final String verse;

  @override
  bool operator ==(Object other) =>
      other is MikraGutterLabel &&
      other.chapter == chapter &&
      other.verse == verse;

  @override
  int get hashCode => Object.hash(chapter, verse);

  @override
  String toString() => chapter == null ? verse : '$chapter:$verse';
}

/// ציון החלוקה המסורתית בגליון: שם הפרשה (בפסוק הראשון בה) והעלייה.
class MikraDivisionLabel {
  const MikraDivisionLabel({this.parasha, required this.aliyah});

  /// שם הפרשה, רק בעלייה הראשונה שלה.
  final String? parasha;

  /// שם העלייה: ראשון, שני, שלישי ...
  final String aliyah;

  @override
  bool operator ==(Object other) =>
      other is MikraDivisionLabel &&
      other.parasha == parasha &&
      other.aliyah == aliyah;

  @override
  int get hashCode => Object.hash(parasha, aliyah);

  @override
  String toString() => parasha == null ? aliyah : '$parasha $aliyah';
}

class MikraLine {
  const MikraLine({
    required this.kind,
    this.chapter = 0,
    this.verse = 0,
    this.petucha = false,
    this.setuma = false,
  });

  final MikraLineKind kind;
  final int chapter;
  final int verse;

  /// הפסוק מסתיים בפרשה פתוחה: השורה הבאה נפתחת בפסקה חדשה.
  final bool petucha;

  /// הפסוק מסתיים בפרשה סתומה: ריווח ברצף, בלי שבירת שורה.
  final bool setuma;
}

final RegExp _tags = RegExp(r'<[^>]*>');
final RegExp _versePrefixText = RegExp(
  "^\\s*\\(([\\u05D0-\\u05EA'\"\\u05F3\\u05F4]{1,5})\\)\\s*",
);
final RegExp _versePrefixHtml = RegExp(
  "^((?:\\s*<[^>]+>)*)\\s*\\([\\u05D0-\\u05EA'\"\\u05F3\\u05F4]{1,5}\\)\\s*",
);
final RegExp _chapterTitle = RegExp(
  "^\\s*\\u05E4\\u05E8\\u05E7\\s+([\\u05D0-\\u05EA'\"\\u05F3\\u05F4]{1,5})\\s*\$",
);

/// ערך גימטרי של מספר באותיות ("יא" → 11); 0 אם אינו מספר תקין.
int parseHebrewNumeral(String letters) {
  const values = {
    'א': 1, 'ב': 2, 'ג': 3, 'ד': 4, 'ה': 5, 'ו': 6, 'ז': 7, 'ח': 8, 'ט': 9, //
    'י': 10, 'כ': 20, 'ל': 30, 'מ': 40, 'נ': 50, 'ס': 60, 'ע': 70, 'פ': 80,
    'צ': 90, 'ק': 100, 'ר': 200, 'ש': 300, 'ת': 400,
  };
  var total = 0;
  for (final rune in letters.runes) {
    final value = values[String.fromCharCode(rune)];
    if (value == null) continue;
    total += value;
  }
  return total;
}

/// הסרת מספר הפסוק `(א)` מתחילת שורה, בלי לגעת בתגיות שלפניו.
String stripMikraVersePrefix(String html) =>
    html.replaceFirstMapped(_versePrefixHtml, (match) => match.group(1) ?? '');

final RegExp _petuchaMark = RegExp(
  r'<span class="mam-spi-pe">(.*?)</span>(?:\s*<br\s*/?>)?',
  dotAll: true,
);

/// הערת המהדורה: הסימן וההערה שאחריו.
const String _footnote =
    r'<sup class="footnote-marker">[^<]*</sup><i class="footnote">(?:(?!</i>)[\s\S])*</i>';
final RegExp _footnotes = RegExp(_footnote);

/// פתוחה בסוף הפסוק — רק היא חותכת את הפסקה אחרי השורה. אחריה מותרות רק הערות
/// המהדורה, שהן על הפתוחה עצמה (שמות לג, כג; ויקרא ז, כא ו-כז). פתוחה באמצע
/// פסוק («פסקא באמצע פסוק», 24 מקומות) שוברת את השורה בתוך הפסוק.
final RegExp _petuchaAtEnd = RegExp(
  r'<span class="mam-spi-pe">[^<]*</span>\s*(?:<br\s*/?>)?\s*(?:' +
      _footnote +
      r'\s*)*$',
);

/// אחרי [m] אין עוד כתוב בשורה: רק רווחים והערות המהדורה.
bool mikraBlankAfter(Match m) =>
    m.input.substring(m.end).replaceAll(_footnotes, '').trim().isEmpty;

final RegExp _setumaMark = RegExp(
  r'<span class="mam-spi-samekh">(.*?)</span>(?:\s*<br\s*/?>)?',
  dotAll: true,
);

/// צבע סימוני {פ} ו-{ס} בגוף הכתוב.
const String kMikraMarkColor = '#8a8579';

/// ריווח הסתומה: ארבעה רווחי em (כתשע אותיות) לפני סימון {ס}.
const String _setumaGap = '    ';

/// שורת מקרא לתצוגה רציפה: בלי `(א)`, וסימוני הפרשיות באפור מוקטן. פתוחה בסוף
/// הפסוק אינה שוברת שורה בעצמה — הפריסה חותכת את הפסקה אחריה; פתוחה באמצע
/// פסוק שומרת את שבירת השורה שבמסד. הסתומה היא ריווח ברצף.
String mikraDisplayHtml(String html) {
  var out = stripMikraVersePrefix(
    mikraKetivQereHtml(html),
  ).replaceAll(_nekudaMarks, '');
  out = out.replaceAllMapped(
    _petuchaMark,
    // פתוחה באמצע פסוק: שבירת השורה נשארת, וההמשך נפתח בשורה חדשה.
    (m) =>
        '<small><span style="color:$kMikraMarkColor"> ${m.group(1)}</span></small>'
        '${mikraBlankAfter(m) ? '' : '<br>'}',
  );
  out = out.replaceAllMapped(
    _setumaMark,
    (m) =>
        '<small><span style="color:$kMikraMarkColor"> ${m.group(1)}</span></small>$_setumaGap',
  );
  return out;
}

/// קרי בגליון: הקרי (מנוקד ומוטעם) של כתיב שבשורה, או הערה כשאין אחד מהם.
class MikraQere {
  const MikraQere({required this.letterOffset, this.qere, this.note});

  /// מספר האותיות (א–ת) בשורה המוצגת לפני הכתיב — מיקומו בשורה, שאינו תלוי
  /// בהסרת ניקוד, טעמים ופיסוק.
  final int letterOffset;

  /// הקרי, בלי סוגריים; null בכתיב ולא קרי.
  final String? qere;

  /// «כתיב ולא קרי» / «קרי ולא כתיב»; null בכתיב וקרי.
  final String? note;

  @override
  bool operator ==(Object other) =>
      other is MikraQere &&
      other.letterOffset == letterOffset &&
      other.qere == qere &&
      other.note == note;

  @override
  int get hashCode => Object.hash(letterOffset, qere, note);

  @override
  String toString() => [?qere, ?note].join(' ');
}

const String kMikraKetivOnly = 'כתיב ולא קרי';
const String kMikraQereOnly = 'קרי ולא כתיב';

final RegExp _kqOpen = RegExp(r'<span class="mam-kq(-k|-q|-trivial)?">');
final RegExp _spanTag = RegExp(r'<(/?)span\b[^>]*>');
final RegExp _maqafBetween = RegExp(r'</span>\s*־\s*<span');
final RegExp _hebrewLetter = RegExp('[א-ת]');
final RegExp _footnoteBody = RegExp(
  r'<i class="footnote">(?:(?!</i>)[\s\S])*</i>',
);

/// מקום רכיב הקרי בגוף (עיגול מעודן בגובה האותיות, בלי ריווח נוסף).
const String kMikraQereGap =
    '<small><span style="color:$kMikraMarkColor">∘</span></small>';

/// סוף ה-`</span>` שסוגר את ה-`<span>` שמתחיל ב-[start]; -1 אם אינו סגור.
int _spanEnd(String html, int start) {
  var depth = 0;
  for (final m in _spanTag.allMatches(html, start)) {
    depth += m.group(1)!.isEmpty ? 1 : -1;
    if (depth == 0) return m.end;
  }
  return -1;
}

/// תוכן ה-`<span class="[cls]">` הראשון ב-[html], או null.
String? _spanContent(String html, String cls) {
  final open = '<span class="$cls">';
  final at = html.indexOf(open);
  if (at < 0) return null;
  final end = _spanEnd(html, at);
  return end < 0 ? null : html.substring(at + open.length, end - 7);
}

/// מילה בלי סוגריה [open]/[close] ובלי תגיות; מקף בסופה — בנפרד.
({String word, bool maqaf}) _bare(String html, String open, String close) {
  var w = html.replaceAll(_tags, '').trim();
  // המקף — אחרי הסוגר («(יעבור)־») או לפניו («[לְכָה־]»).
  var maqaf = w.endsWith('־');
  if (maqaf) w = w.substring(0, w.length - 1);
  if (w.startsWith(open)) w = w.substring(1);
  if (w.endsWith(close)) w = w.substring(0, w.length - 1);
  if (w.endsWith('־')) {
    maqaf = true;
    w = w.substring(0, w.length - 1);
  }
  return (word: w.trim(), maqaf: maqaf);
}

/// מקום כתיב וקרי אחד בשורה: הטווח במקור, מה שמוצג בגוף, והקרי לגליון.
typedef _KetivQere = ({int start, int end, String body, MikraQere? qere});

int _letters(String html) => _hebrewLetter
    .allMatches(
      stripMikraVersePrefix(html)
          .replaceAll(_footnoteBody, '')
          .replaceAll(_tags, ''),
    )
    .length;

/// כל מקומות הכתיב והקרי בשורה, לפי הסדר.
List<_KetivQere> _scanKetivQere(String html) {
  if (!html.contains('mam-kq')) return const [];
  final out = <_KetivQere>[];
  final shown = StringBuffer();
  var cursor = 0;
  var from = 0;
  while (true) {
    final m = _kqOpen.firstMatch(html.substring(from));
    if (m == null) break;
    final at = from + m.start;
    final end = _spanEnd(html, at);
    if (end < 0) break;
    shown.write(html.substring(cursor, at));
    final inner = html.substring(at + m.end - m.start, end - 7);
    final offset = _letters(shown.toString());
    String body;
    MikraQere? qere;
    switch (m.group(1)) {
      case '-k':
        final k = _bare(inner, '(', ')');
        body = '${k.word}${k.maqaf ? '־' : ''}';
        qere = MikraQere(letterOffset: offset, note: kMikraKetivOnly);
      case '-q':
        body = kMikraQereGap;
        qere = MikraQere(
          letterOffset: offset,
          qere: _bare(inner, '[', ']').word,
          note: kMikraQereOnly,
        );
      case '-trivial':
        body = inner;
      default:
        final k = _spanContent(inner, 'mam-kq-k');
        final q = _spanContent(inner, 'mam-kq-q');
        if (k == null || q == null) {
          body = html.substring(at, end);
        } else {
          final ketiv = _bare(k, '(', ')');
          final qereWord = _bare(q, '[', ']');
          // מקף בין הכתיב לקרי נשאר אחרי הכתיב; מקף שבקרי — רווח, שהכתיב
          // לא יידבק למילה שאחריו.
          final maqaf = _maqafBetween.hasMatch(inner)
              ? '־'
              : qereWord.maqaf
              ? ' '
              : '';
          body = '${ketiv.word}$maqaf';
          qere = MikraQere(letterOffset: offset, qere: qereWord.word);
        }
    }
    out.add((start: at, end: end, body: body, qere: qere));
    shown.write(body);
    cursor = end;
    from = end;
  }
  return out;
}

/// כתיב וקרי «כמסורה»: בגוף — הכתיב בלי סוגריים, והקרי עובר לגליון
/// ([MikraStructure.qereAt]). קרי ולא כתיב — עיגול מעודן במקומו.
String mikraKetivQereHtml(String html) {
  final pieces = _scanKetivQere(html);
  if (pieces.isEmpty) return html;
  final out = StringBuffer();
  var cursor = 0;
  for (final p in pieces) {
    out
      ..write(html.substring(cursor, p.start))
      ..write(p.body);
    cursor = p.end;
  }
  return (out..write(html.substring(cursor))).toString();
}

/// הקרי של השורה [html] לגליון, לפי סדר הכתיבים בה.
List<MikraQere> mikraQereOf(String html) => [
  for (final p in _scanKetivQere(html)) ?p.qere,
];

/// מקומות הכתיב והקרי בשורה, להסטת עמודות: הטווח במקור וה-HTML שבגוף.
List<({int start, int end, String body})> mikraKetivQerePieces(String html) => [
  for (final p in _scanKetivQere(html))
    (start: p.start, end: p.end, body: p.body),
];

/// נקוד על (עשרה מקומות בתורה וחמישה בנ"ך): נקודה אחת על האות (U+05C4), או
/// תחתיה (U+05C5, תהלים כז, יג). בגופן הנקודה היא סימן צרוף, בגבהים שונים ועם
/// הטעמים; בתצוגה היא מוסרת מן הטקסט ומצוירת — אחת לאות, בגובה אחיד.
class MikraNekuda {
  const MikraNekuda({required this.letterOffset, this.above = true});

  /// מספר האותיות בשורה המוצגת לפני האות המנוקדת.
  final int letterOffset;

  /// מעל האות (U+05C4); false — תחתיה (U+05C5).
  final bool above;

  @override
  bool operator ==(Object other) =>
      other is MikraNekuda &&
      other.letterOffset == letterOffset &&
      other.above == above;

  @override
  int get hashCode => Object.hash(letterOffset, above);

  @override
  String toString() => '$letterOffset${above ? '' : '↓'}';
}

final RegExp _nekudaMarks = RegExp('[ׅׄ]');

/// הנקודות שבשורה [html], לפי מקום האות בשורה המוצגת.
List<MikraNekuda> mikraNekudotOf(String html) {
  if (!_nekudaMarks.hasMatch(html)) return const [];
  final text = stripMikraVersePrefix(mikraKetivQereHtml(html))
      .replaceAll(_footnoteBody, '')
      .replaceAll(_tags, '');
  final out = <MikraNekuda>[];
  var letters = 0;
  for (final rune in text.runes) {
    if (rune >= 0x05D0 && rune <= 0x05EA) {
      letters++;
    } else if ((rune == 0x05C4 || rune == 0x05C5) && letters > 0) {
      final dot = MikraNekuda(letterOffset: letters - 1, above: rune == 0x05C4);
      if (!out.contains(dot)) out.add(dot);
    }
  }
  return out;
}

class MikraStructure {
  MikraStructure._(
    this.lines,
    this._labels,
    this._qere,
    this._nekudot,
    this.songs,
    this._divisions,
    this._dorot,
  );

  /// צורות השירה שבספר (שירת הים, האזינו ועוד), לפי סדרן.
  final List<MikraSong> songs;
  final Map<int, MikraDorotLabel> _dorot;

  final List<MikraLine> lines;
  final Map<int, MikraGutterLabel> _labels;
  final Map<int, List<MikraQere>> _qere;
  final Map<int, List<MikraNekuda>> _nekudot;
  final Map<int, MikraDivisionLabel> _divisions;

  /// ספר מקרא מזוהה כשכל שורה היא כותרת או פסוק, ויש בו כותרות פרק.
  /// מחזיר null לכל ספר אחר — והתצוגה נשארת כמות שהיא.
  ///
  /// [bookTitle] — שם הספר במסד ("שמות"): לצורות השירה שבו, ובחמשה חומשי
  /// תורה — לפרשות ולעליות בגליון.
  static MikraStructure? parse(List<String> content, {String? bookTitle}) {
    if (content.length < 3) return null;
    final lines = <MikraLine>[];
    final labels = <int, MikraGutterLabel>{};
    final qere = <int, List<MikraQere>>{};
    final nekudot = <int, List<MikraNekuda>>{};
    var chapter = 0;
    var chapters = 0;
    var verses = 0;
    var chapterAnnounced = true;
    for (var i = 0; i < content.length; i++) {
      final raw = content[i];
      final head = raw.trimLeft();
      if (head.startsWith('<h1')) {
        lines.add(const MikraLine(kind: MikraLineKind.bookTitle));
        continue;
      }
      final text = raw.replaceAll(_tags, '').replaceAll('&nbsp;', ' ').trim();
      if (head.startsWith('<h2')) {
        final match = _chapterTitle.firstMatch(text);
        chapter = match == null
            ? chapter + 1
            : parseHebrewNumeral(match.group(1)!);
        chapters++;
        chapterAnnounced = false;
        lines.add(
          MikraLine(kind: MikraLineKind.chapterTitle, chapter: chapter),
        );
        continue;
      }
      final match = _versePrefixText.firstMatch(text);
      if (match == null) {
        lines.add(const MikraLine(kind: MikraLineKind.other));
        continue;
      }
      final verse = parseHebrewNumeral(match.group(1)!);
      verses++;
      lines.add(
        MikraLine(
          kind: MikraLineKind.verse,
          chapter: chapter,
          verse: verse,
          petucha: _petuchaAtEnd.hasMatch(raw),
          setuma: raw.contains('mam-spi-samekh'),
        ),
      );
      final lineQere = mikraQereOf(raw);
      if (lineQere.isNotEmpty) qere[i] = List.unmodifiable(lineQere);
      final lineDots = mikraNekudotOf(raw);
      if (lineDots.isNotEmpty) nekudot[i] = List.unmodifiable(lineDots);
      labels[i] = MikraGutterLabel(
        chapter: chapterAnnounced ? null : toHebrewNumeral(chapter),
        verse: toHebrewNumeral(verse),
      );
      chapterAnnounced = true;
    }
    // כל שורה היא ספר, פרק או פסוק; אחרת זה אינו נוסח מקרא במבנה הזה.
    if (chapters == 0 || verses == 0) return null;
    if (lines.any((line) => line.kind == MikraLineKind.other)) return null;
    return MikraStructure._(
      List<MikraLine>.unmodifiable(lines),
      Map<int, MikraGutterLabel>.unmodifiable(labels),
      Map<int, List<MikraQere>>.unmodifiable(qere),
      Map<int, List<MikraNekuda>>.unmodifiable(nekudot),
      [
        for (final song in mikraSongsOf(bookTitle))
          if (song.lastLine < content.length) song,
      ],
      Map<int, MikraDivisionLabel>.unmodifiable(
        _divisionsFor(lines, bookTitle),
      ),
      Map<int, MikraDorotLabel>.unmodifiable(_dorotFor(lines, bookTitle)),
    );
  }

  MikraLineKind kindAt(int line) =>
      line >= 0 && line < lines.length ? lines[line].kind : MikraLineKind.other;

  /// שורות הספר — הן היחידות ששוברות את הרצף.
  late final List<int> bookTitleLines = [
    for (var i = 0; i < lines.length; i++)
      if (lines[i].kind == MikraLineKind.bookTitle) i,
  ];

  /// שורות שאחריהן נחתכת הפסקה: פרשה פתוחה, והשורות שלפני כל שירה ובסופה —
  /// השירה פריט אחד, ופתוחה שבתוכה אינה חותכת אותה.
  late final List<int> paragraphEndLines = ([
    for (var i = 0; i < lines.length; i++)
      if (lines[i].petucha && !_insideSong(i)) i,
    for (final song in songs) ...[song.firstLine - 1, song.lastLine],
  ].where((line) => line >= 0 && line < lines.length).toSet().toList()..sort());

  bool _insideSong(int line) =>
      songs.any((s) => line >= s.firstLine && line < s.lastLine);

  /// השירה שפותחת בשורה [line], או null.
  MikraSong? songAt(int line) {
    for (final song in songs) {
      if (song.firstLine == line) return song;
    }
    return null;
  }

  /// כותרת פרק אינה מוצגת בגוף הטקסט; מספרה עובר לגליון.
  bool isHiddenLine(int line) => kindAt(line) == MikraLineKind.chapterTitle;

  /// הקרי שבשורה, לגליון שמנגד לפרק ולפסוק; ריק בשורה בלי כתיב וקרי.
  List<MikraQere> qereAt(int line) => _qere[line] ?? const [];

  /// נקוד על שבשורה, לציור; ריק בשורה בלי נקודות.
  List<MikraNekuda> nekudotAt(int line) => _nekudot[line] ?? const [];

  /// ציון הגליון של שורה, או null לשורה שאינה פסוק.
  MikraGutterLabel? gutterLabelAt(int line) => _labels[line];

  /// פרשה ועלייה שמתחילות בשורה, או null.
  MikraDivisionLabel? divisionAt(int line) => _divisions[line];

  /// השנה לבריאת העולם שבגליון (באותיות זהב), או null.
  MikraDorotLabel? dorotAt(int line) => _dorot[line];

  /// יש בספר שנים לבריאת העולם (ולכן גליון רחב יותר בשמאל).
  bool get hasDorot => _dorot.isNotEmpty;

  late final List<int> _divisionStarts = _divisions.keys.toList()..sort();

  /// הפרשה והעלייה שהשורה [line] בתוכן; null לפני העלייה הראשונה, ובספר
  /// שאין בו פרשות (שאינו בתורה).
  ({String parasha, String aliyah})? citationAt(int line) {
    String? parasha;
    String? aliyah;
    for (final start in _divisionStarts) {
      if (start > line) break;
      final label = _divisions[start]!;
      aliyah = label.aliyah;
      parasha = label.parasha ?? parasha;
    }
    if (parasha == null || aliyah == null) return null;
    return (parasha: parasha, aliyah: aliyah);
  }

  /// פתוחה/סתומה בשורה — לרינדור (שבירה/ריווח).
  bool petuchaAt(int line) =>
      line >= 0 && line < lines.length && lines[line].petucha;
  bool setumaAt(int line) =>
      line >= 0 && line < lines.length && lines[line].setuma;
}

/// הפרשות והעליות של ספר בתורה, לפי טבלת תיקון קוראים: שורת הפסוק שבה כל עלייה
/// מתחילה. פרשות מחוברות ומפטיר אינן מסומנות (הן חוזרות על פסוקים קיימים).
Map<int, MikraDivisionLabel> _divisionsFor(
  List<MikraLine> lines,
  String? bookTitle,
) {
  final book = bookTitle == null ? null : kAliyotIndex[bookTitle];
  if (book is! Map) return const {};
  final firstLineOfVerse = <int, int>{};
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.kind != MikraLineKind.verse) continue;
    firstLineOfVerse.putIfAbsent(line.chapter * 1000 + line.verse, () => i);
  }
  final result = <int, MikraDivisionLabel>{};
  book.forEach((parasha, aliyot) {
    if (parasha is! String || parasha.contains('-') || aliyot is! List) return;
    var first = true;
    for (final aliya in aliyot) {
      if (aliya is! Map) continue;
      final name = kAliyaDisplayNames[aliya['aliya']];
      if (name == null || name == 'מפטיר') continue;
      final parts = '${aliya['from']}'.split(':');
      if (parts.length != 2) continue;
      final key =
          (int.tryParse(parts[0]) ?? 0) * 1000 + (int.tryParse(parts[1]) ?? 0);
      final line = firstLineOfVerse[key];
      if (line == null) continue;
      result[line] = MikraDivisionLabel(
        parasha: first ? parasha : null,
        aliyah: name,
      );
      first = false;
    }
  });
  return result;
}

/// השנה שבגליון לכל שורת פסוק: בפסוק שהקטע מתחיל בו, ובפסוק הראשון של כל
/// פרק — הקטע שהפרק בתוכו (בגוון מעומעם).
Map<int, MikraDorotLabel> _dorotFor(List<MikraLine> lines, String? bookTitle) {
  final segments = mikraDorotOf(bookTitle);
  if (segments.isEmpty) return const {};
  final result = <int, MikraDorotLabel>{};
  final seen = <(int, int)>{};
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.kind != MikraLineKind.verse) continue;
    // פסוק שנמשך בכמה שורות — רק בראשונה.
    if (!seen.add((line.chapter, line.verse))) continue;
    final at = mikraDorotSegmentAt(segments, line.chapter, line.verse);
    if (at == null || (!at.start && line.verse != 1)) continue;
    result[i] = MikraDorotLabel(
      years: at.segment.years,
      what: at.segment.what,
      start: at.start,
      opinions: at.segment.opinions,
    );
  }
  return result;
}
