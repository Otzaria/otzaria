part of 'user_content_importer.dart';

/// בצמד-שורות, כל `anchorStart` שונה הוא רשומה נפרדת; רשומה חסרת-עוגן (הצד
/// ההפוך של צמד דו-כיווני) נבלעת במעוגנת ומשלימה לה heRef.
@visibleForTesting
List<UserLinkRecord> mergeUserLinks(List<UserLinkRecord> links) {
  final groups = <String, List<UserLinkRecord>>{};
  for (final link in links) {
    final key = [
      link.sourceIsUserBook,
      link.sourceCategoryId,
      link.sourceTitle,
      link.sourceLineIndex,
      link.targetIsUserBook,
      link.targetCategoryId,
      link.targetTitle,
      link.targetLineIndex,
      link.connectionType,
      link.sourceDb,
      link.targetDb,
    ].join('|');
    (groups[key] ??= []).add(link);
  }
  return [for (final group in groups.values) ..._mergeLinkGroup(group)];
}

List<UserLinkRecord> _mergeLinkGroup(List<UserLinkRecord> group) {
  if (group.length == 1) return group;
  final anchored = <int, UserLinkRecord>{};
  UserLinkRecord? plain;
  for (final link in group) {
    final start = link.anchorStart;
    if (start == null) {
      if (plain == null || _linkRichness(link) > _linkRichness(plain)) {
        plain = link;
      }
    } else if (anchored[start] == null ||
        _linkRichness(link) > _linkRichness(anchored[start]!)) {
      anchored[start] = link;
    }
  }
  if (anchored.isEmpty) return [plain!];
  final starts = anchored.keys.toList()..sort();
  return [
    for (final start in starts)
      // מה שיש ברשומה חסרת-העוגן ואין במעוגנת (heRef, קצות טווח) שווה
      // לתצוגה גם בה, ואובד אילו היא הייתה פשוט נזרקת.
      plain == null
          ? anchored[start]!
          : anchored[start]!.fillMissingFrom(plain),
  ];
}

/// כמה שדות-תצוגה אופציונליים הרשומה נושאת — מכריע בין שתי רשומות שקולות.
int _linkRichness(UserLinkRecord link) => [
  link.targetRef,
  link.anchorEnd,
  link.anchorLabel,
  link.sourceLineIndexEnd,
  link.targetLineIndexEnd,
  link.targetRefEnd,
].where((value) => value != null).length;
