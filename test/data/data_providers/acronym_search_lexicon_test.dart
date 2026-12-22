import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';


Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    final dictionary =
        jsonDecode(await rootBundle.loadString('assets/Acronyms.json'))
            as Map<String, dynamic>;
    expect(dictionary.length, greaterThan(search.length));
  });

}
