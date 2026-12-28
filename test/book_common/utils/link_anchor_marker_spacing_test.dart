import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/theme/app_fonts.dart';

// #4394, הערה א של Bshlomecha על PR #7346 (16.12): הציון מתייחס למילה שאחריו,
// ולכן חטיבת הציונים קרובה מעט יותר למילה שאחריה מאשר למילה שלפניה — אבל
// לעולם אינה נצמדת אליה.
//
// המדידה בגופנים האמיתיים של האפליקציה: גופן הקריאה FrankRuhlCLM (ברירת
// המחדל) בגודל 25, והציון בגופן ובגודל של הווריאנט שלו — כמו בפריסה של
// הקריאה הרציפה ושל ה-HTML.

const double _fontSize = 25;
const String _bodyFont = 'FrankRuhlCLM';

Link _link(String title, int anchorStart, String label) => Link(
  heRef: '$title, א, $label',
  index1: 1,
  path2: title,
  index2: 1,
  connectionType: 'commentary',
  anchorStart: anchorStart,
  anchorLabel: label,
);

final _markerRe = RegExp(
  r'<span class="link-anchor link-anchor-(\d+)[^"]*">(.*?)</span>',
);

/// פריסת שורת ה-HTML: טקסט הספר בגופן הקריאה, וכל ציון בגופן ובגודל של
/// הווריאנט שלו. מחזיר את הפסקה ואת הטווח (בטקסט הגלוי) של כל אות ציון.
({TextPainter painter, String text, List<TextRange> glyphs}) _layout(
  String html, {
  double? width,
}) {
  final body = const TextStyle(fontFamily: _bodyFont, fontSize: _fontSize);
  final spans = <InlineSpan>[];
  final glyphs = <TextRange>[];
  final text = StringBuffer();
  var last = 0;
  for (final match in _markerRe.allMatches(html)) {
    final before = html.substring(last, match.start);
    spans.add(TextSpan(text: before, style: body));
    text.write(before);
    final variant = kLinkAnchorVariants[int.parse(match[1]!)];
    final content = match[2]!;
    final style = applyLinkAnchorVariant(
      variant,
      body.copyWith(fontSize: _fontSize * variant.tier.scale),
    );
    spans.add(TextSpan(text: content, style: style));
    final trimmed = content.trim();
    final start = text.length + content.indexOf(trimmed);
    glyphs.add(TextRange(start: start, end: start + trimmed.length));
    text.write(content);
    last = match.end;
  }
  final tail = html.substring(last);
  spans.add(TextSpan(text: tail, style: body));
  text.write(tail);
  final painter = TextPainter(
    text: TextSpan(children: spans),
    textDirection: TextDirection.rtl,
    textAlign: width == null ? TextAlign.start : TextAlign.justify,
  )..layout(maxWidth: width ?? double.infinity);
  return (painter: painter, text: text.toString(), glyphs: glyphs);
}

/// הרווח האופקי בין הקצה הימני של תיבת [left] לקצה השמאלי של תיבת [right]
/// (RTL: הימני קודם בטקסט).
double _gap(TextPainter painter, TextRange right, TextRange left) {
  final r = painter.getBoxesForSelection(
    TextSelection(baseOffset: right.start, extentOffset: right.end),
  );
  final l = painter.getBoxesForSelection(
    TextSelection(baseOffset: left.start, extentOffset: left.end),
  );
  final rightEdgeOfLeft = l.map((b) => b.right).reduce((a, b) => a > b ? a : b);
  final leftEdgeOfRight = r.map((b) => b.left).reduce((a, b) => a < b ? a : b);
  return leftEdgeOfRight - rightEdgeOfLeft;
}

/// הרווח לפני חטיבת הציונים (מהמילה שלפניה) ואחריה (עד המילה שאחריה).
({double before, double after}) _gapsAround(
  String html,
  String previousWord,
  String nextWord, {
  double? width,
}) {
  final laid = _layout(html, width: width);
  final prevStart = laid.text.indexOf(previousWord);
  final nextStart = laid.text.indexOf(
    nextWord,
    prevStart + previousWord.length,
  );
  expect(prevStart, greaterThanOrEqualTo(0), reason: laid.text);
  expect(nextStart, greaterThan(prevStart), reason: laid.text);
  final previous = TextRange(
    start: prevStart,
    end: prevStart + previousWord.length,
  );
  final next = TextRange(start: nextStart, end: nextStart + nextWord.length);
  return (
    before: _gap(laid.painter, previous, laid.glyphs.first),
    after: _gap(laid.painter, laid.glyphs.last, next),
  );
}

void _expectCloserToNextWord(
  ({double before, double after}) gaps,
  String label,
) {
  final reason =
      '$label: לפני ${gaps.before.toStringAsFixed(2)}px, '
      'אחרי ${gaps.after.toStringAsFixed(2)}px';
  // קרוב יותר למילה שאחריו...
  expect(gaps.after, lessThan(gaps.before - 0.5), reason: reason);
  // ...אבל לא נצמד אליה: לפחות חמישית em של הספר (בסבב 3 נמדדו 2.6px).
  expect(gaps.after, greaterThanOrEqualTo(_fontSize * 0.18), reason: reason);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    for (final family in const ['FrankRuhlCLM', 'Mekorot']) {
      final loader = FontLoader(family)
        ..addFont(rootBundle.load(AppFonts.fontPaths[family]!));
      await loader.load();
    }
  });

  String inject(String line, List<Link> links) => injectLinkAnchorMarkers(
    rawLine: line,
    anchorLinks: links,
    styleIndexByCommentator: anchorStyleIndexByCommentator(links),
  );

  // כל הקומות, בשני הגופנים (מקורות וכתב מרובע).
  const commentators = [
    'טורי זהב על שולחן ערוך אורח חיים',
    'קצות החושן',
    'באר היטב',
    'חק יעקב',
    'באר הגולה על שולחן ערוך אורח חיים',
  ];

  group('חטיבת הציונים קרובה מעט יותר למילה שאחריה', () {
    for (final title in commentators) {
      test('עוגן בתחילת המילה הבאה — $title', () {
        const line = 'כי אם מלאחריו';
        final html = inject(line, [_link(title, line.indexOf('מלאחריו'), 'ב')]);
        _expectCloserToNextWord(_gapsAround(html, 'אם', 'מלאחריו'), title);
      });

      test('עוגן בסוף המילה הקודמת (לפני הרווח) — $title', () {
        const line = 'כי אם מלאחריו';
        final html = inject(line, [
          _link(title, line.indexOf(' מלאחריו'), 'ב'),
        ]);
        _expectCloserToNextWord(_gapsAround(html, 'אם', 'מלאחריו'), title);
      });
    }

    test('כמה ציונים באותו מקום — הקבוצה קרובה יותר למילה שאחריה', () {
      for (final at in ['המשכים '.length, 'המשכים'.length]) {
        const line = 'המשכים לבית הכנסת';
        final links = [
          _link('מגן אברהם', at, 'א'),
          _link('טורי זהב על שולחן ערוך אורח חיים', at, 'ב'),
          _link('משנה ברורה', at, 'ג'),
        ];
        _expectCloserToNextWord(
          _gapsAround(inject(line, links), 'המשכים', 'לבית'),
          'קבוצה, עוגן $at',
        );
      }
    });

    test('ביישור לשני הצדדים — גם בשורה מתוחה', () {
      const line =
          'והמשכים לבית הכנסת להתפלל כי אם מלאחריו ובלבד שיכוין ליבו לשמים';
      final link = _link('מגן אברהם', line.indexOf('מלאחריו'), 'ב');
      final html = inject('$line $line', [link]);
      // רוחב שבו השורה הראשונה נמתחת.
      final gaps = _gapsAround(html, 'אם', 'מלאחריו', width: 700);
      _expectCloserToNextWord(gaps, 'מיושר');
    });
  });
}
