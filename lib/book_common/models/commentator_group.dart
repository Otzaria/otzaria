import 'package:equatable/equatable.dart';

/// כותרת המפרש הוירטואלי המכיל את הערות השוליים ה-inline של הספר.
const String kNotesCommentatorTitle = 'הערות';

class CommentatorGroup extends Equatable {
  final String title;
  final List<String> commentators;
  final Map<String, int> deathYears;

  const CommentatorGroup({
    required this.title,
    required this.commentators,
    this.deathYears = const {},
  });

  CommentatorGroup copyWith({
    String? title,
    List<String>? commentators,
  }) {
    return CommentatorGroup(
      title: title ?? this.title,
      commentators: commentators ?? this.commentators,
      deathYears: deathYears,
    );
  }

  @override
  List<Object?> get props => [title, commentators, deathYears];

  /// Helper method to find commentator group by title
  static CommentatorGroup groupByTitle(
    List<CommentatorGroup> groups,
    String title,
  ) => groups.firstWhere(
    (g) => g.title == title,
    orElse: () => const CommentatorGroup(title: '', commentators: []),
  );
}
