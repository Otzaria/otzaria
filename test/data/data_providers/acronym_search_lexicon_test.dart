import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  test('כל נתוני הרחבות החיפוש נשמרים בזמן העשרת כלי המילון', () async {
    final source = await rootBundle.load('assets/search_acronyms.json');
    final bytes = source.buffer.asUint8List(
      source.offsetInBytes,
      source.lengthInBytes,
    );
    // שינוי הרחבות החיפוש דורש אימות נפרד של תוצאות וביצועים בשני הכיוונים.
    expect(
      sha256.convert(bytes).toString(),
      'bea6b34a6dce8fef7cbfa00509a75bbd4557b8b33af8b82890c4bfe007db1633',
    );
    final search = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    expect(search.length, 13165);
    expect(
      search.values.fold<int>(
        0,
        (n, meanings) => n + (meanings as List).length,
      ),
      29126,
    );
    final dictionary = jsonDecode(
      await rootBundle.loadString('assets/Acronyms.json'),
    ) as Map<String, dynamic>;
    expect(dictionary.length, greaterThan(search.length));
  });

  test('המילון המורחב אינו דוחק פענוחים מהחיפוש המלא', () async {
    final fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', [
        'אביו ואמו',
        'אלוהינו ואלוהי אבותינו',
        'אופן אחר',
        'או"א',
        'איש ואשה',
        'בן המחבר',
        'בה"מ',
        'מקח וממכר',
        'מעלה ומטה',
        'מו"מ',
      ]),
    ]);
    addTearDown(fixture.dispose);
    Future<List<int>> find(String query) async {
      final result = await fixture.repository.searchTexts(
        SearchEngineRequest(
          query: query,
          facets: const ['/'],
          limit: 100,
          searchMode: SearchMode.advanced,
          searchOptions: {
            '${query}_0': {'ראשי תיבות': true},
          },
          order: ResultsOrder.catalogue,
        ),
      );
      return result.map((r) => r.segment.toInt()).toList()..sort();
    }

    expect(await Future.wait([find('או"א'), find('בה"מ')]), [
      [0, 1, 2, 3],
      [5, 6],
    ]);
    expect(await find('מו"מ'), [7, 8, 9]);
  }, skip: ready ? false : searchEngineSkipReason);
}
