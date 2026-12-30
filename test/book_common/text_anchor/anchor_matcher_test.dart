import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/anchor_paragraphs.dart';

AnchorQuery _query(String source, String text, {int occurrence = 0}) {
  var at = source.indexOf(text);
  for (var i = 0; i < occurrence; i++) {
    at = source.indexOf(text, at + 1);
  }
  final from = at < 24 ? 0 : at - 24;
  final end = at + text.length;
  final to = end + 24 > source.length ? source.length : end + 24;
  return AnchorQuery(
    before: source.substring(from, at),
    text: text,
    after: source.substring(end, to),
    atStart: at == 0,
    atEnd: end == source.length,
  );
}

({AnchorMatchStatus status, String? text}) _match(
  AnchorQuery query,
  String now, {
  bool fullContext = false,
  int? expectedAt,
}) {
  final letters = AnchorLetters.ofHtml(now);
  final result = matchAnchor(
    letters,
    query,
    fullContext: fullContext,
    expectedAt: expectedAt,
  );
  final m = result.match;
  return (
    status: result.status,
    text: m == null
        ? null
        : now.substring(letters.starts[m.first], letters.ends[m.last - 1]),
  );
}

void main() {
  const line = 'אמר רבא הלכה כך ואמר אביי הלכה כן ורב פפא אמר לא קשיא';

  test('ההקשר בוחר את המופע, גם אחרי שינוי בתחילת השורה', () {
    final query = _query(line, 'הלכה', occurrence: 1);
    final letters = AnchorLetters.ofHtml('הוסיפו כאן מילים $line');
    final match = matchAnchor(letters, query).match!;
    expect(letters.joined.substring(match.last, match.last + 2), 'כן');
  });

  test('מופע שנמחק אינו עובר למופע אחר של המילה', () {
    final query = _query(line, 'הלכה', occurrence: 1);
    expect(
      _match(query, line.replaceFirst('אביי הלכה', 'אביי')).status,
      AnchorMatchStatus.uncertain,
    );
  });

  test('אותיות בתוך מילה ארוכה אינן המילה', () {
    final query = _query('שנו חכמים כל ישראל יש להם', 'כל');
    expect(
      _match(query, 'שנו חכמים כלי ישראל יש להם').status,
      AnchorMatchStatus.notFound,
    );
  });

  test('בחירה של חלק ממילה נמצאת בתוכה', () {
    final query = _query('אלו ואלו דברי אלהים חיים', 'אל');
    expect(_match(query, 'אלו ואלו דברי אלהים חיים'), (
      status: AnchorMatchStatus.found,
      text: 'אל',
    ));
  });

  test('שני מקומות עם אותו הקשר הם ספק, חוץ מהמקום השמור', () {
    const twice = 'א. ב. ג. ד. ה. ו. ז. ח. ט. י. כ. ל.';
    final query = _query('$twice $twice', 'ו', occurrence: 1);
    const now = 'חדש $twice $twice $twice';
    expect(_match(query, now).status, AnchorMatchStatus.uncertain);
    final letters = AnchorLetters.ofHtml('$twice $twice');
    expect(
      matchAnchor(letters, query, expectedAt: 17).status,
      AnchorMatchStatus.found,
    );
  });

  test('בפסקה אחרת נדרש כל ההקשר, חוץ ממה שנקטע בקצה', () {
    final query = _query(line, 'הלכה', occurrence: 1);
    expect(_match(query, line, fullContext: true).text, 'הלכה');
    // הפסקה פוצלה אחרי "כך": ההקשר נקטע בתחילת השורה החדשה.
    expect(
      _match(
        query,
        line.substring(line.indexOf('ואמר')),
        fullContext: true,
      ).text,
      'הלכה',
    );
    expect(
      _match(
        query,
        'אמרו לו $line'.replaceAll('כך', 'כן'),
        fullContext: true,
      ).status,
      AnchorMatchStatus.uncertain,
    );
  });

  test('הקשר קצר מאשר פסקה אחרת רק כשהיא כולה', () {
    final query = _query('אמר רבא', 'אמר');
    expect(_match(query, 'אמר רבא', fullContext: true).text, 'אמר');
    expect(
      _match(query, 'כך אמר רבא הלכה', fullContext: true).status,
      AnchorMatchStatus.uncertain,
    );
    // הקשר ארוך שנקטע כמעט כולו אינו הקשר קצר, גם כשזו כל הפסקה.
    expect(
      _match(
        _query(line, 'הלכה', occurrence: 1),
        'אביי הלכה',
        fullContext: true,
      ).status,
      AnchorMatchStatus.uncertain,
    );
  });

  test('הטקסט שסביב מילה שנערכה עדיין שם', () {
    final query = _query(line, 'הלכה', occurrence: 1);
    AnchorLetters now(String text) => AnchorLetters.ofHtml(text);
    expect(
      anchorSurroundingsIn(
        now(line.replaceFirst('אביי הלכה', 'אביי הילכתא')),
        query,
      ),
      isTrue,
    );
    expect(anchorSurroundingsIn(now('רב פפא אמר לא קשיא'), query), isFalse);
  });

  test('פסקה שזזה נמצאת בכל הספר, ומקום כפול אינו מנחש', () {
    final lines = [
      for (var i = 0; i < 40; i++) 'שורה מספר $i בלי שום דבר מיוחד',
      line,
    ];
    final query = _query(line, 'הלכה', occurrence: 1);
    List<int> places(List<String> lines) => [
      for (final place in AnchorParagraphs(lines).placesOf(query)) place.line,
    ];
    expect(places(lines), [40]);
    final twice = AnchorParagraphs([...lines, 'שורה אחרת', line]);
    expect(places(twice.lines), [40, 42]);
    // מרחק אינו ראיה; השכנות שנשמרו הן הראיה.
    final original = AnchorParagraphs([...lines, 'סוף']).evidence(40, 40);
    int? place(List<String> added) =>
        AnchorParagraphs([...lines, ...added]).placeOf(original);
    expect(place(['סוף', 'שורה אחרת', line, 'חתימה']), 40);
    // עותק צמוד: אי אפשר לדעת מי מהשניים נוסף.
    expect(place([line, 'סוף']), isNull);
  });
}
