import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

import '../test/tool/perf_probe/indexing_native_probe_test.dart'
    as native_probe;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final root = Platform.environment['OTZARIA_INDEXING_PROBE_ROOT'];
  if (root != null) Directory.current = root;
  final output = Platform.environment['OTZARIA_INDEXING_PROBE_OUT'];
  final existedAtStart = output != null && File(output).existsSync();
  runApp(const SizedBox.shrink());
  setUpAll(() async {
    const timeout = Duration(seconds: 10);
    await windowManager.ensureInitialized().timeout(timeout);
    await windowManager.setSize(const Size(640, 480)).timeout(timeout);
    await windowManager.show().timeout(timeout);
    await const MethodChannel('otzaria/splash')
        .invokeMethod<void>('close')
        .timeout(timeout);
    expect(await windowManager.isVisible(), isTrue);
  });
  native_probe.main();

  // בדיקת test רגילה אינה נרשמת ב-results של מנהל בדיקות האינטגרציה.
  testWidgets('native indexing report completed and verified', (tester) async {
    expect(output, isNotNull, reason: 'Set OTZARIA_INDEXING_PROBE_OUT');
    expect(existedAtStart, isFalse, reason: 'Use a fresh output path');
    final file = File(output!);
    expect(
      await file.exists(),
      isTrue,
      reason: 'Native probe did not complete',
    );
    final report =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(report['schemaVersion'], 2);
    final pdfPageCount = report['pdfPageCount'] as int;
    expect(pdfPageCount, greaterThan(0));
    final rows = (report['rows'] as List).cast<Map<String, dynamic>>();
    expect(rows, hasLength(8));
    final cases = <String>{};
    final titles = {for (var i = 0; i < 8; i++) 'book$i'};
    for (final row in rows) {
      cases.add('${row['case']}:${row['economy']}');
      expect(row['books'], 8);
      final expectedHits = (row['case'] as String).startsWith('pdf')
          ? 8 * pdfPageCount
          : 8000;
      expect(row['documentsMatched'], expectedHits);
      expect(row['elapsedUs'], greaterThan(0));
      expect(row['segmentCount'], greaterThan(0));
      final stamps = (row['textFingerprints'] as Map).cast<String, String>();
      expect(stamps.keys.toSet(), titles);
      expect(
        stamps.values.map(BigInt.parse),
        everyElement(greaterThan(BigInt.zero)),
      );
      final hits = row['hitsPerBook'] as Map;
      expect(hits.keys.toSet(), titles);
      expect(hits.values, everyElement(expectedHits ~/ 8));
      expect(
        row['hitContentSha256'],
        matches(RegExp(r'^[a-f0-9]{64}$')),
      );
    }
    expect(cases, {
      for (final kind in ['txt', 'docx', 'pdf', 'pdf-recovery'])
        for (final economy in [false, true]) '$kind:$economy',
    });
    report['buildMode'] = kProfileMode
        ? 'integration-test-profile-aot/native-build-hook'
        : kReleaseMode
        ? 'integration-test-release-aot/native-build-hook'
        : 'integration-test-debug/native-build-hook';
    report['executionHarness'] =
        'minimal native window; no UI responsiveness measurement';
    await file.writeAsString(jsonEncode(report));
    binding.reportData = report;
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
