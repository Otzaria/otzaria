import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import 'marker_test_helpers.dart';

void main() {
  for (final same in [true, false]) {
    testWidgets('finding 1: two views of one book settle (same text: $same)', (
      tester,
    ) async {
      const base = 'בראשית ברא אלהים את השמים ואת הארץ';
      const a = 'הקדמה $base', b0 = 'הקדמה ארוכה יותר $base';
      final b = same ? a : b0;
      late Directory dir;
      final store = openTestMarkerStore();
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('w_');
        Hive.init(dir.path);
        await Hive.openBox<dynamic>(HiveCache.keyName);
        await Settings.init(cacheProvider: HiveCache());
        MarkerSettings.instance.reload();
        final at = a.indexOf('השמים');
        final seg = MarkerSegment(
          sectionIndex: 0,
          range: const ReaderSelectionService().buildRangeAnchor(
            text: a,
            startGrapheme: at,
            endGrapheme: at + 5,
            layer: 'source',
          )!,
        );
        await store.repository.importHighlights([
          highlightFor('a', [seg]),
        ]);
      });
      final cache = MarkerBookCache(
        repository: store.repository,
        changes: store.changes,
      );
      await tester.runAsync(() => cache.ensureLoaded('בראשית', 'id:1'));
      ReaderHighlights.resetForTest();
      ReaderHighlights.register(MarkerReaderLayer(cache: () => cache));
      addTearDown(ReaderHighlights.resetForTest);
      Widget pane(String t) => SmartTextWidget(
        text: t,
        settings: const RenderSettings(fontSize: 18, fontFamily: 'Roboto'),
        highlightBookId: 'בראשית',
        highlightBookUid: 'id:1',
        highlightSectionIndex: 0,
        highlightSourceText: t,
      );
      Widget app(List<String> t) => MaterialApp(
        home: Scaffold(body: Column(children: [for (final x in t) pane(x)])),
      );
      await tester.pumpWidget(app([a]));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpWidget(app([a, b]));
      var frames = 0;
      while (tester.binding.hasScheduledFrame && frames < 300) {
        await tester.pump(const Duration(milliseconds: 16));
        frames++;
      }
      await tester.pumpWidget(const SizedBox());
      expect(frames, lessThan(20));
    });
  }
}
