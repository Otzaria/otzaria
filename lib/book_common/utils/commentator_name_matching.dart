import 'package:otzaria/find_ref/book_name_match.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';
import 'package:otzaria/utils/text/hebrew_quote_marks.dart';

/// שמות קבוצות המפרשים לתצוגה בחלונית המפרשים של [commentedBookTitle]:
/// בלי הסיומת " על <הספר הנלמד>", שבחלונית של ספר אחד היא מיותרת. שם הספר
/// מזוהה בכל צורה שהתוכנה מכירה: הכותרת, החלק שאחרי הפסיק שבה,
/// [commentedBookAliases] (כינויי הספר), וכתיב מלא וחסר. "חלק א" שבסוף שם
/// המפרש נשאר. שם שאחרי ההסרה היה זהה לשם של קבוצה אחרת, או ריק, נשאר מלא.
/// מפתחות המפה הם השמות המלאים.
Map<String, String> commentaryGroupDisplayTitles(
  Iterable<String> titles, {
  required String commentedBookTitle,
  Iterable<String> commentedBookAliases = const [],
}) {
  final forms = <List<String>>[
    if (commentedBookTitle.isNotEmpty)
      for (final form in {
        commentedBookTitle,
        commentedBookTitle.split(', ').last,
        ...commentedBookAliases,
      })
        _splitWords(normalizeForFindRefMatch(form)),
  ];
  bool namesCommentedBook(String text) {
    final words = _splitWords(normalizeForFindRefMatch(text));
    return forms.any((form) => _sameTitleWords(words, form));
  }

  String? withoutSuffix(String title) {
    for (
      var at = title.indexOf(_commentedBookSeparator);
      at > 0;
      at = title.indexOf(_commentedBookSeparator, at + 1)
    ) {
      if (namesCommentedBook(
        title.substring(at + _commentedBookSeparator.length),
      )) {
        return title.substring(0, at).trim();
      }
    }
    return null;
  }

  String stripped(String title) {
    var base = withoutSuffix(title);
    if (base == null) {
      final volume = _volumeSuffix.firstMatch(title);
      if (volume != null) {
        final head = withoutSuffix(title.substring(0, volume.start));
        if (head != null && head.isNotEmpty) base = '$head${volume[0]}';
      }
    }
    return base == null || base.isEmpty ? title : base;
  }

  final labels = {for (final title in titles.toSet()) title: stripped(title)};
  final counts = <String, int>{};
  for (final label in labels.values) {
    counts.update(label, (n) => n + 1, ifAbsent: () => 1);
  }
  final shortenedOwners = <String, String>{};
  final restoreFullTitles = <String>[];
  for (final MapEntry(key: title, value: label) in labels.entries) {
    if (title == label) continue;
    if (counts[label] == 1) {
      shortenedOwners[label] = title;
    } else {
      restoreFullTitles.add(title);
    }
  }
  // חזרה לשם המלא יכולה לחסום קיצור של קבוצה נוספת.
  for (var i = 0; i < restoreFullTitles.length; i++) {
    final title = restoreFullTitles[i];
    labels[title] = title;
    if (shortenedOwners.remove(title) case final collision?) {
      restoreFullTitles.add(collision);
    }
  }
  return labels;
}

final _volumeSuffix = RegExp(r' (?:חלק|כרך) \S+$');

/// אותן מילים, עד כדי כתיב מלא וחסר ("שלחן ערוך" הוא "שולחן ערוך").
bool _sameTitleWords(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i] && !isBookTitleSpellingVariant(a[i], b[i])) return false;
  }
  return true;
}

/// מחזיר את שם המפרש בלי שם הספר שהוא מפרש.
/// "רמב"ן על ברכות" → "רמב"ן"; "יכין מקואות" עם [commentedBookTitle]
/// "משנה מקואות" → "יכין". יש משפחות מפרשים שאינן כוללות "על" בשם.
String? commentatorBaseName(String? fullName, {String? commentedBookTitle}) {
  if (fullName == null) return null;

  final onIndex = fullName.indexOf(_commentedBookSeparator);
  if (onIndex > 0) {
    return fullName.substring(0, onIndex).trim();
  }

  if (commentedBookTitle == null || commentedBookTitle.isEmpty) {
    return fullName;
  }

  final nameWords = _splitWords(fullName);
  final bookWords = _splitWords(commentedBookTitle);

  // שם שכולו שם הספר אינו נושא חלק-מפרש שאפשר לבודד.
  if (nameWords.join(' ') == bookWords.join(' ')) return fullName;

  var shared = 0;
  while (shared < nameWords.length - 1 &&
      shared < bookWords.length &&
      nameWords[nameWords.length - 1 - shared] ==
          bookWords[bookWords.length - 1 - shared]) {
    shared++;
  }

  if (shared == 0) return fullName;
  return nameWords.take(nameWords.length - shared).join(' ');
}

const _commentedBookSeparator = ' על ';

List<String> _splitWords(String value) =>
    value.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();

/// מחפש את שם המפרש המלא מתוך רשימת המפרשים הזמינים.
///
/// [commentedBookTitle] מאפשר להתאים גם בחירה ישנה שנשמרה עם שם ספר אחר צרוב
/// בתוכה ("יכין מקואות" בזמן קריאה במסכת נדה).
///
/// גרשיים ומירכאות (וגם גרש וגרש פשוט) נחשבים זהים: שם בסיס שנשמר מספר אחד
/// ("רשב״א") מתאים למפרש שכתוב אחרת בספר הזה ("רשב"א על בבא קמא", #7962).
String? findMatchingCommentator(
  String? selection,
  List<String> availableCommentators, {
  String? commentedBookTitle,
}) {
  if (selection == null) {
    return null;
  }
  if (availableCommentators.contains(selection)) return selection;

  final unified = [
    for (final commentator in availableCommentators)
      unifyHebrewQuoteMarks(commentator),
  ];
  final match = _findMatchingCommentator(
    unifyHebrewQuoteMarks(selection),
    unified,
    commentedBookTitle == null
        ? null
        : unifyHebrewQuoteMarks(commentedBookTitle),
  );
  return match == null ? null : availableCommentators[unified.indexOf(match)];
}

String? _findMatchingCommentator(
  String selection,
  List<String> availableCommentators,
  String? commentedBookTitle,
) {
  for (final predicate in <bool Function(String)>[
    (commentator) => commentator == selection,
    // שם בסיס שנשמר לקטגוריה: המפרש של הספר הנוכחי קודם לשם זהה שמפרש ספר אחר
    // וקישר אליו בטעות ("רש"י על בבא קמא" בקישור בודד בשבת).
    (commentator) =>
        _commentsOnBook(commentator, commentedBookTitle) &&
        commentatorBaseName(
              commentator,
              commentedBookTitle: commentedBookTitle,
            ) ==
            selection,
    // שם בסיס שנשמר לקטגוריה: "תוספות" הוא "תוספות על ברכות", ולא
    // "תוספות הרא"ש על ברכות" שמתחיל באותן אותיות וקודם לו בסדר.
    (commentator) =>
        commentatorBaseName(
          commentator,
          commentedBookTitle: commentedBookTitle,
        ) ==
        selection,
    (commentator) => commentator.startsWith(selection),
    (commentator) => commentator.contains(selection),
    (commentator) => selection.contains(commentator),
  ]) {
    for (final commentator in availableCommentators) {
      if (predicate(commentator)) {
        return commentator;
      }
    }
  }

  return _matchByCommentatorBase(
    selection,
    availableCommentators,
    commentedBookTitle,
  );
}

bool _commentsOnBook(String commentator, String? commentedBookTitle) {
  if (commentedBookTitle == null || commentedBookTitle.isEmpty) return false;

  final onIndex = commentator.indexOf(_commentedBookSeparator);
  return onIndex > 0
      ? commentator.substring(onIndex + _commentedBookSeparator.length) ==
            commentedBookTitle
      : commentator.endsWith(' $commentedBookTitle');
}

/// מתאים בחירה ישנה למפרש שחלק-המפרש שלו הוא מילות הפתיחה של הבחירה.
/// דורש גבול-מילה מלא, ובוחר את ההתאמה הארוכה ביותר, כדי ש"תוספות רבי עקיבא
/// איגר" לא ייקלט כ"תוספות יום טוב".
String? _matchByCommentatorBase(
  String selection,
  List<String> availableCommentators,
  String? commentedBookTitle,
) {
  if (commentedBookTitle == null || commentedBookTitle.isEmpty) {
    return null;
  }

  String? best;
  var bestLength = 0;

  for (final commentator in availableCommentators) {
    final base = commentatorBaseName(
      commentator,
      commentedBookTitle: commentedBookTitle,
    );
    if (base == null || base == commentator || base.length <= bestLength) {
      continue;
    }
    if (selection.startsWith('$base ')) {
      best = commentator;
      bestLength = base.length;
    }
  }

  return best;
}
