import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/biographies/models/author_lineage.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/models/hebrew_years.dart';
import 'package:otzaria/tools/biographies/models/timeline_landmarks.dart';
import 'package:otzaria/tools/biographies/widgets/author_lineage_panel.dart';

Biography _person(
  String id, {
  String? name,
  String era = 'acharonim',
  int? born,
  int? died,
  List<RelatedPerson> teachers = const [],
  List<RelatedPerson> students = const [],
  List<RelatedPerson> family = const [],
}) => Biography(
  id: id,
  name: name ?? id,
  era: era,
  born: born == null ? null : LifeEvent(gregorian: '$born'),
  died: died == null ? null : LifeEvent(gregorian: '$died'),
  teachers: teachers,
  students: students,
  family: family,
);

RelatedPerson _ref(String id, [String? relation]) =>
    RelatedPerson(name: id, ref: id, relation: relation);

void main() {
  group('AuthorLineage', () {
    test('places teachers and father above, students and son below', () {
      final author = _person(
        'author',
        died: 1837,
        teachers: [_ref('rav')],
        students: [_ref('talmid')],
        family: [_ref('av', 'אביו'), _ref('ben', 'בנו'), _ref('ach', 'אחיו')],
      );
      final lineage = AuthorLineage.of(author, [
        author,
        for (final id in ['rav', 'talmid', 'av', 'ben', 'ach'])
          _person(id, died: 1800),
      ]);
      expect(lineage.above.map((p) => p.biography!.id), ['rav', 'av']);
      expect(lineage.below.map((p) => p.biography!.id), ['ben', 'talmid']);
    });

    test('tells study, family and marriage apart', () {
      final author = _person(
        'author',
        died: 1837,
        teachers: [_ref('rav')],
        family: [_ref('choten', 'חותנו'), _ref('av', 'אביו')],
      );
      final lineage = AuthorLineage.of(author, [
        author,
        _person('rav', died: 1800),
        _person('choten', died: 1800),
        _person('av', died: 1800),
      ]);
      expect(lineage.above.map((p) => p.kind), [
        LineageKind.study,
        LineageKind.marriage,
        LineageKind.family,
      ]);
    });

    test('draws a relation that has no entry by its name', () {
      final author = _person(
        'author',
        died: 1837,
        teachers: [
          const RelatedPerson(name: 'שם בלבד'),
          _ref('missing'),
          const RelatedPerson(name: ' '),
        ],
      );
      final lineage = AuthorLineage.of(author, [author]);
      expect(lineage.above.map((p) => p.name), ['שם בלבד', 'missing']);
      expect(lineage.above.map((p) => p.biography), [isNull, isNull]);
    });

    test('lists once a person named with his kinship and without', () {
      final author = _person(
        'author',
        died: 1837,
        teachers: [const RelatedPerson(name: 'אביו רבי משה')],
        family: [const RelatedPerson(name: 'רבי משה', relation: 'אביו')],
      );
      final lineage = AuthorLineage.of(author, [author]);
      expect(lineage.above.map((p) => p.name), ['אביו רבי משה']);
    });

    test('lists a person once', () {
      final author = _person(
        'author',
        died: 1837,
        teachers: [_ref('rav')],
        family: [_ref('rav', 'אביו')],
      );
      final lineage = AuthorLineage.of(author, [
        author,
        _person('rav', died: 1800),
      ]);
      expect(lineage.above, hasLength(1));
    });

    test('draws the teachers and students of a contemporary', () {
      final author = _person(
        'author',
        died: 1953,
        teachers: [_ref('rav')],
        students: [_ref('t')],
        family: [_ref('av', 'אביו')],
      );
      final lineage = AuthorLineage.of(author, [
        author,
        _person('rav', died: 1900),
        _person('t', died: 1990),
        _person('av', died: 1900),
      ]);
      expect(lineage.above.map((p) => p.biography!.id), ['rav', 'av']);
      expect(lineage.below.map((p) => p.biography!.id), ['t']);
    });
  });

  group('HebrewYears', () {
    (int, int, String)? years({String? hebrew, String? gregorian}) {
      final found = HebrewYears.of(
        LifeEvent(hebrew: hebrew, gregorian: gregorian),
      );
      return found == null ? null : (found.first, found.last, found.text);
    }

    test('takes the year of the Hebrew date and not of the Gregorian', () {
      // After Rosh Hashanah: 1837 + 3760 is a year short.
      expect(years(hebrew: 'י"ג בתשרי ה\'תקצ"ח', gregorian: '1837'), (
        5598,
        5598,
        'ה\'תקצ"ח',
      ));
      expect(years(hebrew: 'ז\' בניסן ה\'תק"כ', gregorian: '1760'), (
        5520,
        5520,
        'ה\'תק"כ',
      ));
    });

    test('reads a year in every form of the data', () {
      for (final (date, year, text) in [
        ('כ"ח באייר ב\'תתפ"ד', 2884, 'ב\'תתפ"ד'),
        ('א\' באדר א\' ד\'תתקכ"ד', 4924, 'ד\'תתקכ"ד'),
        ('ט\' באב ה\'נ\'', 5050, 'ה\'נ\''),
        ('א\' באדר תק"ג', 5503, 'תק"ג'),
        ('ז\' באדר ב\' תרצ"ה', 5695, 'תרצ"ה'),
        ('י"א בתמוז ש"ע', 5370, 'ש"ע'),
        ('תתק"ל', 4930, 'תתק"ל'),
        ('ר"ח אב ה׳ת״ש', 5700, 'ה׳ת״ש'),
        ('י\' בתשרי (יום הכיפורים) תש"ע', 5770, 'תש"ע'),
      ]) {
        expect(years(hebrew: date), (year, year, text), reason: date);
      }
    });

    test('keeps what the date says of an uncertain year', () {
      expect(years(hebrew: 'בין ת"ע לת"ף'), (5470, 5480, 'בין ת"ע לת"ף'));
      expect(years(hebrew: 'בין ה\'שנ"ה לה\'שס"א')?.$2, 5361);
      expect(years(hebrew: 'ה\'י\' בערך'), (5010, 5010, 'ה\'י\' בערך'));
      expect(years(hebrew: 'אחרי ש"ן')?.$3, 'אחרי ש"ן');
      expect(years(hebrew: 'בסביבות ה\' אלפים')?.$1, 5000);
    });

    test('gives both years of a Gregorian one, without choosing', () {
      expect(years(gregorian: '1761'), (5521, 5522, 'ה׳תקכ״א או ה׳תקכ״ב'));
      expect(years(gregorian: '1239'), (4999, 5000, 'ד׳תתקצ״ט או ה׳ אלפים'));
      expect(years(gregorian: '-30'), (3731, 3732, 'ג׳תשל״א או ג׳תשל״ב'));
      // A date without a year leaves the Gregorian one.
      expect(years(hebrew: 'כ"ט בתשרי', gregorian: '1761')?.$1, 5521);
    });

    test('has none without a year', () {
      expect(HebrewYears.of(null), isNull);
      expect(years(hebrew: 'ט\' בטבת'), isNull);
      expect(years(gregorian: '1010 בקירוב'), isNull);
    });
  });

  group('AuthorLineagePanel', () {
    Future<void> pump(WidgetTester tester, AuthorLineage lineage) =>
        tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 230,
                    child: AuthorLineagePanel(
                      lineage: lineage,
                      openBiography: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    testWidgets('shows the diagram and the years', (tester) async {
      final rav = _person('rav', name: 'רבו של המחבר', died: 1797);
      final author = _person(
        'author',
        name: 'המחבר',
        born: 1761,
        died: 1837,
        teachers: [_ref('rav')],
      );
      await pump(tester, AuthorLineage.of(author, [author, rav]));
      expect(find.text('רבו של המחבר'), findsOneWidget);
      expect(find.text('קשרים'), findsOneWidget);
      expect(find.text('ציר השנים'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows every student, with no "ועוד"', (tester) async {
      final author = _person(
        'author',
        died: 1837,
        students: [for (var i = 0; i < 8; i++) RelatedPerson(name: 'תלמיד $i')],
      );
      await pump(tester, AuthorLineage.of(author, [author]));
      expect(find.textContaining('תלמיד '), findsNWidgets(8));
      expect(find.textContaining('ועוד'), findsNothing);
    });

    testWidgets('heads a group once: "תלמידיו", and "רבו" for one', (
      tester,
    ) async {
      final author = _person(
        'author',
        died: 1837,
        teachers: [const RelatedPerson(name: 'רב יחיד')],
        students: [
          const RelatedPerson(name: 'תלמיד ראשון'),
          const RelatedPerson(name: 'תלמיד שני'),
        ],
      );
      await pump(tester, AuthorLineage.of(author, [author]));
      expect(find.text('תלמידיו'), findsOneWidget);
      expect(find.text('תלמידו'), findsNothing);
      expect(find.text('רבו'), findsOneWidget);
    });

    testWidgets('shows only the years when there are no relations', (
      tester,
    ) async {
      final author = _person('author', died: 1837);
      await pump(tester, AuthorLineage.of(author, [author]));
      expect(find.text('קשרים'), findsNothing);
      expect(find.text('ציר השנים'), findsOneWidget);
    });

    testWidgets('shows the years as the Hebrew dates have them', (
      tester,
    ) async {
      const author = Biography(
        id: 'author',
        name: 'המחבר',
        era: 'acharonim',
        born: LifeEvent(hebrew: 'א\' בחשוון ה\'תקכ"ב', gregorian: '1761'),
        died: LifeEvent(hebrew: 'י"ג בתשרי ה\'תקצ"ח', gregorian: '1837'),
      );
      await pump(tester, AuthorLineage.of(author, [author]));
      expect(find.text('ה\'תקכ"ב – ה\'תקצ"ח'), findsOneWidget);
    });

    test('has nothing to show without relations and years', () {
      final author = _person('author');
      expect(
        AuthorLineagePanel.hasContent(AuthorLineage.of(author, [author])),
        isFalse,
      );
    });

    testWidgets('opens the entry of a person in the diagram', (tester) async {
      String? opened;
      final author = _person('author', died: 1837, teachers: [_ref('rav')]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AuthorLineagePanel(
                lineage: AuthorLineage.of(author, [
                  author,
                  _person('rav', name: 'הרב', died: 1797),
                ]),
                openBiography: (id) => opened = id,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('הרב'));
      expect(opened, 'rav');
    });
  });

  group('AuthorTimelineStrip', () {
    Future<void> pump(
      WidgetTester tester,
      List<TimelineLandmark> landmarks, {
      int born = 1740,
      int died = 1840,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 230,
                child: AuthorTimelineStrip(
                  id: 'author',
                  name: 'המחבר',
                  born: HebrewYears.of(LifeEvent(gregorian: '$born')),
                  died: HebrewYears.of(LifeEvent(gregorian: '$died')),
                  landmarks: landmarks,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('does not mark the author behind himself', (tester) async {
      await pump(tester, const [
        TimelineLandmark('כינויו', died: 5600, id: 'author'),
        TimelineLandmark('הקודם', died: 5450, id: 'other'),
      ]);
      expect(find.text('הקודם'), findsOneWidget);
      expect(find.textContaining('כינויו'), findsNothing);
    });

    testWidgets('keeps the row of the author to himself', (tester) async {
      // The middle of the author's life, 5550, is that of the sage as well.
      await pump(tester, const [TimelineLandmark('בן דורו', died: 5585)]);
      final author = tester.getTopLeft(find.text('המחבר')).dy;
      final other = tester.getTopLeft(find.text('בן דורו')).dy;
      expect((author - other).abs(), greaterThanOrEqualTo(18));
    });

    testWidgets('leaves out the lesser names where there is no room', (
      tester,
    ) async {
      await pump(tester, [
        for (var i = 0; i < 20; i++)
          TimelineLandmark('חכם מספר $i', died: 5450),
      ]);
      expect(find.textContaining('חכם מספר 0'), findsOneWidget);
      expect(find.textContaining('חכם מספר 19'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows only the sages near his time', (tester) async {
      await pump(tester, const [TimelineLandmark('רחוק', died: 4700)]);
      expect(find.text('רחוק'), findsNothing);
    });
  });

  test('every landmark is listed once', () {
    final names = kTimelineLandmarks.map((mark) => mark.name).toList();
    final ids = kTimelineLandmarks.map((mark) => mark.id).nonNulls.toList();
    expect(names.toSet(), hasLength(names.length));
    expect(ids.toSet(), hasLength(ids.length));
  });
}
