import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/book_name_match.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tools/biographies/data/author_biography_links.dart';
import 'package:otzaria/tools/biographies/data/biographies_codec.dart';
import 'package:otzaria/tools/biographies/models/biographies_bundle.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:path/path.dart' as p;

/// Data layer of the biographies tool.
///
/// The bundle comes from the copy the library update downloaded to the data
/// root, or else from the copy packed into the app at build time, so it works
/// offline right after installation. A downloaded copy that cannot be read
/// (corrupt, or a newer format) falls back to the packed one.
class BiographiesRepository {
  /// Like `DictionaryLookupRepository`: a singleton used by the screens, with
  /// a constructor for injecting other sources in tests.
  static final BiographiesRepository instance = BiographiesRepository();

  static const String bundledAssetKey = 'assets/bio/biographies-app.json.gz';

  final Future<String> Function() _updatedPathProvider;
  final Future<ByteData> Function(String key) _loadAsset;
  final Future<List<Book>> Function() _libraryBooks;

  Future<BiographiesBundle>? _loading;
  Future<Map<String, String>>? _bundledAuthorLinks;

  BiographiesRepository({
    Future<String> Function()? updatedPathProvider,
    Future<ByteData> Function(String key)? loadAsset,
    Future<List<Book>> Function()? libraryBooks,
  }) : _updatedPathProvider =
           updatedPathProvider ?? AppPaths.getBiographiesPath,
       _loadAsset = loadAsset ?? rootBundle.load,
       _libraryBooks =
           libraryBooks ??
           (() async => (await DataRepository.instance.library).getAllBooks());

  /// Loads the bundle once; repeated (also concurrent) calls share the Future.
  ///
  /// Throws [StateError] when no source has a readable bundle.
  Future<BiographiesBundle> loadBundle() => _loading ??= _load();

  /// All entries, in the bundle's order (by era, then by year).
  Future<List<Biography>> loadAll() async => (await loadBundle()).entries;

  /// Resolves only explicitly mapped names from the official catalog.
  /// A mapping to an entry missing from the installed bundle is ignored.
  Future<Map<String, Biography>> forCatalogAuthors(
    Iterable<String> names,
  ) async {
    final links = await _loadAuthorLinks();
    final ids = {
      for (final name in names)
        if (links[name] case final String id) name: id,
    };
    if (ids.isEmpty) return const {};
    final requestedIds = ids.values.toSet();
    final entries = {
      for (final entry in (await loadBundle()).entries)
        if (requestedIds.contains(entry.id)) entry.id: entry,
    };
    return {
      for (final item in ids.entries)
        if (entries[item.value] case final Biography entry) item.key: entry,
    };
  }

  /// Books of the official library by title, leaving out a title that
  /// several of them share.
  Future<Map<String, Book>> libraryBooksByTitle() async {
    final byTitle = <String, Book?>{};
    for (final book in await _libraryBooks()) {
      if (!book.isOfficialLibraryBook) continue;
      byTitle[book.title] = byTitle.containsKey(book.title) ? null : book;
    }
    return {
      for (final MapEntry(:key, :value) in byTitle.entries) key: ?value,
    };
  }

  /// The library book of [work]: the first of its mapped titles found in
  /// [booksByTitle]. A work without a mapping has none.
  static Book? bookForWork(BiographyWork work, Map<String, Book> booksByTitle) {
    for (final title in work.books) {
      if (booksByTitle[title] case final Book book) return book;
    }
    return null;
  }

  Future<Map<String, String>> _loadAuthorLinks() async {
    try {
      final path = await _updatedPathProvider();
      final file = File(p.join(p.dirname(path), AuthorBiographyLinks.fileName));
      if (await file.exists()) {
        return AuthorBiographyLinks.decode(await file.readAsString());
      }
    } catch (e) {
      debugPrint('[Biographies] downloaded author mapping unreadable: $e');
    }
    return _bundledAuthorLinks ??= _loadBundledAuthorLinks();
  }

  Future<Map<String, String>> _loadBundledAuthorLinks() async {
    try {
      final data = await _loadAsset(AuthorBiographyLinks.assetKey);
      return AuthorBiographyLinks.decode(
        utf8.decode(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        ),
      );
    } catch (_) {
      return const {};
    }
  }

  Future<BiographiesBundle> _load() async {
    try {
      final updated = File(await _updatedPathProvider());
      if (await updated.exists()) {
        try {
          return await compute(
            BiographiesCodec.decode,
            await updated.readAsBytes(),
          );
        } catch (e) {
          debugPrint('[Biographies] downloaded bundle unreadable: $e');
        }
      }
      final ByteData data;
      try {
        data = await _loadAsset(bundledAssetKey);
      } catch (_) {
        throw StateError('נתוני הביוגרפיות אינם זמינים');
      }
      return await compute(
        BiographiesCodec.decode,
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (_) {
      // A failure is not cached: the next attempt retries (for example after
      // the update downloaded the file).
      _loading = null;
      rethrow;
    }
  }

  /// מסנן שמות, כינויים וחיבורים בדירוג הרגיל, ואחריהם בכתיב חלופי.
  /// משותף למסך ולתוספים כדי לשמור על אותו סדר.
  static List<Biography> filter(List<Biography> entries, String query) {
    query = _normalize(query.trim());
    if (query.isEmpty) return entries;

    // Built once per call, not in every comparison of the sort.
    final wholeWordPattern = RegExp('(^|\\s)${RegExp.escape(query)}(\$|\\s)');
    final titleVariant = _cohenVariantPhrase(query);
    final spellingQuery = _withoutQuotes(query);
    final spellingWords = spellingQuery
        .split(_spellingWordSeparators)
        .where((word) => word.isNotEmpty)
        .toList();
    final spellingPattern = RegExp(
      '(^|\\s)${RegExp.escape(spellingQuery)}(\$|\\s)',
    );

    int spellingMatchRank(String name) => _spellingMatchRank(
      name,
      spellingQuery,
      spellingWords,
      spellingPattern,
    );

    final ranked = <_RankedBiography>[];
    final variants = <_RankedBiography>[];
    final spellingVariants = <_RankedBiography>[];
    for (final bio in entries) {
      final names = _normalizedNames[bio] ??= [
        _normalize(bio.name),
        for (final alias in bio.knownAs) _normalize(alias),
      ];
      // A match on the name ranks before an equal match on another name, but
      // an exact other name ("הרמב"ם") ranks before a partial match on a name.
      var rank =
          _matchRank(names.first, query, wholeWordPattern, titleVariant) * 2;
      for (var i = 1; i < names.length; i++) {
        final aliasRank =
            _matchRank(names[i], query, wholeWordPattern, titleVariant) * 2 + 1;
        if (aliasRank < rank) rank = aliasRank;
      }
      if (rank < _titleVariantRank * 2) {
        ranked.add(_RankedBiography(bio, rank));
      } else if (rank < _noMatch * 2) {
        variants.add(_RankedBiography(bio, rank));
      } else {
        // Only without a name match: a work title ranks after every name.
        final works = _normalizedWorks[bio] ??= [
          for (final work in bio.works) _normalize(work.title),
        ];
        var workRank = _noMatch;
        for (final work in works) {
          final r = _matchRank(work, query, wholeWordPattern, null);
          if (r < workRank) workRank = r;
        }
        if (workRank < _noMatch) {
          variants.add(_RankedBiography(bio, _noMatch * 2 + workRank));
        } else if (spellingWords.isNotEmpty) {
          var spellingRank = _noMatch * 3;
          for (var i = 0; i < names.length; i++) {
            final match = spellingMatchRank(names[i]);
            if (match == _noMatch) continue;
            final rank = match * 2 + (i == 0 ? 0 : 1);
            if (rank < spellingRank) spellingRank = rank;
          }
          if (spellingRank == _noMatch * 3) {
            for (final work in works) {
              final match = spellingMatchRank(work);
              if (match == _noMatch) continue;
              final rank = _noMatch * 2 + match;
              if (rank < spellingRank) spellingRank = rank;
            }
          }
          if (spellingRank < _noMatch * 3) {
            spellingVariants.add(_RankedBiography(bio, spellingRank));
          }
        }
      }
    }

    int compare(_RankedBiography a, _RankedBiography b) {
      final rankCompare = a.rank.compareTo(b.rank);
      if (rankCompare != 0) return rankCompare;
      return a.bio.name.compareTo(b.bio.name);
    }

    // List.sort is unstable for ties. Keep the original matches sorted alone.
    ranked.sort(compare);
    variants.sort(compare);
    spellingVariants.sort(compare);
    return [
      for (final r in ranked) r.bio,
      for (final r in variants) r.bio,
      for (final r in spellingVariants) r.bio,
    ];
  }

  static const int _titleVariantRank = 4;
  static const int _noMatch = 5;

  /// The name and other names after [_normalize], kept between keystrokes.
  static final _normalizedNames = Expando<List<String>>();
  static final _normalizedWorks = Expando<List<String>>();

  static const _wordSeparator = r'''[^\p{L}\p{M}\p{N}"']''';
  static final _wordSeparators = RegExp('$_wordSeparator+', unicode: true);
  static final _spellingWordSeparators = RegExp(r'[\s־-]+');

  // An explicit הכהן in the query remains specific to that spelling.
  static RegExp? _cohenVariantPhrase(String query) {
    if (!query.contains('כהן')) return null;
    final words = query.split(_wordSeparators).where((word) => word.isNotEmpty);
    if (words.length < 2 || !words.contains('כהן')) return null;
    final phrase = words
        .map((word) => word == 'כהן' ? 'ה?כהן' : RegExp.escape(word))
        .join('$_wordSeparator+');
    return RegExp(
      '(?:^|$_wordSeparator)$phrase(?:\$|$_wordSeparator)',
      unicode: true,
    );
  }

  /// Lower is closer: exact < starts with < whole word < contains < alternate title.
  static int _matchRank(
    String name,
    String query,
    RegExp wholeWordPattern,
    RegExp? titleVariant,
  ) {
    if (name == query) return 0;
    if (name.startsWith(query)) return 1;
    // A whole-word match is also a contains match; most names have neither.
    if (!name.contains(query)) {
      if (titleVariant != null &&
          name.contains('כהן') &&
          titleVariant.hasMatch(name)) {
        return _titleVariantRank;
      }
      return _noMatch;
    }
    return wholeWordPattern.hasMatch(name) ? 2 : 3;
  }

  static int _spellingMatchRank(
    String name,
    String query,
    List<String> queryWords,
    RegExp wholeWordPattern,
  ) {
    name = _withoutQuotes(name);
    final rank = _matchRank(name, query, wholeWordPattern, null);
    if (rank < _noMatch) return rank;
    final words = name
        .split(_spellingWordSeparators)
        .where((word) => word.isNotEmpty)
        .toList();
    for (var start = 0; start <= words.length - queryWords.length; start++) {
      var matches = true;
      for (var i = 0; i < queryWords.length; i++) {
        final word = words[start + i];
        final queryWord = queryWords[i];
        if (word == queryWord) continue;
        // Reuse the library's guarded vowel-letter rule, not its alternative
        // title endings or general typo matching: those can change a person.
        if (word.length == queryWord.length ||
            !isBookTitleSpellingVariant(word, queryWord)) {
          matches = false;
          break;
        }
      }
      if (matches) return _titleVariantRank;
    }
    return _noMatch;
  }

  static String _withoutQuotes(String text) =>
      text.replaceAll('"', '').replaceAll("'", '');

  /// Hebrew geresh and gershayim match their ASCII look-alikes.
  static String _normalize(String text) =>
      text.replaceAll('״', '"').replaceAll('׳', "'");
}

/// An entry with its match rank, computed once before sorting.
class _RankedBiography {
  final Biography bio;
  final int rank;

  const _RankedBiography(this.bio, this.rank);
}
