import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';

Biography _bio(
  String name, {
  List<String> appelations = const [],
  List<String> works = const [],
  Map<String, List<String>> books = const {},
}) => Biography(
  id: name,
  name: name,
  knownAs: appelations,
  works: [
    for (final title in works)
      BiographyWork(title: title, books: books[title] ?? const []),
  ],
);

void main() {
  group('BiographiesRepository.filter', () {
    test('שאילתה ריקה מחזירה את כל הערכים כמות שהם', () {
      final entries = [_bio('רבי עקיבא'), _bio('אביי')];
      expect(BiographiesRepository.filter(entries, '   '), same(entries));
    });

    test('מתאים גם לפי כינוי', () {
      final entries = [
        _bio('רבי משה סופר', appelations: ['החתם סופר']),
      ];
      expect(
        BiographiesRepository.filter(entries, 'החתם סופר').single.name,
        'רבי משה סופר',
      );
    });

    test('מדויק < מתחיל ב- < מילה שלמה < מכיל', () {
      final entries = [
        _bio('שמעון רש״יא'),
        _bio('רבי רש״י הגדול'),
        _bio('רש״י הקדוש'),
        _bio('רש״י'),
      ];

      expect(
        BiographiesRepository.filter(entries, 'רש״י').map((b) => b.name),
        ['רש״י', 'רש״י הקדוש', 'רבי רש״י הגדול', 'שמעון רש״יא'],
      );
    });

    test('a name match ranks before an equal match on another name', () {
      final entries = [
        _bio('פלוני', appelations: ['רש״י']),
        _bio('רש״י'),
        _bio('אלמוני', appelations: ['רש״י הקדוש']),
        _bio('רש״י הקדוש'),
      ];

      expect(
        BiographiesRepository.filter(entries, 'רש״י').map((b) => b.name),
        ['רש״י', 'פלוני', 'רש״י הקדוש', 'אלמוני'],
      );
    });

    test('an exact other name ranks before a partial match on a name', () {
      final entries = [
        _bio('רבי משה בן מימון', appelations: ['הרמב"ם']),
        _bio('בנו של הרמב"ם הגדול'),
      ];

      expect(
        BiographiesRepository.filter(entries, 'הרמב"ם').first.name,
        'רבי משה בן מימון',
      );
    });

    test('Hebrew gershayim match ASCII quotes both ways', () {
      final ascii = [_bio('הרמב"ם')];
      final hebrew = [_bio('הרמב״ם')];

      expect(BiographiesRepository.filter(ascii, 'הרמב״ם'), ascii);
      expect(BiographiesRepository.filter(hebrew, 'הרמב"ם'), hebrew);
    });

    test('מוצא תואר עם או בלי ה״א הידיעה (issue #5550)', () {
      final entries = [
        _bio('רבי שבתי הכהן', appelations: ['הש"ך']),
        _bio('רבי שבתי סופר'),
        _bio('שבתי כהן מוורשה'),
      ];

      // הכתיב המקורי מקבל קדימות.
      expect(
        BiographiesRepository.filter(entries, 'שבתי כהן').map((b) => b.name),
        ['שבתי כהן מוורשה', 'רבי שבתי הכהן'],
      );
      // כשה״א הידיעה מופיעה בשאילתה, אין הרחבה לכתיב בלעדיה.
      expect(
        BiographiesRepository.filter(entries, 'שבתי הכהן').map((b) => b.name),
        ['רבי שבתי הכהן'],
      );
    });

    test('תואר מקביל נתמך גם בכינוי ובין מילים המחוברות במקף', () {
      final entries = [
        _bio('שם אחר', appelations: ['ברוך־הכהן']),
        _bio('הכהן ברוך'),
        _bio('ברוך הכהן־גדול'),
        _bio('ברוך הכהןד'),
        _bio('ברוך יהודה הכהן'),
      ];

      expect(
        BiographiesRepository.filter(entries, 'ברוך כהן').map((b) => b.name),
        ['ברוך הכהן־גדול', 'שם אחר'],
      );
    });

    test('ההתאמה המורחבת דורשת מילים נפרדות בסדר השאילתה', () {
      final entries = [
        _bio('רבי שבתי הכהן'),
        _bio('משה אבן עזרא'),
        _bio('רבינו משה בן מימון'),
        _bio('רבי יהודה לל'),
        _bio('רבי יחיאל הלל'),
        _bio("רבי לוי יצחק מברדיצ'ב"),
      ];

      for (final query in ['כהן כהן', 'בן משה', 'יהודה הלל', 'רבי הלוי']) {
        expect(BiographiesRepository.filter(entries, query), isEmpty);
      }
    });

    test('בדירוג שווה ממוין לפי שם', () {
      final entries = [_bio('אב יוסף'), _bio('אב דוד')];
      expect(BiographiesRepository.filter(entries, 'אב').map((b) => b.name), [
        'אב דוד',
        'אב יוסף',
      ]);
    });
  });

  group('כתיב חלופי בחיפוש ביוגרפיות (issue #6432)', () {
    test('שם עם גרשיים נמצא גם בלעדיהם בשני הכיוונים', () {
      for (final spelling in ['רמב"ם', 'רמב״ם', "רמב'ם", 'רמב׳ם']) {
        final quoted = [_bio(spelling)];
        final unquoted = [_bio('רמבם')];
        expect(BiographiesRepository.filter(quoted, 'רמבם'), quoted);
        expect(BiographiesRepository.filter(unquoted, spelling), unquoted);
      }
    });

    test('השאילתה המצולמת רמבם מוצאת את הכינוי הרמב״ם', () {
      final entries = [
        _bio('רבינו משה בן מימון', appelations: ['הרמב"ם', 'הנשר הגדול']),
        _bio('רבי משה בן נחמן', appelations: ['הרמב"ן']),
      ];
      expect(BiographiesRepository.filter(entries, 'רמבם'), [entries.first]);
    });

    test('משה רבנו ומשה רבינו תואמים בשני הכיוונים', () {
      final full = [_bio('משה רבינו')];
      final missing = [_bio('משה רבנו')];
      expect(BiographiesRepository.filter(full, 'משה רבנו'), full);
      expect(BiographiesRepository.filter(missing, 'משה רבינו'), missing);
    });

    test('כתיב מלא וחסר נתמך בכינוי בתוך רצף מילים', () {
      final entries = [
        _bio('שם אחר', appelations: ['רבי יצחק הורביץ']),
      ];
      expect(
        BiographiesRepository.filter(entries, 'יצחק הורוביץ'),
        entries,
      );
    });

    test('גרשיים וכתיב חלופי נתמכים גם בשם חיבור', () {
      final entries = [
        _bio('מחבר אחד', works: ['שו"ת קיצור הלכות']),
      ];
      expect(BiographiesRepository.filter(entries, 'שות קצור הלכות'), entries);
    });

    test('כל התוצאות הקיימות שומרות על הסדר לפני התוספות', () {
      final entries = [
        _bio('חדש', works: ['רמב"ם']),
        _bio('רמב"ם'),
        _bio('רבינו משה בן מימון', appelations: ['הרמב"ם']),
        _bio('מחבר', works: ['רמבם']),
        _bio('אב הרמבםא'),
        _bio('אב רמבם'),
        _bio('רמבם הקדוש'),
        _bio('שם כינוי', appelations: ['רמבם']),
        _bio('רמבם'),
      ];
      expect(
        BiographiesRepository.filter(entries, 'רמבם').map((b) => b.name),
        [
          'רמבם',
          'שם כינוי',
          'רמבם הקדוש',
          'אב רמבם',
          'אב הרמבםא',
          'מחבר',
          'רמב"ם',
          'רבינו משה בן מימון',
          'חדש',
        ],
      );
    });

    test('ראשי תיבות של חכמים שונים אינם וריאנט כתיב', () {
      for (final pair in [
        ('מהר"ל', 'מהרי"ל'),
        ('רדב״ז', 'רידב״ז'),
        ('רמ"א', 'רא"ם'),
      ]) {
        expect(BiographiesRepository.filter([_bio(pair.$1)], pair.$2), isEmpty);
        expect(BiographiesRepository.filter([_bio(pair.$2)], pair.$1), isEmpty);
      }
    });

    test('גרשיים בטוקן מונעים הרחבת כתיב לראשי תיבות של חכם אחר', () {
      final entries = [
        _bio('הרב"ש'),
        _bio('הריב"ש'),
        _bio('מהר"ח אור זרוע'),
        _bio('מהרי"ח'),
      ];
      for (final query in ['הרב״ש', 'הרבש']) {
        expect(BiographiesRepository.filter(entries, query), [entries[0]]);
      }
      for (final query in ['מהרי״ח', 'מהריח']) {
        expect(BiographiesRepository.filter(entries, query), [entries[3]]);
      }
    });

    test('כתיב חלופי אינו משנה סדר או מדלג על מילים', () {
      final entries = [_bio('רבי משה רבינו')];
      for (final query in ['רבנו משה', 'משה משה רבנו', 'רבי רבנו']) {
        expect(BiographiesRepository.filter(entries, query), isEmpty);
      }
      expect(
        BiographiesRepository.filter([_bio('משה בן רבינו')], 'משה רבנו'),
        isEmpty,
      );
    });

    test('אין הרחבה לשגיאת אות, ה״א הידיעה או מילים קצרות שונות', () {
      for (final pair in [
        ('משה רבני', 'משה רבנו'),
        ('רבי יוסי הלוי', 'רבי יוסי לוי'),
        ('רבי שבות', 'רבי שבת'),
        ('רבי חיות', 'רבי חות'),
        ('רבי דיינים', 'רבי דיינין'),
      ]) {
        expect(BiographiesRepository.filter([_bio(pair.$1)], pair.$2), isEmpty);
      }
    });

    test('מקפים מפרידים טוקנים גם בשאילתות קצרות', () {
      final entries = [_bio('אב')];
      for (final query in ['-אב', 'אב־']) {
        expect(BiographiesRepository.filter(entries, query), entries);
      }
    });

    test('סימני regex נשארים טקסט מילולי', () {
      final entries = [_bio('משה רבינו'), _bio('שם [מיוחד]')];
      for (final query in ['.*', '^', '[', '(משה רבנו)', 'משה.*רבנו']) {
        expect(
          BiographiesRepository.filter(entries.take(1).toList(), query),
          isEmpty,
        );
      }
      expect(BiographiesRepository.filter(entries, '[מיוחד]'), [entries.last]);
    });

    test('ריבוי כינויים אינו מכפיל תוצאה ושאילתת גרשיים אינה ריקה', () {
      final entries = [
        _bio('רמב"ם', appelations: ['הרמב״ם', 'רמבם']),
        _bio('אביי'),
      ];
      expect(BiographiesRepository.filter(entries, 'רמבם'), [entries.first]);
      expect(BiographiesRepository.filter(entries, '"'), [entries.first]);
      expect(BiographiesRepository.filter(entries, '   '), same(entries));
    });
  });

  group('חיפוש ביוגרפיות לפי שם חיבור (issue #4274)', () {
    test('שם ספר מוצא את מחברו', () {
      final entries = [
        _bio('רבי אליהו מווילנא'),
        _bio('רבינו בחיי אבן פקודה', works: ['חובות הלבבות']),
      ];

      expect(
        BiographiesRepository.filter(entries, 'חובות הלבבות').single.name,
        'רבינו בחיי אבן פקודה',
      );
    });

    test('התאמה בשם או בכינוי קודמת להתאמה בשם חיבור', () {
      final entries = [
        _bio('רבינו בחיי אבן פקודה', works: ['חובות']),
        _bio('פלוני', appelations: ['בעל החובות']),
        _bio('רבי חובות הגדול'),
      ];

      expect(
        BiographiesRepository.filter(entries, 'חובות').map((b) => b.name),
        ['רבי חובות הגדול', 'פלוני', 'רבינו בחיי אבן פקודה'],
      );
    });

    test('בין החיבורים: מדויק < מתחיל ב- < מילה שלמה < מכיל', () {
      final entries = [
        _bio('ד', works: ['ספר הלבבותיו']),
        _bio('ג', works: ['חובות הלבבות']),
        _bio('ב', works: ['הלבבות והנפש']),
        _bio('א', works: ['שיר', 'הלבבות']),
      ];

      expect(
        BiographiesRepository.filter(entries, 'הלבבות').map((b) => b.name),
        ['א', 'ב', 'ג', 'ד'],
      );
    });

    test('גרשיים עבריים בשם החיבור תואמים מירכאות רגילות', () {
      final entries = [
        _bio('רבי יעקב בן אשר', works: ['ארבעה טורים', 'פירוש בעל הטורים']),
        _bio('רבי חיים בן עטר', works: ['אוה״ח']),
      ];

      expect(
        BiographiesRepository.filter(entries, 'אוה"ח').single.name,
        'רבי חיים בן עטר',
      );
    });

    test('שם ספר מלא מהספרייה מוצא את המחבר', () {
      final entries = [
        _bio('רבי אליהו מווילנא'),
        _bio(
          'רבי יוסף קארו',
          works: ['שולחן ערוך'],
          books: {
            'שולחן ערוך': ['שולחן ערוך אורח חיים'],
          },
        ),
      ];

      expect(
        BiographiesRepository.filter(entries, 'שולחן ערוך אורח חיים').single.name,
        'רבי יוסף קארו',
      );
    });

    test('התאמה בשם קודמת להתאמה בשם ספר מהספרייה', () {
      final entries = [
        _bio(
          'רבי יוסף קארו',
          works: ['שולחן ערוך'],
          books: {
            'שולחן ערוך': ['בית יוסף'],
          },
        ),
        _bio('רבי יוסף חיים'),
      ];

      expect(
        BiographiesRepository.filter(entries, 'יוסף').map((b) => b.name),
        ['רבי יוסף חיים', 'רבי יוסף קארו'],
      );
    });

    test('שם ספר זהה לשם החיבור לא מכפיל תוצאה', () {
      final entries = [
        _bio(
          'רבי יוסף קארו',
          works: ['בית יוסף'],
          books: {
            'בית יוסף': ['בית יוסף'],
          },
        ),
      ];

      expect(BiographiesRepository.filter(entries, 'בית יוסף'), hasLength(1));
    });
  });

  group('filter (issue: דירוג חוזר מקמפל RegExp בכל השוואת מיון)', () {
    // בונה מאגר סינתטי גדול שמכסה את כל ענפי הדירוג (מדויק/מתחיל-ב/מילה
    // שלמה/מכיל/רק-בכינוי) ואת מקרה אי-ההתאמה, עם שם ייחודי לכל ערך כדי
    // שהמיון יהיה חד-משמעי (בלי קשרי שוויון בין מפתחות מיון זהים).
    List<Biography> buildLargeBiographySet(int count, String query) {
      final entries = <Biography>[];
      for (var i = 0; i < count; i++) {
        final suffix = i.toRadixString(36).padLeft(4, '0');
        String name;
        var appelations = const <String>[];
        switch (i % 5) {
          case 0:
            name = i == 0 ? query : '$query תלמיד $suffix';
          case 1:
            name = 'רבי $query $suffix הקדוש';
          case 2:
            name = 'מ$query$suffix';
          case 3:
            name = 'שמעון בן זכאי $suffix';
            appelations = ['$query הלבן $suffix'];
          default:
            name = 'יוסף הכהן $suffix';
        }
        entries.add(Biography(id: '$i', name: name, knownAs: appelations));
      }
      return entries;
    }

    // מימוש הלוגיקה הישנה: _matchRank מקמפל RegExp חדש בכל קריאה, וה-
    // השוואה במיון קוראת לו פעמיים לכל השוואה — O(n log n) קימפולים.
    int legacyMatchRank(String name, String query) {
      if (name == query) return 0;
      if (name.startsWith(query)) return 1;
      if (RegExp('(^|\\s)${RegExp.escape(query)}(\$|\\s)').hasMatch(name)) {
        return 2;
      }
      if (name.contains(query)) return 3;
      return 4;
    }

    // The rank of an entry over its name and other names, with the
    // RegExp compiled again in every call, as the naive version would.
    int legacyRank(Biography bio, String query) {
      var rank = legacyMatchRank(bio.name, query) * 2;
      for (final alias in bio.knownAs) {
        final aliasRank = legacyMatchRank(alias, query) * 2 + 1;
        if (aliasRank < rank) rank = aliasRank;
      }
      return rank;
    }

    List<Biography> filterLegacy(List<Biography> entries, String query) {
      return entries.where((bio) => legacyRank(bio, query) < 8).toList()
        ..sort((a, b) {
          final rankCompare = legacyRank(
            a,
            query,
          ).compareTo(legacyRank(b, query));
          if (rankCompare != 0) return rankCompare;
          return a.name.compareTo(b.name);
        });
    }

    test('הקטלוג החדש מכסה את כל ענפי הדירוג על מאגר קטן', () {
      const query = 'אברהם';
      final entries = buildLargeBiographySet(10, query);
      final result = BiographiesRepository.filter(entries, query);
      expect(result, isNotEmpty);
      expect(result.first.name, query);
    });

    test('תוצאת הסינון זהה בין המימוש הישן לחדש על מאגר גדול', () {
      const query = 'אברהם';
      final entries = buildLargeBiographySet(10000, query);

      final legacy = filterLegacy(entries, query);
      final current = BiographiesRepository.filter(entries, query);

      expect(
        current.map((b) => b.name).toList(),
        legacy.map((b) => b.name).toList(),
      );
      // מוודא שגם ערכים בלי שום התאמה (i % 5 == 4) אכן נופלים בחוץ.
      expect(current.length, lessThan(entries.length));
    });

    test('הקלדה הדרגתית על אותם ערכים זהה למימוש הישן בכל הקשה', () {
      final entries = buildLargeBiographySet(500, 'אברהם');
      // ההקשה הראשונה ('י') אינה בכינויים, כך שמה שנשמר בה חייב לשמש גם
      // את ההקשות הבאות, שמתאימות לכינויים.
      for (final typed in ['יוסף הכהן', 'אברהם', 'רבי אב', 'הלבן']) {
        for (var i = 1; i <= typed.length; i++) {
          final query = typed.substring(0, i);
          expect(
            BiographiesRepository.filter(entries, query).map((b) => b.name),
            filterLegacy(entries, query.trim()).map((b) => b.name),
            reason: query,
          );
        }
      }
    });

    test(
      'הסינון מהיר משמעותית כש-RegExp לא מקומפל מחדש בכל השוואה',
      () {
        const query = 'אברהם';
        final entries = buildLargeBiographySet(10000, query);

        final legacyStopwatch = Stopwatch()..start();
        filterLegacy(entries, query);
        legacyStopwatch.stop();

        final currentStopwatch = Stopwatch()..start();
        BiographiesRepository.filter(entries, query);
        currentStopwatch.stop();

        final legacyMicros = legacyStopwatch.elapsedMicroseconds;
        final currentMicros = currentStopwatch.elapsedMicroseconds;

        // סף שמרני (המדידה בפועל הראתה פי כ-15-20) כדי לא להיות תלוי-רעש ב-CI.
        expect(
          currentMicros * 3,
          lessThan(legacyMicros),
          reason: 'legacy=$legacyMicros µs, current=$currentMicros µs',
        );
      },
    );
  });
}
