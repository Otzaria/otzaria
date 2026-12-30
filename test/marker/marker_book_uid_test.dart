import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../test_helpers/memory_cache_provider.dart';

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue(SettingsRepository.keyLibraryPath, '/library');
  });

  // שתי מהדורות PDF באותה כותרת, עם ה-id של ספר הטקסט.
  PdfBook edition(String folder) =>
      PdfBook(id: 1, title: 'ספר', path: '/library/$folder/ספר.pdf');

  group('PDF uid', () {
    test('two editions with the same title stay apart', () {
      final first = markerBookUidOf(edition('a'));
      final second = markerBookUidOf(edition('b'));
      expect(first, startsWith('doc:'));
      expect(first, isNot(second));
      expect(markerOtherBook(first, second), isTrue);
      expect(markerOtherBook(first, markerBookUidOf(edition('a'))), isFalse);
    });

    test('a PDF and the text book of the same id differ', () {
      final text = TextBook(title: 'ספר', id: 1);
      expect(markerBookUidOf(edition('a')), isNot(markerBookUidOf(text)));
    });

    test('a file outside the library is not stable, so the title decides', () {
      final outside = markerBookUidOf(
        PdfBook(title: 'ספר', path: '/elsewhere/ספר.pdf'),
      );
      expect(outside, isNot(startsWith('doc:')));
      expect(markerOtherBook(outside, markerBookUidOf(edition('a'))), isFalse);
    });
  });

  group('MarkerBookIndex with PDF editions', () {
    test('resolves the edition of the mark', () {
      final first = edition('a');
      final second = edition('b');
      final text = TextBook(title: 'ספר', id: 1);
      final index = MarkerBookIndex([text, first, second]);
      expect(
        index.find('ספר', markerBookUidOf(second), pdf: true),
        same(second),
      );
      expect(index.find('ספר', markerBookUidOf(first), pdf: true), same(first));
      expect(index.find('ספר', 'id:1'), same(text));
    });

    test('an unknown PDF uid falls back to the title', () {
      final first = edition('a');
      final index = MarkerBookIndex([first]);
      expect(index.find('ספר', 'doc:gone', pdf: true), same(first));
      expect(index.find('ספר', 'doc:gone'), isNull);
    });
  });
}
