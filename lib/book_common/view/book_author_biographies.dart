import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/tools/biographies/models/biographies_bundle.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/models/catalog_author.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// Structured author details within the book dialog. The full biography,
/// including its source material, belongs in the biographies tool.
class BookAuthorBiographies extends StatelessWidget {
  const BookAuthorBiographies({
    super.key,
    required this.authors,
    required this.openBiography,
  });

  final List<CatalogAuthor> authors;
  final ValueChanged<String> openBiography;

  @override
  Widget build(BuildContext context) {
    return DetailsCard(
      title: 'על המחבר',
      icon: OtzariaIcons.person_24_regular,
      children: [
        for (final author in authors)
          if (author.biography case final Biography bio)
            ExpansionTile(
              key: ValueKey(bio.id),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsetsDirectional.only(
                bottom: AppTokens.spaceSM,
              ),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(author.fullName),
              subtitle: _years(context, author),
              children: [
                if (bio.knownAs.isNotEmpty)
                  DetailsInfoSection(
                    title: 'כינויים',
                    value: bio.knownAs.join(', '),
                    block: true,
                  ),
                if (bio.eraLabel case final String era)
                  DetailsInfoSection(title: 'תקופה', value: era),
                if (bio.region.isNotEmpty)
                  DetailsInfoSection(
                    title: 'אזור',
                    value: bio.region.join(', '),
                  ),
                if (bio.works.isNotEmpty)
                  DetailsInfoSection(
                    title: 'מחיבוריו',
                    value: bio.works
                        .take(3)
                        .map((work) => work.title)
                        .join(', '),
                    block: true,
                  ),
                ActionButton.ghost(
                  text: 'לביוגרפיה המלאה',
                  onPressed: () => openBiography(bio.id),
                ),
              ],
            )
          else
            Padding(
              key: ValueKey(author.identity),
              padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSM),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    author.fullName,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (_years(context, author) case final Widget years) years,
                ],
              ),
            ),
        if (authors.any((author) => author.display != null))
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppTokens.spaceSM),
            child: DetailsText(AuthorDisplayDetails.sourceCredit),
          ),
        if (authors.any((author) => author.biography != null))
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppTokens.spaceSM),
            child: DetailsText(BiographiesBundle.authorCredit),
          ),
      ],
    );
  }

  Widget? _years(BuildContext context, CatalogAuthor author) {
    if (author.display?.years case final String years) {
      return Text('[$years]', style: Theme.of(context).textTheme.bodySmall);
    }
    final bio = author.biography;
    if (bio == null) return null;
    final born = bio.born?.hebrew;
    final died = bio.died?.hebrew;
    final years = switch ((born, died)) {
      (final String start, final String end) => '$start – $end',
      (final String start, null) => 'נולד: $start',
      (null, final String end) => 'נפטר: $end',
      (null, null) => null,
    };
    if (years == null) return null;
    return author.display == null
        ? Text(years)
        : Text('[$years]', style: Theme.of(context).textTheme.bodySmall);
  }
}
