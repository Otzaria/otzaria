import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/search/utils/facet_helper.dart';

/// ה-facet הסינתטי של תיקיית "הערות אישיות" בעץ הסינון. אינו קיים במנוע
/// (בחירתו מחזירה משם 0 תוצאות), והמדור מציג את כל ההערות התואמות לטקסט.
const personalNotesFacet = '/הערות אישיות';

class PersonalNotesFilterUnavailable implements Exception {
  const PersonalNotesFilterUnavailable();
}

/// זהויות ספרים לפי אותם facets שנשלחו למנוע. null הוא טווח פתוח בלבד,
/// שבו נכללות גם הערות כלליות והערות שמקורן אינו בספרייה הנוכחית.
Future<Set<String>?> personalNotesBooksForFacets(
  List<String> facets,
  Library? library, {
  required PersonalNotesSearchCancellation cancellation,
}) async {
  cancellation.throwIfCancelled();
  if (facets.isEmpty) return const {};
  if (facets.contains(personalNotesFacet)) return null;
  final categories = FacetHelper.categoryFacetsOf(facets);
  final dimensions = FacetHelper.dimensionFacetsOf(facets);
  if (categories.contains('/') && dimensions.isEmpty) return null;
  if (library == null) throw const PersonalNotesFilterUnavailable();
  final metadata = BookFacetMetadataCache.instance;
  final eras = dimensions
      .where((facet) => facet.startsWith(FacetHelper.eraDimensionPrefix))
      .toSet();
  final baseOnly = dimensions.contains(FacetHelper.baseDimensionFacet);
  if (dimensions.isNotEmpty) {
    await metadata.warmUp();
    cancellation.throwIfCancelled();
    if (!metadata.isLoaded) throw const PersonalNotesFilterUnavailable();
    if (eras.isNotEmpty) {
      // טעינת מטא־נתונים מוצלחת אינה מבטיחה שחימום הדורות הצליח.
      await GenerationCache.instance.warmUp();
      cancellation.throwIfCancelled();
      if (!GenerationCache.instance.isLoaded) {
        throw const PersonalNotesFilterUnavailable();
      }
    }
    if (baseOnly) {
      await ReferenceBooksCache.instance.warmUp();
      cancellation.throwIfCancelled();
      if (!ReferenceBooksCache.instance.isLoaded) {
        throw const PersonalNotesFilterUnavailable();
      }
    }
  }

  final authors = dimensions
      .where((facet) => facet.startsWith(FacetHelper.authorDimensionPrefix))
      .toSet();
  final keys = <String>{};
  var visited = 0;
  for (final book in library.getIndexableBooks()) {
    // יש ספריות גדולות: גם הכנת מסנן המטא־נתונים ניתנת לביטול ואינה
    // מחזיקה את לולאת הממשק למשך סריקה של הקטלוג כולו.
    if (++visited % 256 == 0) {
      await Future<void>.delayed(Duration.zero);
      cancellation.throwIfCancelled();
    }
    final path = FacetHelper.resolveCategoryPath(book);
    if (!_inCategory(book, path, categories)) continue;
    if (dimensions.isNotEmpty) {
      final extra = metadata.extraFacetsForBook(
        book,
        isFoundational:
            IndexingRepository.foundationalTierForBook(book) != null,
      );
      if (baseOnly && !extra.contains(FacetHelper.baseDimensionFacet)) continue;
      if (authors.isNotEmpty && !extra.any(authors.contains)) continue;
      if (eras.isNotEmpty && !extra.any(eras.contains)) continue;
    }
    keys.add(personalNotesBookKey(book));
  }
  cancellation.throwIfCancelled();
  return Set.unmodifiable(keys);
}

bool _inCategory(Book book, String? path, List<String> categories) {
  // ממד לבדו מצמצם את הספרייה כולה, בהתאם למנוע; רשימה ריקה ממש
  // נשללה כבר בתחילת הפונקציה.
  if (categories.isEmpty || categories.contains('/')) return true;
  final bookFacet = FacetHelper.buildBookFacet(path, book);
  return categories.any(
    (facet) => bookFacet == facet || bookFacet.startsWith('$facet/'),
  );
}
