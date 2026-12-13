/// התאמת תוכן בחיפוש הכללי; חיפוש המנהל נשאר תת־מחרוזת כברירת מחדל.
enum PersonalNotesWordMatch { window, all, any, most, atLeast }

/// הערה היא מסמך אחד. פסקה שומרת את מעברי השורה שבטקסט המקורי.
enum PersonalNotesTextScope { note, paragraph }

class PersonalNotesTextPolicy {
  const PersonalNotesTextPolicy({
    this.mode = PersonalNotesWordMatch.window,
    this.scope = PersonalNotesTextScope.note,
    this.distance = 0,
    this.anyOrder = false,
    this.minimumWords = 2,
    this.customSpacing = const {},
    this.alternativeWords = const {},
    this.searchOptions = const {},
  });

  final PersonalNotesWordMatch mode;
  final PersonalNotesTextScope scope;
  final int distance;
  final bool anyOrder;
  final int minimumWords;
  final Map<String, String> customSpacing;
  final Map<int, List<String>> alternativeWords;
  final Map<String, Map<String, bool>> searchOptions;
}

/// נתוני בקשה בלבד, כדי שניתן יהיה להעבירם לקורא ברקע בלי ידיות מנוע.
class PersonalNotesTextQuery {
  const PersonalNotesTextQuery({
    this.policy = const PersonalNotesTextPolicy(),
    this.negativeText = '',
    this.negativePolicy = const PersonalNotesTextPolicy(),
    this.isRegex = false,
  });

  final PersonalNotesTextPolicy policy;
  final String negativeText;
  final PersonalNotesTextPolicy negativePolicy;
  final bool isRegex;
}
