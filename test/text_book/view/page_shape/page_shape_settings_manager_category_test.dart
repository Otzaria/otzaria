// טסט רגרסיה ל-de574a7e9: בחירת מפרש "לכל הקטגוריה" בצורת הדף השתמשה
// בקטגוריה הראשונה בתוך heCategories כפי שהיא (למשל "אוצריא"/"תלמוד"/"הלכה"),
// שהיא כללית מדי ומשותפת לכל ספרי הספרייה מאותו סוג — כך שההגדרה דלפה
// לספרים אחרים שלא היו אמורים להיות מושפעים ממנה (פורום #774, #393).

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

import '../../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  group('parseCategories מסנן קטגוריות כלליות מדי', () {
    test('מסיר את הקטגוריה הכללית ומשאיר את הספציפית ראשונה', () {
      expect(
        PageShapeSettingsManager.parseCategories(
          'הלכה, משנה תורה, ספר מדע, הלכות יסודי התורה',
        ),
        [
          'משנה תורה',
          'משנה תורה, ספר מדע',
          'משנה תורה, ספר מדע, הלכות יסודי התורה',
        ],
      );
    });

    test('מסיר גם "אוצריא" וגם "תנ"ך" הכלליות', () {
      expect(
        PageShapeSettingsManager.parseCategories('אוצריא, תנ"ך, תורה, בראשית'),
        ['תורה', 'תורה, בראשית'],
      );
    });

    test('כשכל הקטגוריות כלליות, נופל חזרה לרשימה המקורית', () {
      expect(
        PageShapeSettingsManager.parseCategories('הלכה, תלמוד'),
        ['הלכה', 'הלכה, תלמוד'],
      );
    });
  });

  group('getParentCategory לא בוחר קטגוריה כללית מדי', () {
    test('בוחר "משנה תורה" ולא "הלכה"', () {
      expect(
        PageShapeSettingsManager.getParentCategory(
          'הלכה, משנה תורה, ספר מדע, הלכות יסודי התורה',
        ),
        'משנה תורה',
      );
    });

    test('בוחר "תורה" ולא "תנ"ך"', () {
      expect(
        PageShapeSettingsManager.getParentCategory(
          'אוצריא, תנ"ך, תורה, בראשית',
        ),
        'תורה',
      );
    });
  });

  group('extractBaseCommentatorName מפריד את שם הספר משם המפרש', () {
    test('שם עם "על" — הקידומת היא שם המפרש', () {
      expect(
        PageShapeSettingsManager.extractBaseCommentatorName(
          'ברטנורא על משנה נדה',
          commentedBookTitle: 'משנה נדה',
        ),
        'ברטנורא',
      );
    });

    test('שם בלי "על" — שם המסכת מוסר לפי שם הספר הנקרא', () {
      expect(
        PageShapeSettingsManager.extractBaseCommentatorName(
          'יכין מקואות',
          commentedBookTitle: 'משנה מקואות',
        ),
        'יכין',
      );
      expect(
        PageShapeSettingsManager.extractBaseCommentatorName(
          'ריף בבא מציעא',
          commentedBookTitle: 'בבא מציעא',
        ),
        'ריף',
      );
      expect(
        PageShapeSettingsManager.extractBaseCommentatorName(
          'באר היטב אורח חיים',
          commentedBookTitle: 'שולחן ערוך אורח חיים',
        ),
        'באר היטב',
      );
    });

    test('מפרש שאינו נושא את שם הספר נשאר כמות שהוא', () {
      expect(
        PageShapeSettingsManager.extractBaseCommentatorName(
          'משנה ברורה',
          commentedBookTitle: 'שולחן ערוך אורח חיים',
        ),
        'משנה ברורה',
      );
    });

    test('שם שכולו זהה לשם הספר אינו מתרוקן', () {
      expect(
        PageShapeSettingsManager.extractBaseCommentatorName(
          'נדה',
          commentedBookTitle: 'משנה נדה',
        ),
        'נדה',
      );
    });
  });

  test(
    'רגרסיה: "יכין" נשמר לקטגוריה בלי שם המסכת ולכן מתעדכן במסכת אחרת',
    () async {
      // ספרי "יכין" נקראים "יכין <מסכת>" — בלי "על".
      const mikvaotCategories = 'אוצריא, משנה, סדר טהרות, מקואות';

      await PageShapeSettingsManager.saveConfiguration(
        'משנה מקואות',
        const {
          'left': 'יכין מקואות',
          'right': null,
          'bottom': null,
          'bottomRight': null,
        },
        saveToCategory: 'משנה',
      );

      final nidaConfig = PageShapeSettingsManager.loadConfiguration(
        'משנה נדה',
        heCategories: 'אוצריא, משנה, סדר טהרות, נדה',
      );
      expect(nidaConfig?['left'], 'יכין');

      // גם בספר המקורי הבחירה נשארת תקפה.
      final mikvaotConfig = PageShapeSettingsManager.loadConfiguration(
        'משנה מקואות',
        heCategories: mikvaotCategories,
      );
      expect(mikvaotConfig?['left'], 'יכין');
    },
  );

  test(
    'רגרסיה: שמירת מפרש לקטגוריה של ספר אחד לא מדליפה לספר אחר תחת קטגוריית-אב משותפת',
    () async {
      // שני ספרי תנ"ך שונים החולקים קטגוריית-אב כללית ("אוצריא, תנ"ך") אך
      // נמצאים תחת ספר-מסגרת שונה ("תורה" מול "נביאים").
      const bereshitCategories = 'אוצריא, תנ"ך, תורה, בראשית';
      const yeshayahuCategories = 'אוצריא, תנ"ך, נביאים, ישעיהו';

      // המשתמש שומר בחירת מפרש "לכל הקטגוריה" מתוך ספר בראשית, בלי לבחור
      // קטגוריה ידנית — הקטגוריה נגזרת אוטומטית מ-getParentCategory, בדיוק
      // כפי שקורה ב-simple_text_viewer.dart וב-page_shape_screen.dart.
      final categoryToSave =
          PageShapeSettingsManager.getActiveCategory(bereshitCategories) ??
          PageShapeSettingsManager.getParentCategory(bereshitCategories);

      await PageShapeSettingsManager.saveConfiguration(
        'בראשית',
        const {
          'left': 'רש"י על בראשית',
          'right': null,
          'bottom': null,
          'bottomRight': null,
        },
        saveToCategory: categoryToSave,
      );

      // ההגדרה שנשמרה חייבת לחול על ספר בראשית עצמו...
      final bereshitConfig = PageShapeSettingsManager.loadConfiguration(
        'בראשית',
        heCategories: bereshitCategories,
      );
      expect(bereshitConfig?['left'], 'רש"י');

      // ...אך לא לדלוף לישעיהו, שאינו תחת אותה קטגוריית-אב ספציפית ("תורה").
      final yeshayahuConfig = PageShapeSettingsManager.loadConfiguration(
        'ישעיהו',
        heCategories: yeshayahuCategories,
      );
      expect(yeshayahuConfig, isNull);
    },
  );

  test(
    'issue #6986: קטגוריה בשם משותף ("סדר נשים") שנשמרה מהבבלי לא חלה על המשנה',
    () async {
      // ערכי heCategories האמיתיים בספרייה (v42): "סדר נשים" קיימת בבבלי,
      // במשנה ועוד — 67 קטגוריות באותו שם.
      const bavliNazir = 'תלמוד בבלי, סדר נשים';
      const mishnaNazir = 'משנה, סדר נשים';

      // בפאנל: "קטגוריה" ← הקטגוריה הספציפית של הבבלי ("סדר נשים").
      await PageShapeSettingsManager.saveConfiguration(
        'נזיר',
        const {
          'left': 'תוספות על נזיר',
          'right': 'רש"י על נזיר',
          'bottom': null,
          'bottomRight': null,
        },
        saveToCategory: PageShapeSettingsManager.parseCategories(
          bavliNazir,
        ).last,
      );

      // חלה על מסכת בבלי אחרת באותו סדר...
      expect(
        PageShapeSettingsManager.loadConfiguration(
          'כתובות',
          heCategories: bavliNazir,
        )?['right'],
        'רש"י',
      );
      // ...ולא על משנה נזיר, שבה אין רש"י ותוספות.
      expect(
        PageShapeSettingsManager.loadConfiguration(
          'משנה נזיר',
          heCategories: mishnaNazir,
        ),
        isNull,
      );
      expect(PageShapeSettingsManager.getActiveCategory(mishnaNazir), isNull);
    },
  );
}
