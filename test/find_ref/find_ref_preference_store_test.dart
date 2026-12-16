import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';

import '../helpers/memory_settings_cache.dart';

const FindRefPreferenceBook _choshen = (key: 'o|4', title: 'חושן משפט');
const FindRefPreferenceBook _orach = (key: 'o|1', title: 'אורח חיים');
const FindRefPreferenceBook _eruvin = (key: 'o|20', title: 'עירובין');
const FindRefPreferenceBook _rashba = (key: 'o|21', title: 'רשב"א על עירובין');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() async {
    await FindRefPreferenceStore.setEnabled(true);
    FindRefPreferenceStore.clear();
  });

  group('FindRefPreferences', () {
    test('כל פתיחה מדעיכה את כל הניקודים ומוסיפה 1 לספר שנפתח', () {
      var p = FindRefPreferences.empty.recordOpen(_choshen);
      expect(p.directScore('o|4', 'חושן משפט'), 1);

      p = p.recordOpen(_orach);
      expect(p.directScore('o|4', 'חושן משפט'), closeTo(0.95, 1e-9));
      expect(p.directScore('o|1', 'אורח חיים'), 1);

      p = p.recordOpen(_choshen);
      expect(p.directScore('o|4', 'חושן משפט'), closeTo(1.9025, 1e-9));
      expect(p.directScore('o|1', 'אורח חיים'), closeTo(0.95, 1e-9));
    });

    test('הזיקה היא 0 עד הסף, ומעליו הניקוד עצמו', () {
      var p = FindRefPreferences.empty
          .recordOpen(_choshen)
          .recordOpen(_choshen);
      // 1.95 — שתי פתיחות עדיין מתחת לסף.
      expect(p.affinity(key: 'o|4', title: 'חושן משפט'), 0);

      p = p.recordOpen(_choshen);
      expect(
        p.affinity(key: 'o|4', title: 'חושן משפט'),
        closeTo(2.8525, 1e-9),
      );
    });

    test('ספר בסיס צובר ניקוד מפתיחתו ומפתיחת מפרשיו', () {
      var p = FindRefPreferences.empty;
      for (var i = 0; i < 2; i++) {
        p = p.recordOpen(_eruvin).recordOpen(_rashba, baseBooks: [_eruvin]);
      }
      // 1 → 1.95 → 2.8525 → 3.709875
      expect(p.baseScore('o|20', 'עירובין'), closeTo(3.709875, 1e-9));
      // מפרש אחר על אותו ספר בסיס, שלא נפתח מעולם, יורש את הזיקה.
      expect(
        p.affinity(
          key: 'o|11',
          title: 'ריטב"א על עירובין',
          baseBooks: [_eruvin],
        ),
        closeTo(3.709875, 1e-9),
      );
      expect(
        p.affinity(
          key: 'o|10',
          title: 'ריטב"א על ברכות',
          baseBooks: const [(key: 'o|30', title: 'ברכות')],
        ),
        0,
      );
    });

    test('ספר נלווה מקבל אותו ניקוד ישיר באותה פתיחה', () {
      var p = FindRefPreferences.empty;
      for (var i = 0; i < 3; i++) {
        p = p.recordOpen(_rashba, baseBooks: [_eruvin], companions: [_eruvin]);
      }

      expect(p.directScore('o|21', 'רשב"א על עירובין'), closeTo(2.8525, 1e-9));
      expect(p.directScore('o|20', 'עירובין'), closeTo(2.8525, 1e-9));
      // ספר שהוא גם נלווה וגם בסיס נספר פעם אחת בלבד במפת הבסיס.
      expect(p.baseScore('o|20', 'עירובין'), closeTo(2.8525, 1e-9));
    });

    test('כותרת אחרת לאותו מזהה אינה יורשת את הניקוד', () {
      var p = FindRefPreferences.empty;
      for (var i = 0; i < 5; i++) {
        p = p.recordOpen(_choshen);
      }
      expect(p.directScore('o|4', 'ספר אחר'), 0);
      expect(p.affinity(key: 'o|4', title: 'ספר אחר'), 0);

      p = p.recordOpen((key: 'o|4', title: 'ספר אחר'));
      expect(p.directScore('o|4', 'ספר אחר'), 1);
    });

    test('רשומה שדעכה מתחת לסף הזניח נמחקת', () {
      var p = FindRefPreferences.empty.recordOpen(_choshen);
      for (var i = 0; i < 80; i++) {
        p = p.recordOpen(_orach);
      }
      expect(p.books.containsKey('o|4'), isFalse);
      expect(p.bases.containsKey('o|4'), isFalse);
      expect(p.books.containsKey('o|1'), isTrue);
    });

    test('כל מפה חסומה בגודלה, והנמוכים מושלכים', () {
      var p = FindRefPreferences(
        books: {
          for (var i = 0; i < FindRefPreferences.maxEntries; i++)
            'o|${1000 + i}': (score: 10.0 + i, title: 't$i'),
        },
      );
      p = p.recordOpen(_choshen);

      expect(p.books, hasLength(FindRefPreferences.maxEntries));
      // הרשומה החדשה (1) היא הנמוכה ביותר, והיא זו שנשרה.
      expect(p.books.containsKey('o|4'), isFalse);
      expect(p.books.containsKey('o|1000'), isTrue);
    });

    test('המפתח נפרד לכל מקור, ול-PDF מהדיסק הוא הנתיב', () {
      String? key(
        BookSource source,
        int? id, {
        bool pdf = false,
        String path = '',
      }) => FindRefPreferences.bookKey(
        source: source,
        bookId: id,
        isPdf: pdf,
        filePath: path,
      );

      expect(key(BookSource.official, 7), 'o|7');
      expect(key(BookSource.user, 7), 'u|7');
      expect(key(BookSource.attached('lib'), 7), 'd:lib|7');
      expect(key(BookSource.official, 7, pdf: true), 'o|7|pdf');
      expect(
        key(BookSource.official, -1, pdf: true, path: 'a/b.pdf'),
        'f|a/b.pdf',
      );
      expect(key(BookSource.official, -1), isNull);
      expect(key(BookSource.official, null), isNull);
      expect(FindRefPreferences.officialBaseKey(7), 'o|7');
    });

    test('הקידוד ל-JSON והפענוח משחזרים את אותן העדפות', () {
      final p = FindRefPreferences.empty
          .recordOpen(_eruvin)
          .recordOpen(_rashba, baseBooks: [_eruvin]);
      final restored = FindRefPreferences.fromJson(
        jsonDecode(jsonEncode(p.toJson())),
      );

      expect(restored.books, p.books);
      expect(restored.bases, p.bases);
    });

    test('ניקוד שמור מעל המקסימום הטבעי נחתך אליו', () {
      final p = FindRefPreferences.fromJson({
        'books': {
          'o|1': [1e9, 'ערוך ידנית'],
          'o|2': [7.5, 'רגיל'],
        },
        'bases': {
          'o|1': [500, 'ערוך ידנית'],
        },
      });

      expect(FindRefPreferences.maxScore, closeTo(20, 1e-9));
      expect(p.directScore('o|1', 'ערוך ידנית'), FindRefPreferences.maxScore);
      expect(p.baseScore('o|1', 'ערוך ידנית'), FindRefPreferences.maxScore);
      expect(p.directScore('o|2', 'רגיל'), 7.5);

      // פתיחות רצופות אינן עוברות את המקסימום, ולכן שום ערך תקין אינו נחתך.
      var natural = FindRefPreferences.empty;
      for (var i = 0; i < 500; i++) {
        natural = natural.recordOpen(_choshen);
      }
      expect(
        natural.directScore('o|4', 'חושן משפט'),
        lessThanOrEqualTo(FindRefPreferences.maxScore),
      );
    });

    test('זיקה לפי שם: רוב המילים המובחנות, מעל הסף ומתחת לכל זיקה ישירה', () {
      FindRefPreferences learned(String title, double score) =>
          FindRefPreferences(books: {'o|9': (score: score, title: title)});
      double proximity(FindRefPreferences p, String title) =>
          FindRefTitleProximity.of(p).affinity(normalizeForFindRefMatch(title));

      final berurah = learned('משנה ברורה', 12);
      final close = proximity(berurah, 'שער הציון על משנה ברורה');
      expect(close, greaterThan(0));
      expect(close, lessThan(1));
      expect(proximity(berurah, 'משנה למלך'), 0);
      // בסיס משותף בלבד אינו קרבה, גם כשהוא רוב המילים.
      expect(
        proximity(
          learned('רידב"ז על תלמוד ירושלמי ברכות', 20),
          'פני משה על תלמוד ירושלמי ברכות',
        ),
        0,
      );
      expect(
        proximity(
          learned('כסף משנה על משנה תורה, הלכות ברכות', 20),
          'כסף משנה על משנה תורה, הלכות תפילה',
        ),
        greaterThan(0),
      );
      // שם זהה במקור אחר הוא ספר אחר.
      expect(proximity(berurah, 'משנה ברורה'), 0);
      // מתחת לסף: 0.5 × 3.5 < 2.
      expect(
        proximity(learned('משנה ברורה', 3.5), 'שער הציון על משנה ברורה'),
        0,
      );

      final responsa = learned('שו"ת חתם סופר', 20);
      expect(proximity(responsa, 'שו"ת אגרות משה'), 0);
      expect(proximity(responsa, 'חידושי חתם סופר על התורה'), greaterThan(0));
      // מילים כלליות, אותיות בודדות ומספרים אינם נספרים.
      expect(
        FindRefTitleProximity.distinctiveTokens(
          normalizeForFindRefMatch('חידושי הגהות על ספר א שו"ת 12 ברכות'),
        ),
        {'ברכות'},
      );
      expect(
        FindRefTitleProximity.of(learned('חידושי הגהות על ברכות', 20)).isEmpty,
        isTrue,
      );
      expect(
        identical(
          FindRefTitleProximity.of(berurah),
          FindRefTitleProximity.of(berurah),
        ),
        isTrue,
      );
    });

    test('רשומות פגומות בתוך JSON תקין מדולגות', () {
      final p = FindRefPreferences.fromJson({
        'books': {
          'o|1': [3.0, 'תקין'],
          'o|2': 'לא רשימה',
          'o|3': [1.0],
          'o|4': ['x', 'כותרת'],
          'o|5': [2.0, 7],
          'o|6': [-1.0, 'שלילי'],
          'o|7': [double.infinity, 'אינסוף'],
          '': [2.0, 'מפתח ריק'],
        },
        'bases': 'לא מפה',
      });

      expect(p.books.keys, ['o|1']);
      expect(p.bases, isEmpty);
      expect(FindRefPreferences.fromJson(const [1, 2]).isEmpty, isTrue);
      expect(FindRefPreferences.fromJson(null).isEmpty, isTrue);
    });
  });

  group('משקל לפי שאילתות שונות', () {
    const a = 11, b = 22;

    test('חזרה על שאילתה מוסיפה פחות משאילתה חדשה', () {
      var p = FindRefPreferences.empty.recordOpen(_choshen, queryHash: a);
      p = p.recordOpen(_choshen, queryHash: a);
      expect(
        p.directScore('o|4', 'חושן משפט'),
        closeTo(0.95 + FindRefPreferences.repeatQueryIncrement, 1e-9),
      );
      p = p.recordOpen(_choshen, queryHash: b);
      expect(p.queries[_choshen], [a, b]);
      expect(
        p.directScore('o|4', 'חושן משפט'),
        closeTo((0.95 + 0.25) * 0.95 + 1, 1e-9),
      );
    });

    test('5 שאילתות שונות גוברות על 5 חזרות של אותה שאילתה', () {
      var p = FindRefPreferences.empty;
      for (var i = 0; i < 5; i++) {
        p = p.recordOpen(_choshen, queryHash: 100 + i);
        p = p.recordOpen(_orach, queryHash: a);
      }
      expect(
        p.directScore('o|4', 'חושן משפט'),
        greaterThan(p.directScore('o|1', 'אורח חיים')),
      );
    });

    test('בלי שאילתה כל פתיחה מוסיפה 1, כמו קודם', () {
      var p = FindRefPreferences.empty.recordOpen(_choshen, queryHash: a);
      p = p.recordOpen(_choshen).recordOpen(_choshen);
      expect(
        p.directScore('o|4', 'חושן משפט'),
        closeTo(0.9025 + 0.95 + 1, 1e-9),
      );
    });

    test('נזכרות רק השאילתות האחרונות, והוותיקה ביותר נשכחת', () {
      var p = FindRefPreferences.empty;
      for (var i = 0; i <= FindRefPreferences.maxQueriesPerBook; i++) {
        p = p.recordOpen(_choshen, queryHash: i);
      }
      expect(
        p.queries[_choshen],
        hasLength(FindRefPreferences.maxQueriesPerBook),
      );
      expect(p.queries[_choshen], isNot(contains(0)));
      final before = p.directScore('o|4', 'חושן משפט');
      p = p.recordOpen(_choshen, queryHash: 0);
      expect(
        p.directScore('o|4', 'חושן משפט'),
        closeTo(before * 0.95 + 1, 1e-9),
      );
    });

    test('גם ספר הבסיס צובר לפי שאילתות שונות', () {
      var p = FindRefPreferences.empty;
      p = p.recordOpen(_rashba, baseBooks: [_eruvin], queryHash: a);
      p = p.recordOpen(_rashba, baseBooks: [_eruvin], queryHash: a);
      expect(p.baseScore('o|20', 'עירובין'), closeTo(0.95 + 0.25, 1e-9));
    });

    test('כותרת אחרת לאותו מזהה מתחילה בלי היסטוריית שאילתות', () {
      var p = FindRefPreferences.empty.recordOpen(_choshen, queryHash: a);
      p = p.recordOpen((key: 'o|4', title: 'ספר אחר'), queryHash: b);
      expect(p.queries, {
        (key: 'o|4', title: 'ספר אחר'): [b],
      });
      p = p.recordOpen((key: 'o|4', title: 'ספר אחר'), queryHash: a);
      expect(p.directScore('o|4', 'ספר אחר'), closeTo(0.95 + 1, 1e-9));
    });

    test('כותרת בסיס אחרת לאותו מזהה אינה מקבלת היסטוריה של ספר אחר', () {
      const replacement = (key: 'o|4', title: 'ספר אחר');
      final opened = FindRefPreferences.empty
          .recordOpen(_choshen, queryHash: a)
          .recordOpen(_rashba, baseBooks: [replacement], queryHash: b);
      final restored = FindRefPreferences.fromJson(
        opened.toJson(),
      ).withQueriesFromJson(opened.queriesToJson());
      final again = restored.recordOpen(_choshen, queryHash: b);

      expect(
        again.directScore('o|4', 'חושן משפט'),
        closeTo(0.95 * 0.95 + 1, 1e-9),
      );
      expect(again.baseScore('o|4', 'חושן משפט'), 1);
      expect(again.queries[_choshen], [a, b]);
      expect(again.queries, isNot(contains(replacement)));
    });

    test('פתיחה ראשונה של ספר שכבר נלמד כבסיס מכבדת חזרת שאילתה', () {
      final p = FindRefPreferences.empty
          .recordOpen(_rashba, baseBooks: [_eruvin], queryHash: a)
          .recordOpen(_eruvin, queryHash: a);
      expect(p.directScore(_eruvin.key, _eruvin.title), 0.25);
      expect(
        p.baseScore(_eruvin.key, _eruvin.title),
        closeTo(0.95 + 0.25, 1e-9),
      );
    });

    test('גיבוב השאילתה יציב (FNV-1a) ותלוי בטקסט', () {
      expect(FindRefPreferences.queryHash(''), 0x811C9DC5);
      expect(FindRefPreferences.queryHash('a'), 0xE40C292C);
      expect(
        FindRefPreferences.queryHash('שוע סימן ל'),
        isNot(FindRefPreferences.queryHash('שוע סימן לא')),
      );
    });

    test('היסטוריה נשמרת בנפרד, ופגומה או של ספר שנמחק מדולגת', () {
      final p = FindRefPreferences.empty
          .recordOpen(_choshen, queryHash: a)
          .recordOpen(_orach, queryHash: b);
      final restored = FindRefPreferences.fromJson(
        jsonDecode(jsonEncode(p.toJson())),
      ).withQueriesFromJson(jsonDecode(jsonEncode(p.queriesToJson())));
      expect(restored.queries, p.queries);
      expect(jsonEncode(p.toJson()), isNot(contains('$a')));

      final partial = restored.withQueriesFromJson([
        [
          'o|4',
          _choshen.title,
          [a, 'x', -1, 1 << 40],
        ],
        [
          'o|4',
          'כותרת שגויה',
          [a],
        ],
        [
          'o|999',
          'ספר שהוסר',
          [a],
        ],
        ['o|1', _orach.title, 'לא רשימה'],
      ]);
      expect(partial.queries, {
        _choshen: [a],
      });
    });
  });

  group('FindRefPreferenceStore', () {
    test(
      'ערך ישן בלי היסטוריית שאילתות נטען, והפתיחה הבאה נספרת כחדשה',
      () async {
        await Settings.setValue<String>(
          FindRefPreferenceStore.scoresKey,
          '{"v":1,"books":{"o|4":[3.0,"חושן משפט"]},'
          '"bases":{"o|4":[3.0,"חושן משפט"]}}',
        );
        expect(
          FindRefPreferenceStore.load().directScore('o|4', 'חושן משפט'),
          3,
        );

        await FindRefPreferenceStore.recordOpen(_choshen, queryHash: 7);
        final p = FindRefPreferenceStore.load();
        expect(p.directScore('o|4', 'חושן משפט'), closeTo(3 * 0.95 + 1, 1e-9));
        // ערך הניקוד נשאר בפורמט שגרסה ישנה קוראת.
        final scores = jsonDecode(
          Settings.getValue<String>(FindRefPreferenceStore.scoresKey)!,
        ) as Map;
        expect(scores['books'], {
          'o|4': [closeTo(3 * 0.95 + 1, 1e-9), 'חושן משפט'],
        });
      },
    );

    test('השאילתה נשמרת כגיבוב בלבד, וחזרה עליה נספרת כחזרה', () async {
      const query = 'שו ע סימן ל';
      final hash = FindRefPreferences.queryHash(query);
      await FindRefPreferenceStore.recordOpen(_choshen, queryHash: hash);
      await FindRefPreferenceStore.recordOpen(_choshen, queryHash: hash);

      final raw = Settings.getValue<String>(FindRefPreferenceStore.queriesKey)!;
      expect(raw, isNot(contains(query)));
      expect(jsonDecode(raw), [
        [
          'o|4',
          _choshen.title,
          [hash],
        ],
      ]);
      expect(
        FindRefPreferenceStore.load().directScore('o|4', 'חושן משפט'),
        closeTo(0.95 + 0.25, 1e-9),
      );
    });

    test('היסטוריית שאילתות פגומה אינה מונעת רישום', () async {
      await Settings.setValue<String>(FindRefPreferenceStore.queriesKey, '{x');
      FindRefPreferenceStore.recordOpen(_choshen, queryHash: 7);
      expect(FindRefPreferenceStore.load().books.keys, ['o|4']);
    });

    test('clear מוחק גם את היסטוריית השאילתות', () async {
      await FindRefPreferenceStore.recordOpen(_choshen, queryHash: 7);
      FindRefPreferenceStore.clear();
      expect(Settings.getValue<String>(FindRefPreferenceStore.queriesKey), '');
    });

    test('אותו ערך שמור מחזיר אותו מופע (בלי פענוח חוזר בכל הקלדה)', () {
      FindRefPreferenceStore.recordOpen(_choshen);
      final first = FindRefPreferenceStore.load();
      expect(identical(FindRefPreferenceStore.load(), first), isTrue);
      expect(first.books.clear, throwsUnsupportedError);
      expect(first.bases.clear, throwsUnsupportedError);
      FindRefPreferenceStore.recordOpen(_choshen);
      expect(identical(FindRefPreferenceStore.load(), first), isFalse);
    });

    test('ברירת המחדל פעילה, ובלי פתיחות אין מה לדרג', () async {
      // ה-setUp הדליק את המתג במפורש; מאתחלים הגדרות ריקות כדי לבדוק את ברירת
      // המחדל עצמה.
      await Settings.init(cacheProvider: MemorySettingsCache());
      expect(FindRefPreferenceStore.isEnabled, isTrue);
      expect(FindRefPreferenceStore.snapshot(), isNull);
      expect(FindRefPreferenceStore.load().isEmpty, isTrue);
    });

    test('פתיחות נשמרות ונקראות חזרה', () {
      FindRefPreferenceStore.recordOpen(_eruvin);
      FindRefPreferenceStore.recordOpen(_rashba, baseBooks: [_eruvin]);

      final p = FindRefPreferenceStore.snapshot()!;
      expect(p.directScore('o|21', 'רשב"א על עירובין'), 1);
      expect(p.directScore('o|20', 'עירובין'), closeTo(0.95, 1e-9));
      expect(p.baseScore('o|20', 'עירובין'), closeTo(1.95, 1e-9));
    });

    test('ערך פגום בהגדרות מחזיר העדפות ריקות ואינו זורק', () async {
      for (final raw in ['{not json', '[]', '42', '{"books": 5}', 'null']) {
        await Settings.setValue<String>(FindRefPreferenceStore.scoresKey, raw);
        expect(FindRefPreferenceStore.load().isEmpty, isTrue, reason: raw);
        expect(FindRefPreferenceStore.snapshot(), isNull, reason: raw);
      }
      // גם אחרי ערך פגום הרישום הבא נשמר כרגיל.
      FindRefPreferenceStore.recordOpen(_choshen);
      expect(FindRefPreferenceStore.load().books.keys, ['o|4']);
    });

    test('כשהמתג כבוי לא מדרגים וגם לא רושמים', () async {
      FindRefPreferenceStore.recordOpen(_choshen);
      await FindRefPreferenceStore.setEnabled(false);

      expect(FindRefPreferenceStore.isEnabled, isFalse);
      expect(FindRefPreferenceStore.snapshot(), isNull);

      FindRefPreferenceStore.recordOpen(_choshen);
      FindRefPreferenceStore.recordOpen(_orach);
      expect(FindRefPreferenceStore.load().books.keys, ['o|4']);
      expect(FindRefPreferenceStore.load().directScore('o|4', 'חושן משפט'), 1);

      // ההעדפות שנצברו נשמרות, וחוזרות בהדלקה.
      await FindRefPreferenceStore.setEnabled(true);
      expect(FindRefPreferenceStore.snapshot(), isNotNull);
    });

    test('clear מוחק הכול', () {
      FindRefPreferenceStore.recordOpen(_rashba, baseBooks: [_eruvin]);
      FindRefPreferenceStore.clear();

      expect(FindRefPreferenceStore.load().isEmpty, isTrue);
      expect(FindRefPreferenceStore.snapshot(), isNull);
    });

    test('revision מתקדם ברישום פתיחה, במחיקה ובשינוי המתג', () async {
      final start = FindRefPreferenceStore.revision;
      FindRefPreferenceStore.recordOpen(_choshen);
      expect(FindRefPreferenceStore.revision, start + 1);

      FindRefPreferenceStore.clear();
      expect(FindRefPreferenceStore.revision, start + 2);

      await FindRefPreferenceStore.setEnabled(false);
      expect(FindRefPreferenceStore.revision, start + 3);
    });
  });

  group('FindRefTitleProximity', () {
    const letters = 'אבגדהוזחטיכלמנסעפצקרשת';
    String title(int i) {
      final suffix = letters[i % 22] + letters[i ~/ 22];
      return 'ש$suffix ק$suffix';
    }

    test('מעל התקרה נבדקים רק הספרים בעלי הניקוד הגבוה', () {
      final proximity = FindRefTitleProximity.of(
        FindRefPreferences(
          books: {
            for (var i = 0; i < 40; i++)
              'o|$i': (score: 4.0 + i * 0.1, title: title(i)),
          },
        ),
      );

      expect(proximity.affinity('${title(0)} נוסף'), 0);
      expect(proximity.affinity('${title(39)} נוסף'), greaterThan(0));
    });

    test('תוצאה שמורה זהה לחישוב הראשון', () {
      final preferences = FindRefPreferences(
        books: {'o|1': (score: 12.0, title: title(1))},
      );
      final proximity = FindRefTitleProximity.of(preferences);
      final first = proximity.affinity('${title(1)} נוסף');

      expect(first, greaterThan(0));
      expect(proximity.affinity('${title(1)} נוסף'), first);
      expect(
        identical(FindRefTitleProximity.of(preferences), proximity),
        isTrue,
      );
    });
  });
}
