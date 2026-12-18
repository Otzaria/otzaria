import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

void main() {
  test('ישויות הרווח מפוענחות לרווח רגיל', () {
    for (final name in [
      'nbsp',
      'thinsp',
      'ensp',
      'emsp',
      'emsp13',
      'emsp14',
      'numsp',
      'puncsp',
      'hairsp',
      'NewLine',
      'Tab',
    ]) {
      expect(decodeHtmlEntities('א&$name;ב'), 'א ב', reason: name);
      expect(stripHtmlIfNeeded('<b>א</b>&$name;ב'), 'א ב', reason: name);
    }
  });

  test('ישות שאינה רווח נשארת תו', () {
    expect(decodeHtmlEntities('א&amp;ב'), 'א&ב');
    expect(decodeHtmlEntities('א&ndash;ב'), 'א–ב');
  });
}
