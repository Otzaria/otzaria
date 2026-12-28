import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

/// קובץ נפרד: המופע היחיד נוגע בהגדרות לפני [Settings.init], כמו בעלייה.
void main() {
  test(
    'touched before the settings are ready, it still follows them',
    () async {
      expect(Settings.isInitialized, isFalse);
      final settings = MarkerSettings.instance;
      var notified = 0;
      void count() => notified++;
      settings.addListener(count);
      addTearDown(() => settings.removeListener(count));
      expect(settings.palette, MarkerPalette.defaults());
      expect(settings.hiddenBooks, isEmpty);

      final hiveDir = await Directory.systemTemp.createTemp('marker_lazy_');
      addTearDown(() async {
        await Hive.close();
        await hiveDir.delete(recursive: true);
      });
      Hive.init(hiveDir.path);
      await Hive.openBox<dynamic>(HiveCache.keyName);
      await Settings.init(cacheProvider: HiveCache());

      // הערך שנשמר נקרא, לא ברירת המחדל שנמסרה לפני האתחול.
      await Settings.setValue<String>(
        MarkerSettings.keyHiddenBooks,
        jsonEncode(['בראשית']),
      );
      expect(settings.isBookHidden('בראשית'), isTrue);

      final reversed = MarkerPalette(
        colors: MarkerPalette.defaults().colors.reversed.toList(),
      );
      await Settings.setValue<String>(
        MarkerSettings.keyPalette,
        reversed.encode(),
      );
      await pumpEventQueue();
      expect(settings.palette, reversed);
      expect(notified, 1);
    },
  );
}
