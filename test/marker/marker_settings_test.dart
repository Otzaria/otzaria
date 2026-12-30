import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/models/marker_query.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

void main() {
  late Directory hiveDir;
  late MarkerSettings settings;
  var notified = 0;
  void count() => notified++;

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp('marker_settings_');
    Hive.init(hiveDir.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
    await Settings.init(cacheProvider: HiveCache());
    settings = MarkerSettings.instance..addListener(count);
  });

  tearDownAll(() async {
    settings.removeListener(count);
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  setUp(() => notified = 0);

  test('the toolbar button is off in fresh settings', () {
    expect(settings.showToolbarButton, isFalse);
  });

  test('a write from elsewhere is read back and notifies', () async {
    await Settings.setValue<String>(
      MarkerSettings.keyHiddenBooks,
      jsonEncode(['בראשית']),
    );
    await pumpEventQueue();
    expect(settings.isBookHidden('בראשית'), isTrue);
    expect(notified, 1);

    final reversed = MarkerPalette(
      colors: MarkerPalette.defaults().colors.reversed.toList(),
    );
    await Settings.setValue<String>(
      MarkerSettings.keyPalette,
      reversed.encode(),
    );
    await pumpEventQueue();
    expect(settings.palette, reversed);
    expect(notified, 2);
  });

  test('its own write notifies once, not again from the storage', () async {
    await settings.setBookHidden('שמות', true);
    await settings.setPalette(MarkerPalette.defaults());
    await pumpEventQueue();
    expect(notified, 2);
    expect(settings.isBookHidden('שמות'), isTrue);
  });

  test(
    'a switch notifies once for its own write and once from elsewhere',
    () async {
      await settings.setShowToolbarButton(true);
      await pumpEventQueue();
      expect(notified, 1);
      expect(settings.showToolbarButton, isTrue);

      await Settings.setValue<bool>(MarkerSettings.keyShowToolbarButton, false);
      await pumpEventQueue();
      expect(notified, 2);
      expect(settings.showToolbarButton, isFalse);

      // כתיבה של אותו ערך אינה שינוי.
      await settings.setShowToolbarButton(false);
      await pumpEventQueue();
      expect(notified, 2);
    },
  );

  test('saving the list order notifies nobody', () async {
    await settings.setListOrder(MarkerSort.oldest, MarkerGroup.book);
    await pumpEventQueue();
    expect(notified, 0);
    expect(settings.sort, MarkerSort.oldest);
    expect(settings.group, MarkerGroup.book);
  });

  test('keys of other features are ignored', () async {
    await Settings.setValue<bool>('key-some-other-setting', true);
    await pumpEventQueue();
    expect(notified, 0);
  });

  group('hidden books', () {
    setUp(() async {
      await Settings.setValue<String>(MarkerSettings.keyHiddenBooks, '[]');
      await pumpEventQueue();
    });

    test('two books with the same title hide apart by their ids', () async {
      await settings.setBookHidden('בראשית', true, bookUid: 'id:9');
      expect(settings.isBookHidden('בראשית', bookUid: 'id:9'), isTrue);
      expect(settings.isBookHidden('בראשית', bookUid: 'id:1'), isFalse);
      expect(
        settings.isBookHidden('בראשית', bookUid: 'id:9|version:מהדורה'),
        isFalse,
      );
      expect(
        settings.isBookHidden('בראשית', pdf: true, bookUid: 'id:9'),
        isFalse,
      );

      await settings.setBookHidden('בראשית', true, bookUid: 'id:1');
      await settings.setBookHidden('בראשית', false, bookUid: 'id:9');
      expect(settings.isBookHidden('בראשית', bookUid: 'id:1'), isTrue);
      expect(settings.isBookHidden('בראשית', bookUid: 'id:9'), isFalse);
    });

    test('a title stored before the ids still hides every such book', () async {
      await Settings.setValue<String>(
        MarkerSettings.keyHiddenBooks,
        jsonEncode(['בראשית', 'pdf:שמות']),
      );
      await pumpEventQueue();
      expect(settings.isBookHidden('בראשית', bookUid: 'id:1'), isTrue);
      expect(settings.isBookHidden('בראשית', bookUid: 'id:9'), isTrue);
      expect(
        settings.isBookHidden('שמות', pdf: true, bookUid: 'doc:x'),
        isTrue,
      );
      expect(settings.isBookHidden('שמות', bookUid: 'id:2'), isFalse);

      // הצגה של אחד הספרים מסירה את המפתח שהסתיר את כולם.
      await settings.setBookHidden('בראשית', false, bookUid: 'id:1');
      expect(settings.isBookHidden('בראשית', bookUid: 'id:9'), isFalse);
      expect(settings.hiddenBooks, {'pdf:שמות'});
    });

    test('a book whose id is not stable is hidden by its title', () async {
      const path = 'בראשית|תנך|txt|/library/בראשית.txt';
      await settings.setBookHidden('בראשית', true, bookUid: path);
      expect(settings.hiddenBooks, {'בראשית'});
      expect(settings.isBookHidden('בראשית', bookUid: 'id:1'), isTrue);
      await settings.setBookHidden('בראשית', false, bookUid: path);
      expect(settings.hiddenBooks, isEmpty);
    });

    test('without an id, a book of a hidden title counts as hidden', () async {
      await settings.setBookHidden('בראשית', true, bookUid: 'id:9');
      expect(settings.isBookHidden('בראשית'), isTrue);
      // הסתרה בלי מזהה של ספר שכבר נראה מוסתר אינה מוסיפה מפתח.
      await settings.setBookHidden('בראשית', true);
      expect(settings.hiddenBooks, hasLength(1));
      await settings.setBookHidden('בראשית', false);
      expect(settings.isBookHidden('בראשית', bookUid: 'id:9'), isFalse);
      expect(settings.hiddenBooks, isEmpty);
    });

    test('a key keeps the id and the title apart', () {
      for (final book in [
        (title: 'בראשית', uid: 'id:1', pdf: false),
        (title: 'ספר @3: עם סימנים', uid: 'doc:a|v2:b:c', pdf: true),
        (title: 'בראשית', uid: null, pdf: true),
      ]) {
        final key = MarkerSettings.hiddenKey(
          book.title,
          pdf: book.pdf,
          bookUid: book.uid,
        );
        expect(MarkerSettings.bookOfHiddenKey(key), book);
      }
      expect(MarkerSettings.bookOfHiddenKey('@99:short'), (
        title: '@99:short',
        uid: null,
        pdf: false,
      ));
    });
  });
}
