import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';
const ReaderHighlightTarget _book = (
  bookTitle: 'בראשית',
  bookUid: 'id:1',
  bookVersion: null,
);

class _Reveal extends ChangeNotifier implements PluginHighlightRevealService {
  @override
  PluginHighlight? get highlight => null;

  @override
  bool get hasListeners => super.hasListeners;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;
  late MarkerDatabase db;
  late MarkerRepository repository;
  late MarkerBookCache cache;
  late MarkerReaderLayer layer;

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('marker_layer_');
    Hive.init(hiveDir.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
    await Settings.init(cacheProvider: HiveCache());
    MarkerSettings.instance.reload();
    final store = openTestMarkerStore();
    db = store.db;
    repository = store.repository;
    cache = MarkerBookCache(repository: repository, changes: store.changes);
    layer = MarkerReaderLayer(cache: () => cache);
  });

  tearDown(() async {
    PluginHighlightRevealService.instance.clear();
    db.close();
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  test('a new mark notifies only its own section', () async {
    await cache.ensureLoaded('בראשית', 'id:1');
    var first = 0;
    var second = 0;
    void onFirst() => first++;
    void onSecond() => second++;
    layer.sectionListenable(_book, 0).addListener(onFirst);
    layer.sectionListenable(_book, 1).addListener(onSecond);

    await repository.create(
      draftFor([segmentFor(0, _line, 'השמים')]),
      colorOf('green'),
    );
    await pumpEventQueue();

    expect(first, 1);
    expect(second, 0);
    expect(layer.hasSection(_book, 0), isTrue);
    expect(layer.hasSection(_book, 1), isFalse);
    expect(layer.forSection(_book, 0, Brightness.light), hasLength(1));
    layer.sectionListenable(_book, 0).removeListener(onFirst);
    layer.sectionListenable(_book, 1).removeListener(onSecond);
  });

  test('an alternate version is a book of its own', () async {
    await repository.create(
      draftFor([segmentFor(0, _line, 'השמים')]),
      colorOf('green'),
    );
    const version = (
      bookTitle: 'בראשית',
      bookUid: 'id:1',
      bookVersion: 'מהדורה אחרת',
    );
    await cache.ensureLoaded('בראשית', 'id:1');
    await cache.ensureLoaded('בראשית', 'id:1|version:מהדורה אחרת');

    expect(layer.forSection(_book, 0, Brightness.light), hasLength(1));
    expect(layer.forSection(version, 0, Brightness.light), isEmpty);
  });

  test('reveals are followed only while a row listens', () {
    final reveal = _Reveal();
    final layer = MarkerReaderLayer(cache: () => cache, reveal: reveal);
    void first() {}
    void second() {}

    layer.sectionListenable(_book, 0).addListener(first);
    layer.sectionListenable(_book, 3).addListener(second);
    expect(reveal.hasListeners, isTrue);
    layer.sectionListenable(_book, 0).removeListener(first);
    expect(reveal.hasListeners, isTrue);
    layer.sectionListenable(_book, 3).removeListener(second);
    expect(reveal.hasListeners, isFalse);

    layer.sectionListenable(_book, 0).addListener(first);
    expect(reveal.hasListeners, isTrue);
    layer.sectionListenable(_book, 0).removeListener(first);
  });

  test('revealing a mark rebuilds only the sections it is in', () async {
    await repository.create(
      draftFor([segmentFor(1, _line, 'השמים')]),
      colorOf('green'),
    );
    await cache.ensureLoaded('בראשית', 'id:1');
    var first = 0;
    var second = 0;
    void onFirst() => first++;
    void onSecond() => second++;
    layer.sectionListenable(_book, 0).addListener(onFirst);
    layer.sectionListenable(_book, 1).addListener(onSecond);

    final piece = layer.forSection(_book, 1, Brightness.light).single;
    PluginHighlightRevealService.instance.reveal(piece);

    expect(first, 0);
    expect(second, 1);
    layer.sectionListenable(_book, 0).removeListener(onFirst);
    layer.sectionListenable(_book, 1).removeListener(onSecond);
  });

  test('a section counts only marks that reach it', () async {
    await repository.create(
      draftFor([segmentFor(0, _line, 'השמים'), segmentFor(2, _line, 'הארץ')]),
      colorOf('green'),
    );
    await cache.ensureLoaded('בראשית', 'id:1');

    expect(layer.hasSection(_book, 0), isTrue);
    expect(layer.hasSection(_book, 1), isFalse);
    expect(layer.hasSection(_book, 2), isTrue);
  });

  test(
    'revealing a mark skips a section that holds only other marks',
    () async {
      await repository.create(
        draftFor([segmentFor(0, _line, 'השמים')]),
        colorOf('green'),
      );
      await repository.create(
        draftFor([segmentFor(1, _line, 'הארץ')]),
        colorOf('green'),
      );
      await cache.ensureLoaded('בראשית', 'id:1');
      var first = 0;
      var second = 0;
      void onFirst() => first++;
      void onSecond() => second++;
      layer.sectionListenable(_book, 0).addListener(onFirst);
      layer.sectionListenable(_book, 1).addListener(onSecond);

      final piece = layer.forSection(_book, 0, Brightness.light).single;
      PluginHighlightRevealService.instance.reveal(piece);

      expect(first, 1);
      expect(second, 0);
      layer.sectionListenable(_book, 0).removeListener(onFirst);
      layer.sectionListenable(_book, 1).removeListener(onSecond);
    },
  );

  test('equal targets give equal listenables', () {
    expect(
      layer.sectionListenable(_book, 3),
      layer.sectionListenable(_book, 3),
    );
    expect(
      layer.sectionListenable(_book, 3),
      isNot(layer.sectionListenable(_book, 4)),
    );
  });
}
