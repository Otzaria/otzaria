import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/diagnostics/memory_trend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MemoryTrend', () {
    test('is empty before the first sample', () {
      expect(MemoryTrend(sample: () => {'commitMb': 1}).toJson(), isEmpty);
    });

    test('keeps the first sample and a bounded window of recent ones', () {
      var commit = 0;
      final trend = MemoryTrend(
        sample: () => {'commitMb': ++commit},
        capacity: 3,
      );
      for (var i = 0; i < 6; i++) {
        trend.record();
      }

      final json = trend.toJson();
      expect(json['intervalMin'], 15);
      expect((json['first'] as Map)['commitMb'], 1);
      expect(
        [for (final s in json['recent'] as List) (s as Map)['commitMb']],
        [4, 5, 6],
      );
      expect((json['first'] as Map).containsKey('min'), isTrue);
    });

    test('skips a sample that throws without losing earlier ones', () {
      var fail = false;
      final trend = MemoryTrend(
        sample: () => fail ? throw StateError('x') : {'commitMb': 7},
      );
      trend.record();
      fail = true;
      trend.record();

      final json = trend.toJson();
      expect((json['first'] as Map)['commitMb'], 7);
      expect(json['recent'], isEmpty);
    });

    test('start samples only after the first interval, once per process', () {
      fakeAsync((async) {
        var calls = 0;
        final trend = MemoryTrend(
          sample: () {
            calls++;
            return {};
          },
        );
        addTearDown(trend.stop);
        trend.start();
        trend.start();
        expect(calls, 0);
        async.elapse(const Duration(minutes: 15));
        expect(calls, 1);
        async.elapse(const Duration(minutes: 30));
        expect(calls, 3);
      });
    });
  });

  test('processResources reports the image cache and Windows handles', () {
    final resources = processResources();
    expect(resources, containsPair('imageCacheCount', isA<int>()));
    expect(resources, contains('liveImages'));
    if (Platform.isWindows) {
      expect(resources['handles'], greaterThan(0));
      expect(resources, contains('gdiObjects'));
      expect(resources, contains('userObjects'));
    }
  });
}
