import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/search/models/search_engine_types.dart' as engine;
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show removeAttachedMarks;

part 'plugin_search_request.dart';

/// תרגום פרמטרי `search.query` של ה-Plugin SDK לחוזה [SearchRepository],
/// וסידור התוצאות חזרה ל-JSON. הפרמטרים הם אותם פרמטרים שמסך החיפוש של
/// האפליקציה שולח למנוע — התוסף מקבל את התוצאות לעצמו במקום לפתוח טאב.
class PluginSearchApi {
  PluginSearchApi._();

  /// תקרת התוצאות לקריאה אחת. דפדוף מעבר לכך דרך `offset`.
  static const int maxLimit = 500;

  /// חלון התוצאות המרבי שהמנוע רשאי להחזיק בזיכרון עבור דפדוף.
  static const int maxResultWindow = 10000;

  /// המרחק המרבי שנתמך בפועל בחיפוש מקורב.
  static const int fuzzyMaxDistance = kMaxFuzzyDistance;

  static const int defaultLimit = 50;

  static const Map<String, SearchMode> searchModes = {
    'exact': SearchMode.exact,
    'advanced': SearchMode.advanced,
    'fuzzy': SearchMode.fuzzy,
  };

  static const Map<String, engine.ResultsOrder> resultOrders = {
    'relevance': engine.ResultsOrder.relevance,
    'catalogue': engine.ResultsOrder.catalogue,
    'generation': engine.ResultsOrder.generation,
  };

  static const Map<String, engine.SearchScope> proximityScopes = {
    'wordDistance': engine.SearchScope.wordDistance,
    'sameParagraph': engine.SearchScope.sameParagraph,
    'sameSection': engine.SearchScope.sameSection,
  };

  static const Map<String, ResultGroupingMode> groupingModes = {
    'none': ResultGroupingMode.none,
    'sameSection': ResultGroupingMode.sameSection,
    'identicalText': ResultGroupingMode.identicalText,
  };

  static const Map<String, engine.WordMatchMode> wordMatchModes = {
    'all': engine.WordMatchMode.all,
    'anyWord': engine.WordMatchMode.anyWord,
    'mostWords': engine.WordMatchMode.mostWords,
    'atLeast': engine.WordMatchMode.atLeast,
  };

  /// כל מפתחות אפשרויות-המילה החוקיים. מסננים אותם לפי המצב בזמן הבנייה
  /// ([SearchQueryBuilder.normalizeParametersForMode]), אבל מפתח שאינו
  /// ברשימה כלל הוא שגיאת קלט — אחרת התוסף מקבל תוצאות בלי האפשרות שביקש.
  static List<String> get wordOptionKeys => [
    ...SearchQueryBuilder.availableWordOptionKeys,
    ...SearchQueryBuilder.advancedOnlyWordOptionKeys,
    ...SearchQueryBuilder.vocalizedWordOptionKeys,
  ];

  /// שמות התקופות לסינון לפי `eras`. זהה לרשימה שתפריט היקף החיפוש מציג.
  static List<String> get eraNames => [
    for (final era in CommentaryEra.values)
      if (era != CommentaryEra.other && era != CommentaryEra.torahShebichtav)
        era.hebrewName,
  ];

  /// אוצר המילים של `search.query` — כל הערכים החוקיים לכל פרמטר, כדי
  /// שתוסף יוכל לבנות מסך חיפוש משלו בלי לקבע רשימות.
  static Map<String, dynamic> describeOptions() => {
    'modes': searchModes.keys.toList(),
    'orders': resultOrders.keys.toList(),
    'proximityScopes': proximityScopes.keys.toList(),
    'grouping': groupingModes.keys.toList(),
    'wordMatchModes': wordMatchModes.keys.toList(),
    'wordOptions': {
      'exact': SearchQueryBuilder.exactWordOptionKeys,
      'advanced': [
        ...SearchQueryBuilder.availableWordOptionKeys,
        ...SearchQueryBuilder.advancedOnlyWordOptionKeys,
      ],
      'vocalized': SearchQueryBuilder.vocalizedWordOptionKeys,
    },
    'eras': eraNames,
    'maxLimit': maxLimit,
    'maxResultWindow': maxResultWindow,
    'fuzzyMaxDistance': fuzzyMaxDistance,
    'defaultLimit': defaultLimit,
  };

  static Never _invalid(String detail) =>
      throw Exception('error.invalid_params: $detail');

  static T _enumArg<T>(Map<String, T> values, Object? raw, T fallback) {
    if (raw == null) return fallback;
    final value = values[raw.toString()];
    if (value == null) {
      _invalid(
        'unknown value "$raw" (expected one of ${values.keys.join(', ')})',
      );
    }
    return value;
  }

  /// הגבול של המנוע — הפרמטרים המספריים עוברים אליו כ-u32.
  static const int _uint32Max = 4294967295;

  static int _intArg(
    Object? raw,
    String name, {
    required int fallback,
    int min = 0,
    int max = _uint32Max,
  }) {
    if (raw == null) return fallback;
    final number = raw is num ? raw : num.tryParse(raw.toString());
    if (number == null || !number.isFinite) {
      _invalid('$name must be a finite number');
    }
    if (number != number.truncate()) {
      _invalid('$name must be a whole number (got $raw)');
    }
    final value = number.toInt();
    if (value < min || value > max) {
      _invalid('$name must be between $min and $max (got $value)');
    }
    return value;
  }

  static Map<String, bool> _boolMap(Object? raw, String name) {
    if (raw == null) return const {};
    if (raw is! Map) _invalid('$name must be an object');
    final result = <String, bool>{};
    raw.forEach((key, value) {
      if (value is! bool) _invalid('$name["$key"] must be a boolean');
      final option = key.toString();
      if (!wordOptionKeys.contains(option)) {
        _invalid('unknown search option "$option"');
      }
      result[option] = value;
    });
    return result;
  }

  static Map<String, Map<String, bool>> _perWordOptions(
    Object? raw,
    String name,
  ) {
    if (raw == null) return const {};
    if (raw is! Map) _invalid('$name must be an object');
    return {
      for (final entry in raw.entries)
        entry.key.toString(): _boolMap(entry.value, '$name["${entry.key}"]'),
    };
  }

  static Map<int, List<String>> _alternativeWords(Object? raw, String name) {
    if (raw == null) return const {};
    if (raw is! Map) _invalid('$name must be an object keyed by word index');
    final result = <int, List<String>>{};
    raw.forEach((key, value) {
      final index = switch (key) {
        int value => value,
        num value when value.isFinite && value == value.truncate() =>
          value.toInt(),
        String value => int.tryParse(value),
        _ => null,
      };
      if (index == null || index < 0) {
        _invalid('$name has a non-numeric word index "$key"');
      }
      if (value is! List) _invalid('$name["$key"] must be an array of strings');
      if (value.any((word) => word is! String)) {
        _invalid('$name["$key"] must be an array of strings');
      }
      result[index] = value.cast<String>();
    });
    return result;
  }

  static Map<String, String> _customSpacing(Object? raw, String name) {
    if (raw == null) return const {};
    if (raw is! Map) _invalid('$name must be an object keyed like "0-1"');
    final result = <String, String>{};
    raw.forEach((key, value) {
      final pair = key.toString().split('-');
      final from = pair.length == 2 ? int.tryParse(pair[0]) : null;
      final to = pair.length == 2 ? int.tryParse(pair[1]) : null;
      // רק זוג מילים *סמוכות*: המנוע קורא את המרווח לכל זוג עוקב, וזוג
      // שאינו סמוך היה מוחל בשקט על מרווחים אחרים ומשנה את התוצאות.
      if (from == null || to == null || from < 0 || to != from + 1) {
        _invalid(
          '$name key "$key" must be a pair of adjacent word indices, like "0-1"',
        );
      }
      final spacing = int.tryParse(value.toString());
      if (spacing == null || spacing < 0 || spacing > _uint32Max) {
        _invalid('$name["$key"] must be a non-negative whole number');
      }
      result[key.toString()] = spacing.toString();
    });
    return result;
  }

  static List<String> _stringList(Object? raw, String name) {
    if (raw == null) return const [];
    if (raw is! List) _invalid('$name must be an array');
    if (raw.any((item) => item is! String)) {
      _invalid('$name must be an array of strings');
    }
    return raw.cast<String>();
  }

  /// דוחה זהות ספר של ה-SDK שאין בה שדה מזהה, או ששדותיה מסוג שגוי.
  static void validateBookIdentity(Map<String, dynamic> identity) {
    final rawId = identity['id'];
    if (rawId != null && PluginBookIdentity.parseId(rawId) == null) {
      _invalid('book id must be a whole number');
    }
    for (final key in ['bookUid', 'bookId', 'title', 'type', 'source']) {
      if (identity[key] != null && identity[key] is! String) {
        _invalid('book $key must be a string');
      }
    }
    if (rawId == null &&
        identity['bookId'] == null &&
        identity['title'] == null &&
        (identity['bookUid'] as String?)?.trim().isNotEmpty != true) {
      _invalid('book identity requires id, bookUid or bookId');
    }
  }

  /// בונה את רשימת ה-facets שנשלחת למנוע מתוך תיאור ההיקף של התוסף.
  /// היקף ריק = כל הספרייה (`/`).
  ///
  /// [findBook] מאתר ספר לפי זהות ה-SDK; מחזיר null כשהזהות אינה חד-משמעית.
  static List<String> resolveFacets(
    Map<String, dynamic> args, {
    required Book? Function(Map<String, dynamic> identity) findBook,
  }) {
    final facets = <String>[];

    for (final facet in _stringList(args['facets'], 'facets')) {
      if (!facet.startsWith('/')) {
        _invalid('facet "$facet" must start with "/"');
      }
      facets.add(facet);
    }

    for (final category in _stringList(args['categories'], 'categories')) {
      final path = BookFacet.resolveFacetCategoryPath(categoryPath: category);
      if (path.isEmpty) _invalid('category "$category" is empty');
      facets.add(path);
    }

    final books = args['books'];
    if (books != null) {
      if (books is! List) _invalid('books must be an array');
      for (final entry in books) {
        if (entry is! Map) _invalid('books entries must be objects');
        final identity = Map<String, dynamic>.from(entry);
        validateBookIdentity(identity);
        final book = findBook(identity);
        if (book == null) {
          throw Exception(
            'error.not_found: book not found for ${identity['bookId'] ?? identity['id']}',
          );
        }
        facets.add(
          FacetHelper.buildBookFacet(
            FacetHelper.resolveCategoryPath(book),
            book,
          ),
        );
      }
    }

    for (final author in _stringList(args['authors'], 'authors')) {
      if (author.trim().isEmpty) _invalid('author name is empty');
      facets.add(FacetHelper.buildAuthorFacet(author));
    }

    for (final era in _stringList(args['eras'], 'eras')) {
      if (!eraNames.contains(era)) {
        _invalid('unknown era "$era" (expected one of ${eraNames.join(', ')})');
      }
      facets.add(FacetHelper.buildEraFacet(era));
    }

    if (args['baseBooksOnly'] == true) {
      facets.add(FacetHelper.baseDimensionFacet);
    }

    // כשההיקף כולו ממדי (רק מחבר/תקופה/ספרי יסוד) נדרש גם שורש הקטגוריות,
    // אחרת המנוע מקבל קבוצת קטגוריות ריקה ולא מחזיר דבר.
    if (facets.every(FacetHelper.isDimensionFacet)) {
      facets.add('/');
    }
    return facets;
  }

  /// ממיר תוצאת מנוע ל-JSON של ה-SDK. [book] הוא הספר שזוהה לפי
  /// `filePath` של האינדקס, וממנו נלקחים `id`/`source`.
  /// [textRestricted] — ספר עם הגבלת מו"ל: הטקסט מושמט והשורה מסומנת.
  /// [vocalizedSearch] — חיפוש מנוקד: הטקסט נמסר עם הניקוד, כמו שהמנוע מחזיר.
  /// [filterText] — הצגת שמות הקודש בתקציר.
  static Map<String, dynamic> resultToJson(
    engine.SearchResult result,
    Book? book, {
    Map<String, Book> booksByPath = const {},
    bool textRestricted = false,
    bool vocalizedSearch = false,
    String Function(String text)? filterText,
  }) {
    // אינדקס שאינו מסונכרן ממפה את מפתח המסמך לספר אחר; עדיף להחזיר לתוסף
    // זהות ריקה מאשר לייחס לתוצאה את ה-id של ספר זר.
    final resolved = BookIdentity.validatedIndexedBook(
      book,
      indexedTitle: result.title,
    );
    return {
      if (resolved != null)
        ...PluginBookIdentity.toJsonWithUid(resolved)
      else ...{
        'id': null,
        'type': result.isPdf ? 'pdf' : 'text',
        'bookId': result.title,
        'source': null,
      },
      'book': result.title,
      if (resolved != null)
        'categoryPath': FacetHelper.resolveCategoryPath(resolved),
      'reference': result.reference,
      'text': textRestricted
          ? ''
          : _filtered(
              vocalizedSearch ? result.text : removeAttachedMarks(result.text),
              filterText,
            ),
      if (textRestricted) 'error': 'forbidden',
      'textStatus': result.textStatus.name,
      'continuesToNextLine': result.continuesToNextLine,
      'index': result.segment.toInt(),
      'mergedCount': result.mergedCount,
      if (result.merged.isNotEmpty)
        'merged': [
          for (final sibling in result.merged)
            _siblingToJson(sibling, booksByPath),
        ],
    };
  }

  static String _filtered(String text, String Function(String)? filter) =>
      filter?.call(text) ?? text;

  static Map<String, dynamic> _siblingToJson(
    engine.MergedSibling sibling,
    Map<String, Book> booksByPath,
  ) {
    final book = BookIdentity.bookForIndexedDocument(
      booksByPath,
      indexedFilePath: sibling.filePath,
      indexedTitle: sibling.title,
    );
    return {
      if (book != null)
        ...PluginBookIdentity.toJsonWithUid(book)
      else ...{
        'id': null,
        'type': sibling.isPdf ? 'pdf' : 'text',
        'bookId': sibling.title,
        'source': null,
      },
      'book': sibling.title,
      if (book != null) 'categoryPath': FacetHelper.resolveCategoryPath(book),
      'reference': sibling.reference,
      'index': sibling.segment.toInt(),
    };
  }

  /// מפתח כל ספר בספרייה לפי הנתיב שבו הוא מאונדקס — כך תוצאה מהמנוע
  /// מתורגמת חזרה לזהות ספר של ה-SDK.
  static Map<String, Book> booksByIndexedFilePath(Library library) {
    final map = <String, Book>{};
    for (final book in library.getAllBooks()) {
      map.putIfAbsent(BookIdentity.indexedFilePath(book), () => book);
    }
    return map;
  }
}
