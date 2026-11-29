import 'biography.dart';

/// An editorial display record, linked by the exact official catalog name.
/// [sourceKey] identifies the person in the supplied source, not a search term.
class AuthorDisplayDetails {
  const AuthorDisplayDetails({
    required this.fullName,
    required this.sourceKey,
    this.years,
  });

  static const sourceCredit =
      'שמות המחברים ושנות חייהם: השמועה ממקורה — Bshlomecha';

  final String fullName;
  final String sourceKey;
  final String? years;
}

/// Keeps the catalog identity and biography ID separate from display wording.
class CatalogAuthor {
  const CatalogAuthor({
    required this.catalogName,
    this.biography,
    this.display,
  }) : assert(biography != null || display != null);

  final String catalogName;
  final Biography? biography;
  final AuthorDisplayDetails? display;

  String get fullName => display?.fullName ?? biography!.fullName;

  String get identity => biography != null
      ? 'biography:${biography!.id}'
      : 'source:${display!.sourceKey}';
}
