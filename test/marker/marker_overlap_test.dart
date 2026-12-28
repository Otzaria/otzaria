import 'dart:io';

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_paint.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';
const ReaderHighlightTarget _book = (
  bookTitle: 'בראשית',
  bookUid: 'id:1',
  bookVersion: null,
);

/// סימון של המרקר והדגשות של שני תוספים על אותו טקסט. מזהי התוספים משני צדי
/// המזהה של המרקר בסדר האלפביתי.
const _first = 'a.plugin';
const _second = 'z.plugin';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;
  late MarkerDatabase db;
  late MarkerRepository repository;
  late MarkerChanges changes;
  late MarkerBookCache cache;

  Future<void> openReader() async {
    cache = MarkerBookCache(repository: repository, changes: changes);
    ReaderHighlights.layer = () => MarkerReaderLayer(cache: () => cache);
    await cache.ensureLoaded('בראשית', 'id:1');
  }

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('marker_overlap_');
    Hive.init(hiveDir.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
    await Settings.init(cacheProvider: HiveCache());
    MarkerSettings.instance.reload();
    (:db, :repository, :changes) = openTestMarkerStore();
    await openReader();
  });

  void unloadPlugins() {
    PluginHighlightRegistry.instance
      ..removePlugin(_first)
      ..removePlugin(_second);
  }

  tearDown(() async {
    unloadPlugins();
    ReaderHighlights.layer = null;
    db.close();
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  void load(String plugin, String phrase, String color) =>
      PluginHighlightRegistry.instance.setHighlight(
        ownerPluginId: plugin,
        payload: {
          'highlightId': 'same-id',
          'bookId': 'בראשית',
          'bookUid': 'id:1',
          'sectionIndex': 0,
          'range': anchorFor(_line, phrase).toJson(),
          'style': {'backgroundColor': color},
        },
      );

  /// מה שמצויר, מהעליון לתחתון.
  List<(String, String, String)> painted() {
    final highlights = ReaderHighlights.forSection(
      _book,
      0,
      sourceText: () => _line,
    );
    final rendered = const PluginHighlightRenderer().renderWithRanges(
      bookId: 'בראשית',
      sectionIndex: 0,
      rawText: _line,
      processedHtml: _line,
      highlights: highlights,
    );
    return [
      for (final range in rendered.ranges)
        (
          range.highlight.ownerPluginId,
          range.highlight.style.backgroundColor,
          rendered.text.characters.getRange(range.start, range.end).string,
        ),
    ];
  }

  for (final (kind, mark, first, second) in [
    ('full', 'אלהים את', 'אלהים את', 'אלהים את'),
    ('partial', 'ברא אלהים', 'אלהים את', 'את השמים'),
    ('nested', 'ברא אלהים את השמים', 'אלהים את', 'את'),
    ('adjacent', 'ברא', 'אלהים', 'את'),
  ]) {
    test(
      '$kind overlap: the same after a restart, and each on its own',
      () async {
        final saved = (await repository.create(
          draftFor([segmentFor(0, _line, mark)]),
          colorOf('green'),
        )).highlight;
        await pumpEventQueue();
        load(_first, first, '#112233');
        load(_second, second, '#445566');
        final before = painted();
        expect(before.map((p) => p.$1), [
          _first,
          kMarkerHighlightOwner,
          _second,
        ]);
        expect(before.map((p) => p.$3), [first, mark, second]);

        // הפעלה מחדש: המרקר נקרא מהמסד, והתוספים נטענים בסדר הפוך.
        unloadPlugins();
        cache.dispose();
        await openReader();
        load(_second, second, '#445566');
        load(_first, first, '#112233');
        expect(painted(), before);

        // עריכה ומחיקה לפי מזהה ובעלים אינן נוגעות באחרים, גם באותו מזהה.
        PluginHighlightRegistry.instance.updateHighlight(
          ownerPluginId: _first,
          payload: {
            'highlightId': 'same-id',
            'style': {'backgroundColor': '#778899'},
          },
        );
        expect(painted(), [
          (_first, '#778899', first),
          ...before.skip(1),
        ]);
        PluginHighlightRegistry.instance.clearHighlight(
          ownerPluginId: _first,
          highlightId: 'same-id',
        );
        expect(painted(), before.skip(1));
        await repository.delete([saved.id]);
        await pumpEventQueue();
        expect(painted(), [before.last]);
      },
    );
  }
}
