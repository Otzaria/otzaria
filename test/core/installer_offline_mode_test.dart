import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

/// המתקין כותב offline_install.marker כשאין רשת בזמן ההתקנה (issue #6996).
void main() {
  late Directory installDir;

  setUp(() async {
    installDir = await Directory.systemTemp.createTemp('otzaria-6996-');
    AppPaths.debugOverrideResolvedExecutable(
      p.join(installDir.path, 'otzaria.exe'),
    );
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(() async {
    AppPaths.debugOverrideResolvedExecutable(null);
    await installDir.delete(recursive: true);
  });

  void writeMarker() => File(
    p.join(installDir.path, AppPaths.offlineInstallMarkerFileName),
  ).writeAsStringSync('[Install]\nOffline=1\n');

  test('התקנה בלי רשת: ההפעלה הראשונה במצב מנותק', () async {
    writeMarker();
    await AppPaths.applyInstallerOfflineMode();
    expect(Settings.getValue<bool>(SettingsRepository.keyOfflineMode), isTrue);
  });

  test('בחירת המשתמש נשמרת גם כשהמתקין לא מצא רשת', () async {
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    writeMarker();
    await AppPaths.applyInstallerOfflineMode();
    expect(
      Settings.getValue<bool>(SettingsRepository.keyOfflineMode),
      isFalse,
    );
  });

  test('התקנה עם רשת: ההגדרה נשארת בברירת המחדל', () async {
    await AppPaths.applyInstallerOfflineMode();
    expect(Settings.containsKey(SettingsRepository.keyOfflineMode), isFalse);
  });
}
