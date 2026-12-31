import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/data/data_providers/shared_preferences_cache.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// האחסונים האמיתיים של ההגדרות: Hive, ומה שמחליף אותו כשהקובץ לא נפתח.
const realSettingsStores = [
  ('Hive', useHiveSettings),
  ('shared_preferences', usePreferencesSettings),
];

Future<void> useHiveSettings() async {
  final root = await Directory.systemTemp.createTemp('settings_set_all_');
  AppPaths.debugOverrideDataRootPath(root.path);
  Hive.init(root.path);
  addTearDown(() async {
    await Hive.close();
    AppPaths.debugOverrideDataRootPath(null);
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // Windows: הקובץ עוד נעול רגע אחרי הסגירה; תיקייה זמנית.
    }
  });
  await Settings.init(cacheProvider: HiveCache());
}

Future<void> usePreferencesSettings() async {
  SharedPreferences.setMockInitialValues({});
  await Settings.init(cacheProvider: SharePreferenceCache());
}
