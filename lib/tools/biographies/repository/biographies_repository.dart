import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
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
class BiographiesRepository extends ChangeNotifier {
  /// Like `DictionaryLookupRepository`: a singleton used by the screens, with
  /// a constructor for injecting other sources in tests.
  static final BiographiesRepository instance = BiographiesRepository();

  static const String bundledAssetKey = 'assets/bio/biographies-app.json.gz';

  final Future<String> Function() _updatedPathProvider;
  final Future<ByteData> Function(String key) _loadAsset;
  final Future<List<Book>> Function()? _libraryBooks;

  Future<BiographiesBundle>? _loading;
  int _revision = 0;
  int get revision => _revision;
  int _catalogAuthorRevision = 0;

  /// משתנה בהתקנת חבילת ביוגרפיות או מיפוי מחברים.
  int get catalogAuthorRevision => _catalogAuthorRevision;

  Future<Map<String, String>>? _bundledAuthorLinks;
  Future<Map<String, String>>? _authorLinks;

  BiographiesRepository({
    Future<String> Function()? updatedPathProvider,
    Future<ByteData> Function(String key)? loadAsset,
    this._libraryBooks,
  }) : _updatedPathProvider =
           updatedPathProvider ?? AppPaths.getBiographiesPath,
       _loadAsset = loadAsset ?? rootBundle.load;

  /// Loads the bundle once; repeated (also concurrent) calls share the Future.
  ///
  /// Throws [StateError] when no source has a readable bundle.
  Future<BiographiesBundle> loadBundle() => _loading ??= _load(_revision);

  /// Called after the downloader has replaced the file in the data directory.
  void invalidateBundle() {
    _loading = null;
    _authorLinks = null;
    _revision++;
    _catalogAuthorRevision++;
    notifyListeners();
  }

  /// מסמן שמיפוי המחברים של הקטלוג הוחלף.
  void invalidateAuthorLinks() {
    _authorLinks = null;
    _catalogAuthorRevision++;
  }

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

  /// שנת פטירה לכל מחבר ממופה, בלי לשמור את החבילה שלא לצורך.
  /// [yearOf] חייבת להיות פונקציה סטטית או עליונה כדי להעבירה ל-isolate.
  Future<Map<String, int>> catalogAuthorYears(
    int? Function(Biography biography) yearOf,
  ) async {
    final links = await _loadAuthorLinks();
    if (links.isEmpty) return const {};
    final years = switch (_loading) {
      final loading? => _yearsOf(await loading, yearOf),
      null => await _readBundle(_decodeYears(yearOf)),
    };
    return {
      for (final MapEntry(:key, :value) in links.entries)
        if (years[value] case final int year) key: year,
    };
  }

  static Map<String, int> _yearsOf(
    BiographiesBundle bundle,
    int? Function(Biography biography) yearOf,
  ) => {
    for (final entry in bundle.entries)
      if (yearOf(entry) case final int year) entry.id: year,
  };

  // הלכידה מוגבלת ל-[yearOf] כדי לא להעביר את המאגר ל-isolate.
  static Map<String, int> Function(Uint8List bytes) _decodeYears(
    int? Function(Biography biography) yearOf,
  ) =>
      (bytes) => _yearsOf(BiographiesCodec.decode(bytes), yearOf);

  /// מזהה טעינת הקטלוג שמשמשת את [libraryBooks].
  Object? get libraryCacheIdentity => _libraryBooks == null
      ? DataRepository.instance.libraryCacheIdentity
      : null;

  /// כל הספרים בעץ הספרייה.
  Future<List<Book>> libraryBooks() async =>
      _libraryBooks?.call() ??
      DataRepository.instance.library.then((library) => library.getAllBooks());

  /// Books of the official library by title, leaving out a title that
  /// several of them share.
  Future<Map<String, Book>> libraryBooksByTitle() async {
    final byTitle = <String, Book?>{};
    for (final book in await libraryBooks()) {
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

  Future<Map<String, String>> _loadAuthorLinks() =>
      _authorLinks ??= _readAuthorLinks();

  Future<Map<String, String>> _readAuthorLinks() async {
    try {
      final path = await _updatedPathProvider();
      final file = File(p.join(p.dirname(path), AuthorBiographyLinks.fileName));
      if (await file.exists() &&
          await file.length() <= AuthorBiographyLinks.maxBytes) {
        final bytes = await file.readAsBytes();
        if (await _installedLinksAreCurrent(path, bytes)) {
          return AuthorBiographyLinks.decode(utf8.decode(bytes));
        }
      }
    } catch (e) {
      debugPrint('[Biographies] downloaded author mapping unreadable: $e');
    }
    return _bundledAuthorLinks ??= _loadBundledAuthorLinks();
  }

  /// עותק בלי סימון ירד מהרשת. עותק מכונן מוצג רק מול החבילה שהוכח חדש
  /// ממנה; סימון שאינו של התוכן הזה (קריסה באמצע התקנה) אינו מוכיח דבר.
  Future<bool> _installedLinksAreCurrent(String path, List<int> bytes) async {
    final marker = File(
      p.join(p.dirname(path), AuthorBiographyLinks.markerFileName),
    );
    if (!await marker.exists()) return true;
    final recorded = AuthorBiographyLinks.decodeMarker(
      await marker.readAsString(),
      contentSha256: await sha256OfBytesInIsolate(bytes),
    );
    return recorded != null &&
        recorded.bundledSha256 ==
            await sha256OfAssetOrNull(
              _loadAsset,
              AuthorBiographyLinks.assetKey,
            );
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

  Future<BiographiesBundle> _load(int revision) async {
    try {
      final bundle = await _readBundle(BiographiesCodec.decode);
      if (revision == _revision) return bundle;
    } catch (_) {
      if (revision == _revision) {
        // A failure is not cached. A later download can make the data available.
        _loading = null;
        rethrow;
      }
    }
    // An install overtook this read. Share the new request with the active views.
    return loadBundle();
  }

  Future<T> _readBundle<T>(T Function(Uint8List bytes) decode) async {
    final updated = File(await _updatedPathProvider());
    if (await updated.exists()) {
      try {
        return await compute(decode, await updated.readAsBytes());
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
      decode,
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }

  /// מסנן שמות, כינויים וחיבורים בדירוג הרגיל, ואחריהם בכתיב חלופי.
  /// משותף למסך ולתוספים כדי לשמור על אותו סדר.
  static List<Biography> filter(List<Biography> entries, String query) {
    query = _normalize(query.trim());
    if (query.isEmpty) return entries;

    // Built once per call, not in every comparison of the sort.
    final wholeWordPattern = RegExp('(^|\\s)${RegExp.escape(query)}(\$|\\s)');
    final titleVariant = _cohenVariantPhrase(query);
    final spellingQuery = _SearchText(query);
    final spellingPattern = spellingQuery.unquoted == query
        ? wholeWordPattern
        : RegExp('(^|\\s)${RegExp.escape(spellingQuery.unquoted)}(\$|\\s)');
    final spellingWords = spellingQuery.words;
    final trySpelling = switch (spellingWords) {
      [] => false,
      [final word] =>
        word.text.length >= 3 || word.text != spellingQuery.unquoted,
      _ => true,
    };

    final spellingAnchor = trySpelling ? spellingQuery.spellingAnchor() : null;

    int nameRank(_SearchText name) =>
        _matchRank(name.literal, query, wholeWordPattern, titleVariant);

    int spellingMatchRank(_SearchText name) => _spellingMatchRank(
      name,
      spellingQuery,
      spellingPattern,
      spellingAnchor,
    );

    final ranked = <_RankedBiography>[];
    final variants = <_RankedBiography>[];
    final spellingVariants = <_RankedBiography>[];
    for (final bio in entries) {
      final names = _searchNames[bio] ??= [
        _SearchText(_normalize(bio.name)),
        for (final alias in bio.knownAs) _SearchText(_normalize(alias)),
      ];
      // A match on the name ranks before an equal match on another name, but
      // an exact other name ("הרמב"ם") ranks before a partial match on a name.
      var rank = nameRank(names.first) * 2;
      for (var i = 1; i < names.length; i++) {
        final aliasRank = nameRank(names[i]) * 2 + 1;
        if (aliasRank < rank) rank = aliasRank;
      }
      if (rank < _titleVariantRank * 2) {
        ranked.add(_RankedBiography(bio, rank));
      } else if (rank < _noMatch * 2) {
        variants.add(_RankedBiography(bio, rank));
      } else {
        // Only without a name match: a work title ranks after every name.
        final works = _searchWorks[bio] ??= [
          for (final work in bio.works)
            for (final text in {
              _normalize(work.title),
              for (final book in work.books) _normalize(book),
            })
              _SearchText(text),
        ];
        var workRank = _noMatch;
        for (final work in works) {
          final r = _matchRank(work.literal, query, wholeWordPattern, null);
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

  // מטמון לפי מופע ערך, כדי ששדות של חבילה ישנה ייאספו יחד איתה.
  static final _searchNames = Expando<List<_SearchText>>();
  static final _searchWorks = Expando<List<_SearchText>>();

  static const _wordSeparator = r'''[^\p{L}\p{M}\p{N}"']''';
  static final _wordSeparators = RegExp('$_wordSeparator+', unicode: true);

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
    _SearchText name,
    _SearchText query,
    RegExp wholeWordPattern,
    RegExp? spellingAnchor,
  ) {
    if (name.unquoted != name.literal || query.unquoted != query.literal) {
      final rank = _matchRank(
        name.unquoted,
        query.unquoted,
        wholeWordPattern,
        null,
      );
      if (rank < _noMatch) return rank;
    }
    if (spellingAnchor == null || !spellingAnchor.hasMatch(name.unquoted)) {
      return _noMatch;
    }
    final words = name.words;
    final queryWords = query.words;
    for (var start = 0; start <= words.length - queryWords.length; start++) {
      var matches = true;
      for (var i = 0; i < queryWords.length; i++) {
        final word = words[start + i];
        final queryWord = queryWords[i];
        if (word.text == queryWord.text) continue;
        // ראשי תיבות מצוטטים יכולים לזהות חכמים שונים, כמו הרב״ש והריב״ש.
        if (word.hasInnerQuote ||
            queryWord.hasInnerQuote ||
            (word.text.length - queryWord.text.length).abs() != 1 ||
            !isBookTitleSpellingVariant(word.text, queryWord.text)) {
          matches = false;
          break;
        }
      }
      if (matches) return _titleVariantRank;
    }
    return _noMatch;
  }

  /// Hebrew geresh and gershayim match their ASCII look-alikes.
  static String _normalize(String text) =>
      text.replaceAll('״', '"').replaceAll('׳', "'");
}

class _SearchText {
  static final _quotes = RegExp(r"""["']""");
  static const _separator = r'[\s־-]';
  static final _wordSeparators = RegExp('$_separator+');

  final String literal;
  late final String unquoted = literal.replaceAll(_quotes, '');
  late final List<({String text, bool hasInnerQuote})> words = _splitWords(
    literal,
  );

  _SearchText(this.literal);

  RegExp spellingAnchor() {
    // גם בכתיב חלופי, האותיות בקצוות של הטוקן הארוך נשארות זהות.
    final word = words.reduce((a, b) => a.text.length >= b.text.length ? a : b);
    final length = word.text.length;
    final String token;
    if (length < 3 || word.hasInnerQuote) {
      token = RegExp.escape(word.text);
    } else {
      final minMiddle = length == 3 ? 1 : length - 3;
      final maxMiddle = length - 1;
      token =
          '${RegExp.escape(word.text[0])}'
          '[^\\s־-]{$minMiddle,$maxMiddle}'
          '${RegExp.escape(word.text[length - 1])}';
    }
    return RegExp('(?:^|$_separator)$token(?:\$|$_separator)');
  }

  static List<({String text, bool hasInnerQuote})> _splitWords(String text) {
    final words = <({String text, bool hasInnerQuote})>[];
    for (final word in text.split(_wordSeparators)) {
      if (word.isEmpty) continue;
      final unquoted = word.replaceAll(_quotes, '');
      if (unquoted.isEmpty) continue;
      final quote = unquoted == word ? -1 : word.indexOf(_quotes, 1);
      words.add((
        text: unquoted,
        hasInnerQuote: quote >= 0 && quote < word.length - 1,
      ));
    }
    return words;
  }
}

/// An entry with its match rank, computed once before sorting.
class _RankedBiography {
  final Biography bio;
  final int rank;

  const _RankedBiography(this.bio, this.rank);
}
