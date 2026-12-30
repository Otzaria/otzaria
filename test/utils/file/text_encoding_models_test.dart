import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/file/text_encoding_models.dart';

void main() {
  test('encoding labels and legacy classification are stable', () {
    expect(TextEncoding.utf8.label, 'UTF-8');
    expect(TextEncoding.windows1255.label, 'Windows-1255');
    expect(TextEncoding.iso88598.isLegacyHebrew, isTrue);
    expect(TextEncoding.cp862.isLegacyHebrew, isTrue);
    expect(TextEncoding.utf16LE.isLegacyHebrew, isFalse);
    expect(TextEncoding.utf32BE.isUtf32, isTrue);
    expect(TextEncoding.utf16BE.isUtf32, isFalse);
  });

  test('lowConfidence — הסף הוא 0.60 ובדיוק הסף אינו נמוך', () {
    TextEncodingDetection detection(double confidence) => TextEncodingDetection(
      encoding: TextEncoding.utf8,
      confidence: confidence,
      reason: 'probe',
      hadBom: false,
      bomLength: 0,
      validPrefixLength: 0,
      candidateScores: const {},
    );
    TextDecodingResult result(double confidence) => TextDecodingResult(
      text: 'שלום',
      encoding: TextEncoding.windows1255,
      confidence: confidence,
      hadBom: false,
      detectionReason: 'legacy',
      encodingWasForced: false,
      candidateScores: const {},
    );

    for (final (confidence, low) in [
      (0.59, true),
      (kLowConfidenceThreshold, false),
      (0.61, false),
      (1.0, false),
    ]) {
      expect(detection(confidence).lowConfidence, low, reason: '$confidence');
      expect(result(confidence).lowConfidence, low, reason: '$confidence');
    }
  });
}
