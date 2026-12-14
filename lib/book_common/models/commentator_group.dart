import 'package:equatable/equatable.dart';
import 'package:otzaria/models/links.dart';

/// כותרת המפרש הוירטואלי המכיל את הערות השוליים ה-inline של הספר.
const String kNotesCommentatorTitle = 'הערות';

class CommentatorGroup extends Equatable {
  final String title;
  final List<String> commentators;
  final Map<String, int> deathYears;

  /// מזהי הספרים המקושרים בפועל תחת כל כותרת מוצגת.
  final Map<String, Set<LinkTargetIdentity>> targetsByTitle;

  const CommentatorGroup({
    required this.title,
    required this.commentators,
    this.deathYears = const {},
    this.targetsByTitle = const {},
  });

  CommentatorGroup copyWith({
    String? title,
    List<String>? commentators,
    Map<String, int>? deathYears,
  }) {
    return CommentatorGroup(
      title: title ?? this.title,
      commentators: commentators ?? this.commentators,
      deathYears: deathYears ?? this.deathYears,
      targetsByTitle: targetsByTitle,
    );
  }

  @override
  List<Object?> get props => [
    title,
    commentators,
    deathYears,
    targetsByTitle,
  ];

  /// Helper method to find commentator group by title
  static CommentatorGroup groupByTitle(
    List<CommentatorGroup> groups,
    String title,
  ) => groups.firstWhere(
    (g) => g.title == title,
    orElse: () => const CommentatorGroup(title: '', commentators: []),
  );
}
