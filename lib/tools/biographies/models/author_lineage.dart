import 'package:otzaria/tools/biographies/models/biography.dart';

/// The kind of link between the author and a person in the diagram.
enum LineageKind { study, family, marriage }

/// A person drawn above or below the author.
class LineagePerson {
  const LineagePerson({
    required this.biography,
    required this.kind,
    required this.role,
  });

  final Biography biography;
  final LineageKind kind;

  /// What the person is to the author: "רבו", "בנו".
  final String role;
}

/// The author's place between the generation before and the one after.
class AuthorLineage {
  const AuthorLineage({
    required this.author,
    required this.above,
    required this.below,
  });

  final Biography author;
  final List<LineagePerson> above;
  final List<LineagePerson> below;

  bool get hasRelations => above.isNotEmpty || below.isNotEmpty;

  /// Gregorian year of death that makes a person contemporary.
  static const int _contemporaryDeath = 1941;
  static const int _contemporaryBirth = 1890;
  static const String _contemporaryEra = 'acharonei_zmanenu';

  static const Map<String, (bool, LineageKind)> _family = {
    'אביו': (true, LineageKind.family),
    'חותנו': (true, LineageKind.marriage),
    'חמיו': (true, LineageKind.marriage),
    'בנו': (false, LineageKind.family),
    'חתנו': (false, LineageKind.marriage),
  };

  /// Who taught a contemporary is often claimed without a solid source, and
  /// the bundle does not say how well a claim is sourced, so a teacher–student
  /// link with a contemporary is not drawn. Family links are.
  static bool isContemporary(Biography person) {
    final died = person.died?.gregorianYear;
    if (died != null) return died >= _contemporaryDeath;
    if (person.era == _contemporaryEra) return true;
    final born = person.born?.gregorianYear;
    return born != null && born >= _contemporaryBirth;
  }

  /// Builds the lineage of [author] from the relations that point to another
  /// entry of the bundle. Relations given by name only are left out.
  factory AuthorLineage.of(Biography author, Iterable<Biography> entries) {
    final byId = {for (final entry in entries) entry.id: entry};
    final above = <LineagePerson>[];
    final below = <LineagePerson>[];
    final seen = <String>{author.id};

    void add(
      List<LineagePerson> target,
      RelatedPerson related,
      LineageKind kind,
      String role,
    ) {
      final person = byId[related.ref];
      if (person == null) return;
      if (kind == LineageKind.study &&
          (isContemporary(author) || isContemporary(person))) {
        return;
      }
      if (!seen.add(person.id)) return;
      target.add(LineagePerson(biography: person, kind: kind, role: role));
    }

    for (final teacher in author.teachers) {
      add(above, teacher, LineageKind.study, 'רבו');
    }
    for (final relative in author.family) {
      final relation = relative.relation?.trim();
      if (_family[relation] case (final isAbove, final kind)) {
        add(isAbove ? above : below, relative, kind, relation!);
      }
    }
    for (final student in author.students) {
      add(below, student, LineageKind.study, 'תלמידו');
    }
    return AuthorLineage(author: author, above: above, below: below);
  }
}
