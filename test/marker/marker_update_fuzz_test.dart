import 'dart:math';

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/marker/services/marker_relocate.dart';

import 'marker_test_helpers.dart';

/// שורות בסגנון ספרי הספרייה, עם מילים וצירופים שחוזרים בין שורות.
const _seed = [
  'בְּרֵאשִׁית בָּרָא אֱלֹהִים אֵת הַשָּׁמַיִם וְאֵת הָאָרֶץ',
  'וְהָאָרֶץ הָיְתָה תֹהוּ וָבֹהוּ וְחֹשֶׁךְ עַל פְּנֵי תְהוֹם',
  'וַיֹּאמֶר אֱלֹהִים יְהִי אוֹר וַיְהִי אוֹר',
  'אמר רבי יוחנן משום רבי שמעון בן יוחי הלכה כמותו',
  'אמר רבי יוחנן משום רבי שמעון בן יוחי אין עושין כן',
  'תנו רבנן שלשה דברים נאמרו בצדיקים ושלשה ברשעים',
  'אמר רבא הלכה כך ואמר רבא מותר ואמר אביי אסור',
  'וַיַּרְא אֱלֹהִים אֶת הָאוֹר כִּי טוֹב וַיַּבְדֵּל אֱלֹהִים',
  'רבי מאיר אומר כל המקיים את התורה מעוני סופו לקיימה מעושר',
  'והלכה כרבי יהודה בזה ובזה ולא כרבי מאיר',
];

/// מילים לשורות מילוי, כולל מילים שבשורות למעלה, כדי שיהיו מועמדים מטעים.
const _vocabulary = [
  'אמר',
  'רבי',
  'רבא',
  'אביי',
  'הלכה',
  'כך',
  'מותר',
  'אסור',
  'אֱלֹהִים',
  'אוֹר',
  'טוֹב',
  'יוחנן',
  'שמעון',
  'משום',
  'תנו',
  'רבנן',
  'דברים',
  'ואמר',
  'כל',
  'זה',
  'ולא',
  'בזה',
  'מאיר',
  'יהודה',
  'התורה',
  'וְהָאָרֶץ',
];

/// שינויים שעדכון ספרייה עושה: [nikud] — תיקון ניקוד בתוך שורה.
enum _Edit {
  wordBefore,
  wordAfter,
  lineAbove,
  lineDeleted,
  nikud,
  textDeleted,
  splitLine,
}

/// הטקסט שמראה המקטע בשורות [lines], לפי המקום שלו.
String _shown(MarkerSegment segment, List<String> lines) {
  final graphemes = lines[segment.sectionIndex].characters.toList();
  if (segment.end > graphemes.length) return '';
  return graphemes.sublist(segment.start, segment.end).join();
}

String _letters(String text) => AnchorLetters.ofText(text).keys.join(',');

void main() {
  test('a book update never moves a mark to other words', () {
    final random = Random(3036);
    var marks = 0;
    var moved = 0;
    var stayed = 0;
    var needsRepair = 0;
    var secondRight = 0;
    var cameHome = 0;
    var backHome = 0;
    final silent = <String>[];
    final tried = <_Edit, int>{};
    final found = <_Edit, int>{};
    for (var round = 0; round < 2000; round++) {
      // ספר שבו כל פסקה שונה, כמו בספרייה, ובו צירופים שחוזרים בין פסקאות.
      final book = [
        ..._seed,
        for (var i = 0; i < 20; i++)
          [
            for (var w = 0; w < 6 + random.nextInt(6); w++)
              _vocabulary[random.nextInt(_vocabulary.length)],
          ].join(' '),
      ]..shuffle(random);
      // מילה אחת עד שלוש מאחת השורות, במופע מסוים שלה.
      final line = random.nextInt(book.length);
      final words = book[line].split(' ');
      final first = random.nextInt(words.length);
      final count = min(1 + random.nextInt(3), words.length - first);
      final phrase = words.sublist(first, first + count).join(' ');
      final before = words.sublist(0, first).join(' ');
      final at = before.isEmpty ? 0 : before.length + 1;
      // המופע של הצירוף שמתחיל במקום שנבחר, כפי שהעוגן סופר אותו.
      final start = book[line].substring(0, at).characters.length;
      var occurrence = 0;
      var segment = segmentFor(line, book[line], phrase);
      while (segment.start < start) {
        segment = segmentFor(
          line,
          book[line],
          phrase,
          occurrence: ++occurrence,
        );
      }
      expect(_shown(segment, book), phrase);
      expect(segment.start, start);

      // אחרי העדכון: איפה הטקסט המסומן נמצא באמת, או null כשנמחק.
      final edit = _Edit.values[random.nextInt(_Edit.values.length)];
      final now = [...book];
      int? truthLine = line;
      final alternatives = <({int line, int start})>[];
      var truthStart = book[line].substring(0, at).characters.length;
      switch (edit) {
        case _Edit.wordBefore:
          now[line] =
              '${book[line].substring(0, at)}עוד ${book[line].substring(at)}';
          truthStart += 'עוד '.length;
        case _Edit.wordAfter:
          now[line] = '${book[line]} וכו';
        case _Edit.lineAbove:
          now.insert(line, 'שורה חדשה שנוספה בעדכון');
          truthLine = line + 1;
        case _Edit.lineDeleted:
          if (line == 0) continue;
          now.removeAt(line - 1);
          truthLine = line - 1;
        case _Edit.nikud:
          // ניקוד שנוסף לאות הראשונה של הסימון אינו משנה את מקומו.
          final g = book[line].characters.toList();
          g[truthStart] = '${g[truthStart]}\u05B8';
          now[line] = g.join();
        case _Edit.textDeleted:
          now[line] =
              '${book[line].substring(0, at)}${book[line].substring(at + phrase.length)}';
          truthLine = null;
          // "כל כל" שאחד מהם נמחק: הטקסט אינו מגלה איזה מהם נמחק, ולכן הסימון על
          // המופע הצמוד שנשאר הוא תשובה נכונה.
          final nowGraphemes = now[line].characters.toList();
          final length = phrase.characters.length;
          for (var p = 0; p + length <= nowGraphemes.length; p++) {
            if (nowGraphemes.sublist(p, p + length).join() != phrase) continue;
            final gapAfter = p - truthStart;
            final gapBefore = truthStart - (p + length);
            final between = gapAfter >= 0
                ? nowGraphemes.sublist(truthStart, p).join()
                : gapBefore >= 0
                ? nowGraphemes.sublist(p + length, truthStart).join()
                : null;
            if (between != null && between.trim().isEmpty) {
              alternatives.add((line: line, start: p));
            }
          }
        case _Edit.splitLine:
          // השורה נחתכת לפני הסימון, והחלק השני יורד לשורה חדשה.
          if (first == 0) continue;
          now
            ..[line] = book[line].substring(0, at).trimRight()
            ..insert(line + 1, book[line].substring(at));
          truthLine = line + 1;
          truthStart = 0;
      }
      marks++;
      tried[edit] = (tried[edit] ?? 0) + 1;

      final next = relocateMarkerSegments([segment], MarkerParagraphs(now));
      final result = (next ?? [segment]).single;
      // הציור באותו טקסט: מה שהקורא היה צובע עכשיו.
      final painted = locateMarkerSegment(result, now[result.sectionIndex]);
      if (result.status != MarkerAnchorStatus.active || !painted.found) {
        needsRepair++;
        continue;
      }
      final shownNow = _shown(result, now);
      final paintedText = now[result.sectionIndex].characters
          .toList()
          .sublist(painted.range!.start.grapheme, painted.range!.end.grapheme)
          .join();
      final place = (line: result.sectionIndex, start: result.start);
      final right =
          ((truthLine != null &&
                  place == (line: truthLine, start: truthStart)) ||
              alternatives.contains(place)) &&
          painted.range!.start.grapheme == result.start &&
          _letters(shownNow) == _letters(phrase) &&
          _letters(paintedText) == _letters(phrase);
      if (!right) {
        silent.add(
          '$edit "$phrase" line $line→${result.sectionIndex} '
          '(truth $truthLine:$truthStart) shown "$shownNow"',
        );
      } else {
        found[edit] = (found[edit] ?? 0) + 1;
        if (result.sectionIndex != line || result.start != segment.start) {
          moved++;
        } else {
          stayed++;
        }
        // עדכון שני: מהמקום שנשמר כ"הוזז", ובשורה שנוספה וירדה — חזרה הביתה.
        final again = edit == _Edit.lineAbove
            ? ([...now]..removeAt(line))
            : ['שורה בראש הספר', ...now];
        final expected = edit == _Edit.lineAbove
            ? (line: line, start: truthStart)
            : (line: place.line + 1, start: place.start);
        final second =
            (relocateMarkerSegments([result], MarkerParagraphs(again)) ??
                    [result])
                .single;
        final secondPlace = (line: second.sectionIndex, start: second.start);
        if (second.status == MarkerAnchorStatus.active &&
            secondPlace != expected) {
          silent.add('second update after $edit "$phrase": $secondPlace');
        } else if (secondPlace == expected) {
          secondRight++;
          if (edit == _Edit.lineAbove) {
            backHome++;
            if (second.moved == null) cameHome++;
          }
        }
        // המקור לא השתנה בשום עדכון.
        expect(second.originalRange.toJson(), segment.range.toJson());
      }
    }
    // הסיכום מודפס לתיעוד ההרצה.
    printOnFailure(
      'marks $marks moved $moved stayed $stayed '
      'needsRepair $needsRepair silent ${silent.length} '
      'second $secondRight home $cameHome found $found of $tried',
    );
    expect(silent, isEmpty, reason: silent.take(10).join('\n'));
    // הבדיקה בודקת משהו: רוב הסימונים נמצאים, וחלק מהם זזים.
    expect(moved, greaterThan(marks ~/ 4));
    expect(stayed + moved, greaterThan(marks ~/ 2));
    // שינויים שאינם נוגעים בטקסט המסומן או בהקשרו הקרוב: כמעט תמיד נמצאים.
    for (final edit in [_Edit.wordAfter, _Edit.nikud, _Edit.lineAbove]) {
      expect(
        found[edit]!,
        greaterThan(tried[edit]! * 9 ~/ 10),
        reason: '$edit: ${found[edit]} of ${tried[edit]}',
      );
    }
    // עדכון שני מהמקום שזז: נמצא כמעט תמיד, וחזרה למקור מוחקת את ההזזה.
    expect(secondRight, greaterThan((stayed + moved) * 9 ~/ 10));
    expect(backHome, greaterThan(found[_Edit.lineAbove]! * 9 ~/ 10));
    expect(cameHome, backHome);
  });
}
