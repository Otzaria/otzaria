import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/feedback/indexing_warning.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// issue #7676: כשל בקריאת רשימת הספרים מהאינדקס אינו "אין אינדקס".
/// אחרת החיפוש נחסם ב"אינדקס לא קיים" והאינדוקס הבא בונה הכול מחדש.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final book = TextBook(id: 7676, title: 'בראשית');
  final library = Library(categories: [])..books.add(book);
  late bool failing;
  late TantivyDataProvider provider;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    failing = true;
    provider = TantivyDataProvider.forTesting(
      open: false,
      loadIndexed: () async {
        if (failing) throw StateError('read failed');
        return [BookIdentity.indexedFilePath(book)];
      },
    );
    TantivyDataProvider.instance = provider;
    try {
      await provider.reopenIndex(force: true);
    } on StateError {
      // הכשל עצמו רשאי להגיע לקורא; המצב שאחריו הוא הנבדק.
    }
  });

  test('אחרי כשל לא מוצג "אינדקס לא קיים", והחיפוש אינו נחסם', () {
    expect(provider.indexedFilePaths, isEmpty);
    expect(provider.isInitialized.value, isFalse);
    expect(
      isSearchBlockedByMissingIndex(
        providerInitialized: provider.isInitialized.value,
      ),
      isFalse,
    );
  });

  test('הבדיקות שלפני עדכון הספרייה אינן מסיקות שהספרים חסרים', () async {
    final repository = IndexingRepository(provider);
    expect(await repository.requiresManualReindex(library), isFalse);
    expect(await provider.indexedBooksReady(), isFalse);
  });

  test('הקריאה הבאה שמצליחה משחזרת את הרשימה', () async {
    failing = false;
    await provider.reopenIndex(force: true);
    expect(await provider.indexedBooksReady(), isTrue);
    expect(provider.indexedFilePaths, {BookIdentity.indexedFilePath(book)});
    expect(provider.isInitialized.value, isTrue);
  });
}
