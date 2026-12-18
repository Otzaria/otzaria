import 'package:otzaria/tools/biographies/models/biography.dart';

/// The kind of link between the author and a person in the diagram.
enum LineageKind { study, family, marriage }

/// A person drawn above or below the author.
class LineagePerson {
  const LineagePerson({
    required this.name,
    required this.kind,
    required this.role,
    this.biography,
  });

  /// The name as the bundle gives it: the entry's name when there is one.
  final String name;

  /// The person's own entry, when the relation points to one.
  final Biography? biography;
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

  /// A kinship word that opens a name given without an entry ("אביו רבי
  /// משה גינז"): the same person is often listed again under that kinship.
  static final RegExp _kinship = RegExp(
    r'^(אביו|אחיו|בנו|גיסו|דודו|חותנו|חמיו|חתנו|סבו)\s+',
  );

  static const Map<String, (bool, LineageKind)> _family = {
    'אביו': (true, LineageKind.family),
    'חותנו': (true, LineageKind.marriage),
    'חמיו': (true, LineageKind.marriage),
    'בנו': (false, LineageKind.family),
    'חתנו': (false, LineageKind.marriage),
  };

  /// Builds the lineage of [author] from its relations. A relation that
  /// points to another entry of the bundle is drawn with that entry; one given
  /// by name only is drawn by its name.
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
      final name = person?.name ?? related.name.trim();
      if (name.isEmpty) return;
      if (!seen.add(person?.id ?? 'name:${name.replaceFirst(_kinship, '')}')) {
        return;
      }
      target.add(
        LineagePerson(name: name, biography: person, kind: kind, role: role),
      );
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
