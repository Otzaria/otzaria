import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bridge/plugin_icon_api.dart';

import '../../support/golden_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  Future<Map<String, dynamic>> resolve(
    Object? names, [
    String color = '#895609',
  ]) {
    return resolvePluginIcons(
      {'names': names},
      primary: color,
      direction: TextDirection.rtl,
    );
  }

  test('invalid requests are rejected before painting', () async {
    for (final input in [
      null,
      '',
      [1],
      List.filled(65, 'a'),
      'a' * 129,
    ]) {
      await expectLater(resolve(input), throwsA(isA<Exception>()));
    }
    expect((await resolve([]))['icons'], isEmpty);
  });

  test(
    'resolve both libraries, deduplicate and isolate unknown names',
    () async {
      const book = 'otzaria:book_24_regular';
      const puzzle = 'fluent:puzzle_piece_24_regular';
      final result = await resolve([book, puzzle, book, 'missing']);
      final icons = result['icons'] as Map;
      expect(icons.keys, orderedEquals([book, puzzle, 'missing']));
      expect(icons['missing'], isNull);
      expect(result['color'], '#895609');
      expect(result['size'], 96);
      for (final name in [book, puzzle]) {
        final bytes = base64Decode((icons[name] as String).split(',').last);
        expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      }
      final dark = await resolve(book, '#e9c15c');
      expect(dark['color'], '#e9c15c');
      expect(dark['icons'][book], isNotNull);
      expect(dark['icons'][book], isNot(icons[book]));
    },
  );

  test(
    'Fluent Light uses the bundled font and renders distinct glyphs',
    () async {
      const document = 'fluent:document_24_light';
      const sparkle = 'fluent:document_sparkle_24_light';
      final icons = (await resolve([document, sparkle]))['icons'] as Map;
      expect(icons[document], isA<String>());
      expect(icons[sparkle], isA<String>());
      expect(icons[document], isNot(icons[sparkle]));
    },
  );
}
