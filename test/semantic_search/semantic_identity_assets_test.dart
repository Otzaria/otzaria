import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:path/path.dart' as p;

/// קובצי ה-`model.json` שב-`assets/semantic` נארזים בכל התקנה. האפליקציה
/// קוראת רק את אלה של משפחות הוקטורים; כל קובץ אחר נארז לחינם.
void main() {
  test('כל model.json שנארז שייך למשפחת וקטורים', () {
    final bundled = Directory('assets/semantic')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => p.basename(f.path) == 'model.json')
        .map((f) => p.posix.joinAll(p.split(f.path)))
        .toSet();
    final used = {
      for (final family in SemanticVectorsFamily.values) family.identityAsset,
    };

    expect(bundled.difference(used), isEmpty);
    expect(used.difference(bundled), isEmpty);
  });
}
