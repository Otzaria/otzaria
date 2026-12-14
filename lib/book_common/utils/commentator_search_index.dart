import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/links.dart';

/// חיפוש בשמות מפרשים במנוע של חיפוש הכותרות בספרייה: מתעלם מגרשיים וממקפים,
/// סלחני לטעות כתיב, מתאים מילים בכל סדר, ומכיר כינויים ("ר"ח ב"ק").
class CommentatorSearchIndex {
  /// [aliasesOf] מחזיר רשימת כינויים מנורמלים לכל ספר יעד של הכותרת.
  CommentatorSearchIndex(
    Iterable<String> titles, {
    required Iterable<List<String>> Function(String title) aliasesOf,
  }) : _titles = titles.toSet().toList(growable: false) {
    _index = PreparedBookSearchIndex([
      for (var i = 0; i < _titles.length; i++)
        for (final aliases in aliasesOf(_titles[i]))
          BookSearchEntry(
            index: i,
            title: _titles[i],
            author: '',
            topics: '',
            acronyms: aliases,
          ),
    ]);
  }

  /// אוסף את הכינויים של הספרים המקושרים בפועל לכל כותרת.
  factory CommentatorSearchIndex.forGroups(
    Iterable<CommentatorGroup> groups, {
    required AcronymsCache acronyms,
  }) {
    final targetsByTitle = <String, Set<LinkTargetIdentity>>{};
    for (final group in groups) {
      for (final title in group.commentators) {
        (targetsByTitle[title] ??= {}).addAll(
          group.targetsByTitle[title] ?? const {},
        );
      }
    }
    return CommentatorSearchIndex(
      targetsByTitle.keys,
      aliasesOf: (title) sync* {
        final targets = targetsByTitle[title]!;
        if (targets.isEmpty) {
          yield bookAliasesForTitle(null, title, acronyms.aliasRules);
        }
        for (final target in targets) {
          yield acronyms.aliasesForLinkedBook(
            target.source,
            target.bookId,
            title,
          );
        }
      },
    );
  }

  final List<String> _titles;
  late final PreparedBookSearchIndex _index;

  /// המפרשים התואמים ל-[rawQuery]. `null` — אין בשאילתה מילים, ולכן אין סינון.
  Set<String>? match(String rawQuery) {
    final query = BookSearchQuery.parse(rawQuery, sortByRatio: false);
    if (query.queryWords.isEmpty) return null;
    return {for (final i in _index.search(query).indices) _titles[i]};
  }
}
