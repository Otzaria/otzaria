import 'dart:io';

import 'package:otzaria/book_aliases/book_aliases.dart';

/// כללי הכינויים של SeforimAcronymizer (`AliasRules`), כפי שהם מגיעים ל-seforim.db.
BookAliasRules fixtureAliasRules() => _rules ??= BookAliasRules.fromRows([
  for (final fields in _rows('alias_rules.tsv'))
    (
      id: int.parse(fields[0]),
      kind: fields[1],
      pattern: fields[2],
      replacement: fields.length > 3 ? fields[3] : '',
    ),
]);

BookAliasRules? _rules;

/// וקטורי הבדיקה המשותפים לאפליקציה ולאתר (`data/alias_rules_cases.tsv`):
/// כותרת מנורמלת והכינויים הנגזרים ממנה, לפי סדר המנוע.
List<(String title, List<String> aliases)> aliasRuleCases() => [
  for (final fields in _rows('alias_rules_cases.tsv'))
    (
      fields[0],
      fields.length < 2 || fields[1].isEmpty ? const [] : fields[1].split('|'),
    ),
];

Iterable<List<String>> _rows(String name) =>
    File('test/fixtures/book_aliases/$name')
        .readAsLinesSync()
        .where((l) => l.isNotEmpty && !l.startsWith('#'))
        .map((l) => l.split('\t'));
