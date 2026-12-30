import 'package:otzaria/models/book_source.dart';

/// Result of a reference search from the database.
class DbReferenceResult {
  /// The title of the book
  final String title;

  /// The full reference text (e.g., "בראשית פרק א")
  final String reference;

  /// The segment/line number in the book
  final num segment;

  /// Whether this is a PDF file
  final bool isPdf;

  /// The file path (for PDF files)
  final String filePath;

  /// פורמט הקובץ של הספר (txt, docx, md...). קובע את אייקון השורה.
  final String fileType;

  /// סדר הספר בספרייה — ספר מוקדם יותר = ערך נמוך יותר = עולה קודם.
  /// מועתק מ-[ReferenceBookHit.orderIndex] בעת הבנייה.
  final double orderIndex;

  /// true = תוצאה ממבנה AltToc (כותרות-משנה: עליות, פרשות וכד').
  /// תוצאות כאלה מדורגות אחרי רמה 2 ולפני רמה 3 של ה-TOC הרגיל.
  final bool isAltToc;

  /// רמת ה-TOC של הערך (1 = שם ספר, 2 = כותרות בסיסיות, 3+ = כותרות פנימיות).
  /// עבור AltToc, הרמה מתייחסת לפנים מבנה ה-AltToc עצמו (לא לתוצאה הסופית בסדר).
  final int tocLevel;

  /// מזהה הספר ב-DB, נדרש לבניית נתיב הקטגוריה.
  /// ערך -1 = ספר PDF ממערכת הקבצים (לא ב-DB).
  final int bookId;

  /// נתיב הקטגוריה המלא (למשל "תנ"ך, תורה, בראשית").
  /// ריק אם לא נמצא.
  final String bookPath;

  /// מזהה השורה הגלובלי ב-`line` table של ה-DB (לשאילתות `link.sourceLineId`).
  /// 0 = לא ידוע / לא רלוונטי (למשל הפניה לספר עצמו או PDF).
  final int sourceLineId;

  /// המסד של התוצאה. מחוץ לרשמי, [bookId] ו-[sourceLineId] שייכים למרחב
  /// מזהים נפרד — אסור להריץ עליהם שאילתות `link` או `commentators` של הרשמי.
  final BookSource source;

  bool get isUserBook => source.isUser;

  /// true = תוצאה שנפתרה לשורת מקור מדויקת (פסוק/הלכה) דרך אינדקס
  /// `line_ref`, ולא לכותרת TOC. המפרשים לתוצאה כזו נטענים על השורה עצמה.
  final bool isSourceLine;

  /// true = ערך TOC שהחיפוש ההיררכי הגיע אליו בלי לצרוך את כל השאילתה
  /// ("פרק א" עבור "א ב") — מדורג אחרי כל התאמה מלאה באותו ספר.
  final bool isPartialTocMatch;

  /// true = הספר הוחזר כי זנב השאילתה הוא שם התיקייה שלו ("רמבם זמנים").
  final bool isCategoryMatch;

  /// true = כותרת "סימן" שנמצאה ל"שאלה"/"תשובה" בשאילתה (#8486); אינה תופסת
  /// מקום בחיתוך התוצאות.
  final bool isUnitAlias;

  const DbReferenceResult({
    required this.title,
    required this.reference,
    required this.segment,
    this.isPdf = false,
    this.filePath = '',
    this.fileType = 'txt',
    this.orderIndex = 0.0,
    this.isAltToc = false,
    this.tocLevel = 1,
    this.bookId = -1,
    this.bookPath = '',
    this.sourceLineId = 0,
    this.source = BookSource.official,
    this.isSourceLine = false,
    this.isPartialTocMatch = false,
    this.isCategoryMatch = false,
    this.isUnitAlias = false,
  });

  DbReferenceResult copyWith({
    String? title,
    String? reference,
    num? segment,
    bool? isPdf,
    String? filePath,
    String? fileType,
    double? orderIndex,
    bool? isAltToc,
    int? tocLevel,
    int? bookId,
    String? bookPath,
    int? sourceLineId,
    BookSource? source,
    bool? isSourceLine,
    bool? isPartialTocMatch,
    bool? isCategoryMatch,
    bool? isUnitAlias,
  }) {
    return DbReferenceResult(
      title: title ?? this.title,
      reference: reference ?? this.reference,
      segment: segment ?? this.segment,
      isPdf: isPdf ?? this.isPdf,
      filePath: filePath ?? this.filePath,
      fileType: fileType ?? this.fileType,
      orderIndex: orderIndex ?? this.orderIndex,
      isAltToc: isAltToc ?? this.isAltToc,
      tocLevel: tocLevel ?? this.tocLevel,
      bookId: bookId ?? this.bookId,
      bookPath: bookPath ?? this.bookPath,
      sourceLineId: sourceLineId ?? this.sourceLineId,
      source: source ?? this.source,
      isSourceLine: isSourceLine ?? this.isSourceLine,
      isPartialTocMatch: isPartialTocMatch ?? this.isPartialTocMatch,
      isCategoryMatch: isCategoryMatch ?? this.isCategoryMatch,
      isUnitAlias: isUnitAlias ?? this.isUnitAlias,
    );
  }

  @override
  String toString() =>
      'DbReferenceResult(title: $title, reference: $reference, segment: $segment, isPdf: $isPdf, isAltToc: $isAltToc, tocLevel: $tocLevel)';
}
