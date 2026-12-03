import 'package:flutter/foundation.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';

@immutable
class SearchResultsPrintSource {
  const SearchResultsPrintSource({
    required this.identity,
    required this.protection,
    required this.profile,
  });

  final String identity;
  final BookProtection protection;
  final TextDisplayProfile profile;
}

@immutable
class SearchResultsPrintEntry {
  SearchResultsPrintEntry({
    required this.sourceIdentity,
    required this.segment,
    required this.isPdf,
    required this.protection,
    required List<PrintBlock> blocks,
  }) : blocks = List.unmodifiable(blocks);

  final String sourceIdentity;
  final BigInt segment;
  final bool isPdf;
  final BookProtection protection;
  final List<PrintBlock> blocks;

  int get characterCount => blocks.fold(
    2 * (blocks.length - 1),
    (count, block) => count + block.text.length,
  );
}
