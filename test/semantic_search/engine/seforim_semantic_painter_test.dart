// seforim-engine branch: the semantic snippet painter with the engine's own
// index highlight matcher (needs the seforim native library:
// SEFORIM_SEARCH_NATIVE, else .dart_tool/lib).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/engine/seforim_semantic_backend.dart';
import 'package:seforim_search/seforim_search.dart' as se;

String? _native() {
  final env = Platform.environment['SEFORIM_SEARCH_NATIVE'];
  if (env != null && File(env).existsSync()) return env;
  const local = '.dart_tool/lib/seforim_search_native.dll';
  return File(local).existsSync() ? File(local).absolute.path : null;
}

// sample Hebrew words as escapes
const _a = 'בראשית';
const _b = 'שמים';
const _c = 'מים';

void main() {
  final native = _native();
  setUpAll(() {
    if (native != null) se.SeforimNative.load(native);
  });

  test('a lexical line is painted with the smart matcher; a semantic one is not', () {
    final pattern = se.generateIndexSmartHighlightPattern(query: _b, exact: false);
    final painter = IndexMatcherPainter(pattern?.matcher);
    final (html, marked) = painter.paint('<b>$_a</b> $_b $_c', lexical: true);
    expect(marked, isTrue);
    expect(html, '$_a <font color=red>$_b</font> $_c');
    final (plain, unmarked) = painter.paint('$_a $_b', lexical: false);
    expect((plain, unmarked), ('$_a $_b', false));
    // a line without the word: the bounded snippet, unmarked
    expect(painter.paint(_c, lexical: true), (_c, false));
  }, skip: native == null ? 'no seforim native library' : false);
}
