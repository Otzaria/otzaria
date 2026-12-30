import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/scope_tree.dart';

/// המקום שבו רכיב של תוסף עומד להיות מוצג: ספר, תיקייה פתוחה או היקף חיפוש.
/// כל אזור בממשק מוסר את המקום שלו עצמו, ולא את הספר הפעיל בחלון.
abstract interface class PluginFilterPlace {
  bool satisfies(PluginBookFilter filter);
}

/// מסנני הספר שפריט של תוסף מצהיר עליהם. כל המסננים מצטברים (AND), ובתוך
/// מסנן אחד די בערך אחד מתאים. מסנן ריק = בלי הגבלה.
class PluginBookFilter {
  static const String typesField = 'bookTypes';
  static const String sourcesField = 'bookSources';
  static const String uidsField = 'bookUids';
  static const String categoriesField = 'bookCategories';

  static const Set<String> fields = {
    typesField,
    sourcesField,
    uidsField,
    categoriesField,
  };

  /// מעל מספר הסוגים המוכרים, כדי שרשימה מלאה תתקבל.
  static const int maxValues = 32;
  static const int maxUids = 200;
  static const int maxUidLength = 512;
  static const int maxCategoryLength = 300;

  static const PluginBookFilter none = PluginBookFilter();

  /// ערכי `type` של זהות הספר (`text`, `pdf`, `docx`…).
  final List<String> types;

  /// ערכי `source` של זהות הספר (`library`, `user`, `attached`, `external`).
  final List<String> sources;

  /// ערכי `bookUid` של ספרים מסוימים.
  final List<String> uids;

  /// נתיבי קטגוריות (`/תנ"ך/תורה`), כל אחד כולל את תתי-הקטגוריות שלו.
  final List<String> categories;

  const PluginBookFilter({
    this.types = const [],
    this.sources = const [],
    this.uids = const [],
    this.categories = const [],
  });

  bool get isEmpty =>
      types.isEmpty && sources.isEmpty && uids.isEmpty && categories.isEmpty;

  bool get isNotEmpty => !isEmpty;

  /// האם להציג ב-[place]. מקום שאינו ידוע (null) מתאים רק לפריט בלי מסננים.
  bool allows(PluginFilterPlace? place) =>
      isEmpty || (place != null && place.satisfies(this));

  /// האם [path] הוא אחת מ-[categories] או תת-קטגוריה שלה.
  bool coversCategory(String? path) {
    final actual = _canonicalCategory(path);
    return actual.isNotEmpty &&
        categories.any((c) => actual == c || actual.startsWith('$c/'));
  }

  Map<String, dynamic> toJson() => {
    if (types.isNotEmpty) typesField: types,
    if (sources.isNotEmpty) sourcesField: sources,
    if (uids.isNotEmpty) uidsField: uids,
    if (categories.isNotEmpty) categoriesField: categories,
  };

  /// קורא את המסננים מ-[json]. רשימה חסרה או ריקה = בלי הגבלה (ריקה מאפשרת
  /// לבטל מסנן בעדכון). ערך פגום או לא מוכר נדחה דרך [fail]: שגיאת כתיב הייתה
  /// מסתירה את הפריט בלי שום הודעה. שדה שאינו ב-[supported] נדחה עם
  /// [unsupportedMessage].
  static PluginBookFilter parse(
    Map<String, dynamic> json, {
    required Exception Function(String message) fail,
    Set<String> supported = fields,
    String unsupportedMessage = 'is not supported here',
  }) {
    List<String> read(
      String field,
      int max,
      String? Function(String value) normalize,
    ) {
      final raw = json[field];
      if (raw == null) return const [];
      if (!supported.contains(field)) throw fail('$field $unsupportedMessage');
      if (raw is! List || raw.length > max) {
        throw fail('$field must be a list of at most $max values');
      }
      final values = <String>{};
      for (final value in raw) {
        final normalized = value is String ? normalize(value) : null;
        if (normalized == null) {
          throw fail('unknown value "$value" in $field');
        }
        if (!values.add(normalized)) {
          throw fail('duplicate value "$normalized" in $field');
        }
      }
      return List.unmodifiable(values);
    }

    String? Function(String) oneOf(Set<String> known) => (value) {
      final normalized = value.trim().toLowerCase();
      return known.contains(normalized) ? normalized : null;
    };

    return PluginBookFilter(
      types: read(typesField, maxValues, oneOf(PluginBookIdentity.knownTypes)),
      sources: read(
        sourcesField,
        maxValues,
        oneOf(PluginBookIdentity.knownSources),
      ),
      uids: read(uidsField, maxUids, (value) {
        final uid = value.trim();
        return uid.isEmpty || uid.length > maxUidLength || _hasControls(uid)
            ? null
            : uid;
      }),
      categories: read(categoriesField, maxValues, (value) {
        if (value.length > maxCategoryLength || _hasControls(value)) {
          return null;
        }
        // '/' הוא כל הספרייה, כלומר בלי הגבלה; כמסנן הוא טעות.
        final path = _canonicalCategory(value);
        return path.isEmpty ? null : path;
      }),
    );
  }

  static bool _hasControls(String value) =>
      value.contains(RegExp(r'[\u0000-\u001F\u007F]'));

  /// הנתיב כמו ב-`categoryPath` שתוספים מקבלים. שם של אותה תיקייה עשוי
  /// להיכתב בגרשיים עבריים או במירכאות, ושניהם אותו שם.
  static String _canonicalCategory(String? path) =>
      BookFacet.resolveFacetCategoryPath(
        categoryPath: path,
      ).replaceAll('״', '"').replaceAll('׳', "'");
}

/// ספר אחד, או תיקייה פתוחה בספרייה (רק [categoryPath]). ערך null אינו ידוע,
/// ולכן מסנן שנשען עליו אינו מתקיים.
class PluginFilterBook implements PluginFilterPlace {
  final String? type;
  final String? source;
  final String? Function()? _uid;
  final String? Function()? _categoryPath;

  /// [uid] ו-[categoryPath] נפתרים רק כשפריט כלשהו מסנן לפיהם.
  PluginFilterBook({
    this.type,
    this.source,
    this._uid,
    this._categoryPath,
  });

  late final String? uid = _uid?.call();
  late final String? categoryPath = _categoryPath?.call();

  @override
  bool satisfies(PluginBookFilter filter) =>
      (filter.types.isEmpty || filter.types.contains(type)) &&
      (filter.sources.isEmpty || filter.sources.contains(source)) &&
      (filter.uids.isEmpty || filter.uids.contains(uid)) &&
      (filter.categories.isEmpty || filter.coversCategory(categoryPath));
}

/// היקף של חיפוש בספרייה, כרשימת facets. הוא מתאים רק כשכל מה שנבחר בו עונה
/// על המסנן: חיפוש בכל הספרייה אינו חיפוש בקטגוריה מסוימת.
class PluginFilterSearchScope implements PluginFilterPlace {
  final Iterable<String> facets;
  final Library? library;

  PluginFilterSearchScope(this.facets, {this.library});

  PluginFilterSearchScope withSelection(
    Iterable<String> facets,
    Library? library,
  ) => identical(this.facets, facets) && identical(this.library, library)
      ? this
      : PluginFilterSearchScope(facets, library: library);

  /// המסננים שהיקף חיפוש יודע לענות עליהם; סוג ומקור של ספר אינם בהיקף.
  static const Set<String> supportedFields = {
    PluginBookFilter.uidsField,
    PluginBookFilter.categoriesField,
  };

  late final _selected = FacetHelper.categoryFacetsOf(facets).toSet();
  late final _places = _resolvePlaces();

  @override
  bool satisfies(PluginBookFilter filter) {
    if (filter.types.isNotEmpty ||
        filter.sources.isNotEmpty ||
        _selected.isEmpty ||
        _selected.contains('/')) {
      return false;
    }
    return _selected.every((facet) {
      final place = _places[facet];
      return place != null &&
          (filter.uids.isEmpty || filter.uids.contains(place.uid)) &&
          (filter.categories.isEmpty || filter.coversCategory(place.category));
    });
  }

  Map<String, ({String? uid, String? category})?> _resolvePlaces() {
    final root = library;
    if (root == null) return const {};
    final ancestors = ScopeTree.ancestorsOfSelectedFacets(_selected);
    final places = <String, ({String? uid, String? category})?>{};

    void record(String facet, {String? uid, String? category}) {
      final place = (uid: uid, category: category);
      // פורמט ה-facet משותף לספרים ולתיקיות. בהתנגשות אין דרך להכריע.
      if (places.containsKey(facet) && places[facet] != place) {
        places[facet] = null;
      } else {
        places[facet] = place;
      }
    }

    void visit(Category category) {
      final path = FacetHelper.categoryFacet(category);
      if (_selected.contains(path)) record(path, category: path);
      if (!ancestors.contains(path == '/' ? '' : path)) return;
      for (final book in category.books) {
        final bookPath = identical(book.category, category)
            ? path
            : FacetHelper.resolveCategoryPath(book);
        final facet = FacetHelper.buildBookFacet(bookPath, book);
        if (_selected.contains(facet)) {
          record(
            facet,
            uid: PluginBookIdentity.uidOf(book),
            category: bookPath,
          );
        }
      }
      for (final child in category.subCategories) {
        visit(child);
      }
    }

    visit(root);
    return places;
  }
}
