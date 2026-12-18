import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show getTitleFromPath, notesBookBaseTitle, splitByEra;

/// מעל [kRareCommentatorMinBookLines] שורות, מפרש עם פחות מ-[kRareCommentatorMinLinks]
/// קישורים מופיע בבחירה רק כשהשורה הנוכחית כוללת קישור ממנו.
const int kRareCommentatorMinBookLines = 100;
const int kRareCommentatorMinLinks = 10;

/// מחזיר את שמות המפרשים הנדירים שיש להסתיר מרשימת הבחירה הכללית.
/// בספרים עד [kRareCommentatorMinBookLines] שורות מוחזרת קבוצה ריקה (אין הסתרה).
Set<String> computeRareCommentators({
  required int bookTotalLines,
  required Map<String, int> linkCountByCommentator,
}) {
  if (bookTotalLines <= kRareCommentatorMinBookLines) return const <String>{};
  return {
    for (final entry in linkCountByCommentator.entries)
      if (entry.value < kRareCommentatorMinLinks) entry.key,
  };
}

/// מפרשים נדירים הרלוונטיים לשורה הנוכחית עדיין מוצגים בבחירה.
/// [currentIndexes] ממופתח מ-0, ו-[linksByLine] ממופתח מ-1.
Set<String> lineRelevantRareCommentators({
  required Set<String> rareCommentators,
  required Iterable<int> currentIndexes,
  required Map<int, List<Link>> linksByLine,
}) {
  if (rareCommentators.isEmpty) return const <String>{};
  final relevant = <String>{};
  for (final idx in currentIndexes) {
    final lineLinks = linksByLine[idx + 1];
    if (lineLinks == null) continue;
    for (final link in lineLinks) {
      if (!LinkTypes.isDependentTextLink(link.connectionType)) continue;
      final title = getTitleFromPath(link.path2);
      if (rareCommentators.contains(title)) relevant.add(title);
    }
  }
  return relevant;
}

/// בונה קבוצות דורות; [baseCommentators] מוקדמים בכל קבוצה לפי position,
/// ושאר המפרשים שומרים על סדרם המקורי.
List<CommentatorGroup> buildCommentatorGroups(
  Map<String, List<String>> eras,
  List<String> availableCommentators, {
  List<String> baseCommentators = const [],
  Map<String, int> deathYears = const {},
  Map<String, Set<LinkTargetIdentity>> targetsByTitle = const {},
}) {
  final known = <String>{
    ...?eras['תורה שבכתב'],
    ...?eras['חז"ל'],
    ...?eras['גאונים'],
    ...?eras['ראשונים'],
    ...?eras['אחרונים'],
    ...?eras['מחברי זמננו'],
  };

  final others = (eras['מפרשים נוספים'] ?? [])
      .toSet()
      .union(
        availableCommentators.where((c) => !known.contains(c)).toList().toSet(),
      )
      .toList();

  List<String> promote(List<String> commentators) =>
      _promoteBase(commentators, baseCommentators);

  final groups = [
    CommentatorGroup(
      title: 'תורה שבכתב',
      commentators: promote(eras['תורה שבכתב'] ?? const []),
    ),
    CommentatorGroup(
      title: 'חז"ל',
      commentators: promote(eras['חז"ל'] ?? const []),
    ),
    CommentatorGroup(
      title: 'גאונים',
      commentators: promote(eras['גאונים'] ?? const []),
    ),
    CommentatorGroup(
      title: 'ראשונים',
      commentators: promote(eras['ראשונים'] ?? const []),
    ),
    CommentatorGroup(
      title: 'אחרונים',
      commentators: promote(eras['אחרונים'] ?? const []),
    ),
    CommentatorGroup(
      title: 'מחברי זמננו',
      commentators: promote(eras['מחברי זמננו'] ?? const []),
    ),
    CommentatorGroup(title: 'שאר מפרשים', commentators: promote(others)),
  ];

  return _anchorNotesAfterBase([
    for (final group in groups)
      CommentatorGroup(
        title: group.title,
        commentators: group.commentators,
        deathYears: deathYears,
        targetsByTitle: targetsByTitle,
      ),
  ]);
}

/// ממיין את אפשרויות הבחירה בתוך כל דור, בלי לשנות את הבחירה השמורה.
List<CommentatorGroup> orderCommentatorGroups(
  List<CommentatorGroup> groups,
  BookSortOrder order, {
  Map<String, int>? deathYears,
}) {
  if (order == BookSortOrder.catalog) return groups;
  return _anchorNotesAfterBase([
    for (final group in groups)
      group.copyWith(
        commentators: orderBooks(
          group.commentators,
          order: order,
          titleOf: (title) => title,
          deathYearOf: (title) => (deathYears ?? group.deathYears)[title],
        ),
      ),
  ]);
}

/// ספר "הערות על XX" מוצב מיד אחרי XX ובאותה קבוצת דור.
/// כשספר הבסיס אינו זמין, ספר ההערות נשאר במקומו.
List<CommentatorGroup> _anchorNotesAfterBase(List<CommentatorGroup> groups) {
  final allCommentators = <String>{
    for (final g in groups) ...g.commentators,
  };

  final notesByBase = <String, List<String>>{};
  for (final c in allCommentators) {
    final base = notesBookBaseTitle(c);
    if (base != null && allCommentators.contains(base)) {
      (notesByBase[base] ??= []).add(c);
    }
  }
  if (notesByBase.isEmpty) return groups;
  for (final notes in notesByBase.values) {
    notes.sort();
  }

  final relocated = notesByBase.values.expand((n) => n).toSet();

  void addWithNotes(String commentator, List<String> out) {
    out.add(commentator);
    for (final note in notesByBase[commentator] ?? const <String>[]) {
      addWithNotes(note, out);
    }
  }

  final result = <CommentatorGroup>[];
  for (final g in groups) {
    final ordered = <String>[];
    for (final c in g.commentators) {
      if (relocated.contains(c)) continue; // יתווסף מיד אחרי הבסיס שלו
      addWithNotes(c, ordered);
    }
    result.add(g.copyWith(commentators: ordered));
  }
  return result;
}

/// מקדים את המפרשים הבסיסיים לראש הקבוצה (בסדר [base]), ושאר המפרשים אחריהם
/// בסדר המקורי. אם אין מפרשים בסיסיים בקבוצה - מוחזרת הרשימה ללא שינוי.
List<String> _promoteBase(List<String> commentators, List<String> base) {
  if (base.isEmpty || commentators.isEmpty) return commentators;

  final commentatorsSet = commentators.toSet();
  final baseInGroup = base
      .where(commentatorsSet.contains)
      .toList(); // לפי סדר position
  if (baseInGroup.isEmpty) return commentators;

  final baseSet = baseInGroup.toSet();
  final rest = commentators.where((c) => !baseSet.contains(c)).toList();
  return [...baseInGroup, ...rest];
}

/// סדר הקריאה של מפרשי ברירת המחדל (issue #7781): לפי דורות כמו בקבוצות
/// הבחירה, ובתוך דור לפי שנת פטירה. מפרש שאין לו שנה ידועה נשאר במקומו
/// (סדר ה-`position`), ורק בעלי שנה מתחלפים ביניהם. ה-`position` עצמו
/// ממשיך לקבוע את עמודות צורת הדף.
List<String> orderDefaultCommentatorsForReading(
  List<String> titles,
  Map<String, List<String>> eras, {
  Map<String, int> deathYears = const {},
}) {
  int eraOf(String title) {
    final index = _eraOrder.indexWhere(
      (era) => eras[era]?.contains(title) == true,
    );
    return index < 0 ? _eraOrder.length : index;
  }

  return [
    for (var era = 0; era <= _eraOrder.length; era++)
      ..._byDeathYearInPlace([
        for (final title in titles)
          if (eraOf(title) == era) title,
      ], deathYears),
  ];
}

const _eraOrder = [
  'תורה שבכתב',
  'חז"ל',
  'גאונים',
  'ראשונים',
  'אחרונים',
  'מחברי זמננו',
];

List<String> _byDeathYearInPlace(
  List<String> group,
  Map<String, int> deathYears,
) {
  final dated = group.where(deathYears.containsKey).toList()
    ..sort((a, b) {
      final byYear = deathYears[a]!.compareTo(deathYears[b]!);
      return byYear != 0
          ? byYear
          : group.indexOf(a).compareTo(group.indexOf(b));
    });
  final next = dated.iterator;
  return [
    for (final title in group)
      deathYears.containsKey(title) && next.moveNext() ? next.current : title,
  ];
}

/// בונה קבוצות דורות ומצרף שנים מוכרות לפי מקורו של כל מפרש.
/// [chronologySources] מאפשר להעביר למיון מקורות שאומתו בנפרד מקביעת הדור.
Future<List<CommentatorGroup>> groupCommentatorsByEra(
  List<String> commentators, {
  BookSource source = BookSource.official,
  Map<String, BookSource> sourceByTitle = const {},
  Map<String, BookSource>? chronologySources,
  Map<String, Set<LinkTargetIdentity>> targetsByTitle = const {},
  List<String> baseCommentators = const [],
  BookSortOrder sortOrder = BookSortOrder.catalog,
  BookChronologyRepository? chronologyRepository,
}) async {
  final eras = await splitByEra(
    commentators,
    source: source,
    sourceByTitle: sourceByTitle,
  );
  // הסדר הקיים והמיון לפי שם אינם זקוקים למיפוי המחברים או לביוגרפיות.
  final deathYears = sortOrder == BookSortOrder.chronological
      ? await (chronologyRepository ?? BookChronologyRepository.instance)
            .forCommentators(
              commentators,
              sourceByTitle: chronologySources ?? sourceByTitle,
            )
      : const <String, int>{};
  return buildCommentatorGroups(
    eras,
    commentators,
    baseCommentators: baseCommentators,
    deathYears: deathYears,
    targetsByTitle: targetsByTitle,
  );
}
