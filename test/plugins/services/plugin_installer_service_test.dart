import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_grant.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_installer_service.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../../tools/calendar/support/calendar_alerts_fakes.dart';
import 'plugin_trust_token_test_support.dart';

class FakePluginRegistryRepository extends Mock
    implements PluginRegistryRepository {
  @override
  Future<List<PluginRemoval>> getPendingRemovals() async => const [];

  InstalledPlugin? plugin;
  final List<InstalledPlugin> savedPlugins = [];
  final Map<String, bool?> permissions = {};
  bool failAtomicSave = false;

  /// מה ש-getNextUserOrderForNewPlugin יחזיר. ברירת מחדל null = אין סדר ידני.
  int? nextUserOrderForNewPlugin;

  @override
  Future<InstalledPlugin?> getPlugin(String id) async => plugin;

  @override
  Future<void> savePlugin(InstalledPlugin plugin) async {
    savedPlugins.add(plugin);
  }

  @override
  Future<void> savePluginWithPermissions(
    InstalledPlugin plugin,
    Map<String, bool> grants,
  ) async {
    if (failAtomicSave) throw StateError('forced atomic save failure');
    savedPlugins.add(plugin);
    permissions.removeWhere((key, _) => key.startsWith('${plugin.pluginId}|'));
    for (final entry in grants.entries) {
      permissions['${plugin.pluginId}|${entry.key}'] = entry.value;
    }
  }

  @override
  Future<bool?> getPermission(String id, String perm) async =>
      permissions['$id|$perm'];

  @override
  Future<void> setPermission(String id, String perm, bool granted) async {
    permissions['$id|$perm'] = granted;
  }

  @override
  Future<List<PluginPermissionGrant>> getPluginPermissions(String id) async => [
    for (final entry in permissions.entries)
      if (entry.key.startsWith('$id|') && entry.value != null)
        PluginPermissionGrant(
          pluginId: id,
          permission: entry.key.substring(id.length + 1),
          granted: entry.value!,
          grantedAt: DateTime(2024),
        ),
  ];

  @override
  Future<int?> getNextUserOrderForNewPlugin() async =>
      nextUserOrderForNewPlugin;

  @override
  Future<bool> deletePlugin(
    InstalledPlugin approved, {
    bool Function()? isStillApproved,
    bool deleteCorrectionDrafts = false,
    bool reloadPluginList = true,
  }) async {
    if (plugin?.pluginId == approved.pluginId) plugin = null;
    return true;
  }

  @override
  Future<void> deleteRemovedPluginData(String pluginId) async {}
  @override
  Future<void> finishRemoval(String pluginId) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  PackageInfo.setMockInitialValues(
    appName: 'Otzaria',
    packageName: 'com.otzaria.app',
    version: '1.0.0',
    buildNumber: '1',
    buildSignature: '',
  );

  group('PluginInstallerService', () {
    late Directory tempDir;
    late PluginInstallerService installer;
    late FakePluginRegistryRepository repository;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('otzaria_installer_test_');
      AppPaths.debugOverrideDataRootPath(tempDir.path);
      repository = FakePluginRegistryRepository();
      installer = PluginInstallerService(
        repository: repository,
      );
    });

    tearDown(() {
      AppPaths.debugOverrideDataRootPath(null);
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'a hotfix build enforces plugin requirements on its hotfix version',
      () async {
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          PackageInfo.setMockInitialValues(
            appName: 'Otzaria',
            packageName: 'com.otzaria.app',
            version: '1.0.0',
            buildNumber: '1',
            buildSignature: '',
          );
        });
        // iOS מקפל את ה-hotfix לגרסת החנות; שאר הפלטפורמות רק לקוד הגרסה.
        for (final (platform, storeVersion) in [
          (TargetPlatform.iOS, '0.9.9801'),
          (TargetPlatform.windows, '0.9.98'),
        ]) {
          debugDefaultTargetPlatformOverride = platform;
          PackageInfo.setMockInitialValues(
            appName: 'Otzaria',
            packageName: 'com.otzaria.app',
            version: storeVersion,
            buildNumber: '99801',
            buildSignature: '',
          );
          for (final requirement in [
            ('0.9.99', null, false),
            ('0.9.98.2', null, false),
            ('0.9.98.1', '0.9.98.1', true),
            ('0.9.98', '0.9.98.1', true),
            ('0.9.98', '0.9.98', false),
            ('0.9.97', '0.9.97', false),
          ]) {
            final (minimum, maximum, compatible) = requirement;
            final archivePath = _writeArchive(tempDir, 'version.zip', {
              'schemaVersion': 1,
              'id': 'test.hotfix.version',
              'version': '1.0.0',
              'name': 'Hotfix Version',
              'entrypoint': 'index.html',
              'minAppVersion': minimum,
              'maxAppVersion': ?maximum,
            });
            final install = installer.prepareInstall(archivePath);
            if (compatible) {
              final prepared = await install;
              await Directory(prepared.tempDirPath).delete(recursive: true);
            } else {
              await expectLater(
                install,
                throwsA(
                  predicate(
                    (error) => error.toString().contains('אך מותקנת 0.9.98.1'),
                  ),
                ),
                reason: '$platform: $minimum..$maximum',
              );
            }
          }
        }
      },
    );

    test('prepareInstall accepts app.user_email.read permission', () async {
      final archivePath = _writeArchive(tempDir, 'plugin.zip', {
        'schemaVersion': 1,
        'id': 'test.user.email.plugin',
        'version': '1.0.0',
        'name': 'User Email',
        'entrypoint': 'index.html',
        'permissions': ['app.user_email.read'],
      });

      final preparedInstall = await installer.prepareInstall(archivePath);

      expect(preparedInstall.manifest.permissions, ['app.user_email.read']);
      await Directory(preparedInstall.tempDirPath).delete(recursive: true);
    });

    group('אמון קשור לארכיון שהותקן', () {
      const id = 'test.trust.plugin';
      late PluginTrustStore store;
      late PluginInstallerService trustInstaller;
      const manifest = {
        'schemaVersion': 1,
        'id': id,
        'version': '1.0.0',
        'name': 'Trust',
        'entrypoint': 'index.html',
      };
      PluginInstalledMark verifiedAt(String installPath) => PluginInstalledMark(
        '1.0.0',
        const PluginStoreTrust(isVerified: true),
        installPath,
      );

      setUp(() {
        store = PluginTrustStore(
          reader: () => null,
          writer: (_) async {},
          publicKey: testTrustPublicKey,
        );
        trustInstaller = PluginInstallerService(
          repository: repository,
          trustStore: store,
          alertsClient: FakeAlertsClient(),
        );
      });

      String shaOf(String path) =>
          sha256.convert(File(path).readAsBytesSync()).toString();

      String tokenFor(
        String sha, {
        String version = '1.0.0',
        bool isVerified = true,
        bool aiTorahContent = false,
        int iat = 3,
      }) => signTestTrustToken(
        uid: id,
        version: version,
        sha256: sha,
        isVerified: isVerified,
        aiTorahContent: aiTorahContent,
        iat: iat,
      );

      Future<void> install(PreparedInstall prepared) =>
          trustInstaller.finalizeInstall(
            prepared.tempDirPath,
            prepared.manifest,
            grantedPermissions: {
              for (final permission in effectiveManifestPermissions(
                prepared.manifest.permissions,
              ))
                permission: true,
            },
          );

      InstalledPlugin installedPlugin() => InstalledPlugin(
        pluginId: id,
        name: 'Trust',
        version: '1.0.0',
        installPath: p.join(tempDir.path, 'installed'),
        entrypointPath: 'index.html',
        enabled: true,
        pinned: false,
        manifest: PluginManifest.fromJson(manifest),
        installedAt: DateTime(2024),
        updatedAt: DateTime(2024),
      );

      test('prepareInstall מחשב SHA-256 של בתי הארכיון', () async {
        final archivePath = _writeArchive(tempDir, 'trust.otzplugin', manifest);
        final prepared = await trustInstaller.prepareInstall(archivePath);
        addTearDown(() => trustInstaller.cancelInstall(prepared.tempDirPath));
        expect(prepared.archiveSha256, shaOf(archivePath));
      });

      test('אסימון לוואי נשמר רק בסיום התקנה מוצלחת', () async {
        final archivePath = _writeArchive(tempDir, 'trust.otzplugin', manifest);
        File(
          '$archivePath.otztrust',
        ).writeAsStringSync(tokenFor(shaOf(archivePath)));

        final prepared = await trustInstaller.prepareInstall(archivePath);
        expect(store.artifactOf(id), isNull);
        expect(store.marks, isEmpty);

        await install(prepared);
        expect(
          store.artifactOf(id),
          PluginArtifact(version: '1.0.0', sha256: shaOf(archivePath)),
        );
        expect(store.marks, {
          id: verifiedAt(repository.savedPlugins.last.installPath),
        });
      });

      test('ZIP ידני אחר באותו מזהה עם אסימון של המקורי → אין סימון', () async {
        final genuine = _writeArchive(tempDir, 'genuine.otzplugin', manifest);
        final foreign = p.join(tempDir.path, 'foreign.otzplugin');
        final archive = Archive()
          ..addFile(ArchiveFile.string('manifest.json', jsonEncode(manifest)))
          ..addFile(ArchiveFile.string('index.html', '<html>other</html>'));
        File(foreign).writeAsBytesSync(ZipEncoder().encode(archive));
        expect(shaOf(foreign), isNot(shaOf(genuine)));
        File('$foreign.otztrust').writeAsStringSync(tokenFor(shaOf(genuine)));

        await install(await trustInstaller.prepareInstall(foreign));
        expect(store.marks, isEmpty);
      });

      test('ביטול לפני הסיום אינו משנה דבר', () async {
        final archivePath = _writeArchive(tempDir, 'trust.otzplugin', manifest);
        File(
          '$archivePath.otztrust',
        ).writeAsStringSync(tokenFor(shaOf(archivePath)));
        final prepared = await trustInstaller.prepareInstall(archivePath);
        await trustInstaller.cancelInstall(prepared.tempDirPath);
        expect(store.artifactOf(id), isNull);
        expect(store.latestIatOf(id), isNull);
      });

      test('התקנה של אותה גרסה שנדחתה אינה משנה את הסימון', () async {
        final installedSha = testSha('installed');
        await store.recordInstall(
          id,
          PluginArtifact(version: '1.0.0', sha256: installedSha),
          installPath: installedPlugin().installPath,
          sidecarToken: tokenFor(installedSha, iat: 2),
        );
        repository.plugin = installedPlugin();
        final archivePath = _writeArchive(tempDir, 'trust.otzplugin', manifest);
        File('$archivePath.otztrust').writeAsStringSync(
          tokenFor(
            shaOf(archivePath),
            isVerified: false,
            aiTorahContent: true,
            iat: 4,
          ),
        );

        await expectLater(
          trustInstaller.prepareInstall(archivePath),
          throwsA(isA<PluginOverwriteException>()),
        );
        expect(store.marks, {id: verifiedAt(installedPlugin().installPath)});
        expect(store.latestIatOf(id), 2);
        expect(
          store.artifactOf(id),
          PluginArtifact(version: '1.0.0', sha256: installedSha),
        );
      });

      test('אסימון יעד מהחנות נשמר רק כשהוא מעיד על הארכיון שהורד', () async {
        final archivePath = _writeArchive(tempDir, 'trust.otzplugin', manifest);
        await install(
          await trustInstaller.prepareInstall(
            archivePath,
            storeTrustToken: tokenFor(testSha('other build')),
          ),
        );
        expect(store.marks, isEmpty);

        repository.plugin = installedPlugin();
        await install(
          await trustInstaller.prepareInstall(
            archivePath,
            forceOverwrite: true,
            storeTrustToken: tokenFor(shaOf(archivePath), iat: 4),
          ),
        );
        expect(store.marks, {
          id: verifiedAt(repository.savedPlugins.last.installPath),
        });
      });

      test('הסרה ואז התקנה ידנית מחדש בלי אסימון → אין סימון', () async {
        final archivePath = _writeArchive(tempDir, 'trust.otzplugin', manifest);
        File(
          '$archivePath.otztrust',
        ).writeAsStringSync(tokenFor(shaOf(archivePath)));
        await install(await trustInstaller.prepareInstall(archivePath));
        expect(store.marks, {
          id: verifiedAt(repository.savedPlugins.last.installPath),
        });

        repository.plugin = installedPlugin();
        await trustInstaller.uninstallPlugin(id);
        expect(store.artifactOf(id), isNull);
        expect(store.marks, isEmpty);
        expect(store.latestIatOf(id), 3);

        repository.plugin = null;
        File('$archivePath.otztrust').deleteSync();
        await install(await trustInstaller.prepareInstall(archivePath));
        expect(store.marks, isEmpty);
      });

      test('סיום בלי prepareInstall מוחק את הרשומה הקודמת', () async {
        final sha = testSha('x');
        await store.recordInstall(
          id,
          PluginArtifact(version: '1.0.0', sha256: sha),
          installPath: installedPlugin().installPath,
          sidecarToken: tokenFor(sha),
        );
        final stagedDir = await tempDir.createTemp('staged_');
        await File(p.join(stagedDir.path, 'index.html')).writeAsString('x');
        await trustInstaller.finalizeInstall(
          stagedDir.path,
          PluginManifest.fromJson(manifest),
          grantedPermissions: {
            for (final permission in effectiveManifestPermissions(const []))
              permission: true,
          },
        );
        expect(store.artifactOf(id), isNull);
        expect(store.marks, isEmpty);
      });
    });

    test('prepareInstall rejects invalid toolTab icon name', () async {
      final archivePath = _writeArchive(tempDir, 'plugin_invalid_icon.zip', {
        'schemaVersion': 1,
        'id': 'test.invalid.icon.name',
        'version': '1.0.0',
        'name': 'Invalid Icon',
        'entrypoint': 'index.html',
        'contributes': {
          'toolTab': {
            'title': 'Invalid Icon',
            'iconName': 'calendar_24_light',
          },
        },
      });

      expect(
        () => installer.prepareInstall(archivePath),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('toolTab.iconName חייב להיות שם אייקון FluentUI'),
          ),
        ),
      );
    });

    test(
      'prepareInstall rejects malformed declarative startup fields',
      () async {
        final archivePath = _writeArchive(
          tempDir,
          'plugin_invalid_startup.zip',
          {
            'schemaVersion': 1,
            'id': 'test.invalid.startup',
            'version': '1.0.0',
            'name': 'Bad Startup',
            'entrypoint': 'index.html',
            'minAppVersion': '0.9.97',
            'permissions': ['app.startup_contributions'],
            'contributes': {
              'startup': {
                'toolbarItems': [
                  {
                    'id': 'button',
                    'title': 'Button',
                    'icon': 'apps_24_regular',
                  },
                ],
                'keepAlive': 'yes',
              },
            },
          },
        );

        expect(
          () => installer.prepareInstall(archivePath),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('keepAlive חייב להיות bool'),
            ),
          ),
        );
      },
    );

    test(
      'prepareInstall tolerates installed pre-release version without crashing',
      () async {
        repository.plugin = InstalledPlugin(
          pluginId: 'test.prerelease.plugin',
          name: 'Prerelease',
          version: '1.0.0-beta',
          installPath: tempDir.path,
          entrypointPath: 'index.html',
          enabled: true,
          pinned: false,
          manifest: _buildInstalledManifest(
            id: 'test.prerelease.plugin',
            version: '1.0.0',
            name: 'Prerelease',
          ),
          installedAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final archivePath = _writeArchive(tempDir, 'plugin_prerelease.zip', {
          'schemaVersion': 1,
          'id': 'test.prerelease.plugin',
          'version': '1.0.1',
          'name': 'Prerelease',
          'entrypoint': 'index.html',
        });

        final preparedInstall = await installer.prepareInstall(archivePath);
        expect(preparedInstall.manifest.version, '1.0.1');
        await Directory(preparedInstall.tempDirPath).delete(recursive: true);
      },
    );

    test('prepareInstall collects the previous permission decisions', () async {
      const pluginId = 'test.previous.grants';
      repository.plugin = InstalledPlugin(
        pluginId: pluginId,
        name: 'Prev Grants',
        version: '1.0.0',
        installPath: tempDir.path,
        entrypointPath: 'index.html',
        enabled: true,
        pinned: false,
        manifest: _buildInstalledManifest(
          id: pluginId,
          version: '1.0.0',
          name: 'Prev Grants',
          permissions: const ['app.info.read', 'notes.read'],
        ),
        installedAt: DateTime(2024),
        updatedAt: DateTime(2024),
      );
      repository.permissions['$pluginId|app.info.read'] = true;
      repository.permissions['$pluginId|notes.read'] = false;

      final archivePath = _writeArchive(tempDir, 'prev_grants.zip', {
        'schemaVersion': 1,
        'id': pluginId,
        'version': '1.0.1',
        'name': 'Prev Grants',
        'entrypoint': 'index.html',
        'permissions': ['app.info.read', 'notes.read', 'ui.feedback'],
      });

      final prepared = await installer.prepareInstall(archivePath);

      expect(
        prepared.previousGrantedPermissions,
        {
          'app.info.read': true,
          'notes.read': false,
        },
        reason: 'ui.feedback חדשה — אין עליה החלטה קודמת',
      );
      await Directory(prepared.tempDirPath).delete(recursive: true);
    });

    test('finalizeInstall stores the explicit permission decisions', () async {
      const pluginId = 'test.explicit.grants';
      final stagedDir = Directory.systemTemp.createTempSync(
        'otzaria_install_staging_',
      );
      File(p.join(stagedDir.path, 'index.html')).writeAsStringSync('<html/>');
      final manifest = _buildInstalledManifest(
        id: pluginId,
        version: '1.0.0',
        name: 'Explicit Grants',
        permissions: const [
          'app.startup_contributions',
          'reader.open',
        ],
      );

      await installer.finalizeInstall(
        stagedDir.path,
        manifest,
        grantedPermissions: const {
          'app.startup_contributions': false,
          'reader.open': true,
        },
      );

      expect(
        repository.savedPlugins.single.resolvedWindowsStorageOrigin,
        PluginWindowsStorageOrigin.isolated,
      );
      expect(repository.permissions, {
        '$pluginId|app.startup_contributions': false,
        '$pluginId|reader.open': true,
      });
    });

    test('התקנה חדשה מהחנות משאירה נתוני תוסף קודמים במקומם', () async {
      const pluginId = 'test.orphan.data';
      final dataDir = await Directory(
        await AppPaths.getPluginDataPath(pluginId),
      ).create(recursive: true);
      final userFile = File(p.join(dataDir.path, 'saved.txt'));
      await userFile.writeAsString('נתונים קיימים');
      final stagedDir = await tempDir.createTemp('staged_');
      await File(p.join(stagedDir.path, 'index.html')).writeAsString('<html/>');
      final manifest = _buildInstalledManifest(
        id: pluginId,
        version: '1.0.0',
        name: 'Local package',
        permissions: const [],
      );

      await expectLater(
        installer.finalizeNewInstall(
          stagedDir.path,
          manifest,
          grantedPermissions: const {},
        ),
        throwsA(isA<PluginInstallIdentityInUse>()),
      );

      expect(await userFile.readAsString(), 'נתונים קיימים');
      expect(await stagedDir.exists(), isFalse);
      expect(repository.savedPlugins, isEmpty);
    });

    test('finalizeInstall rejects an incomplete permission map', () async {
      const pluginId = 'test.incomplete.grants';
      final stagedDir = Directory.systemTemp.createTempSync(
        'otzaria_install_staging_',
      );
      File(p.join(stagedDir.path, 'index.html')).writeAsStringSync('<html/>');
      final manifest = _buildInstalledManifest(
        id: pluginId,
        version: '1.0.0',
        name: 'Incomplete Grants',
        permissions: const ['app.startup_contributions'],
      );

      await expectLater(
        installer.finalizeInstall(
          stagedDir.path,
          manifest,
          grantedPermissions: const {},
        ),
        throwsArgumentError,
      );

      expect(repository.savedPlugins, isEmpty);
      expect(repository.permissions, isEmpty);
    });

    test('כשל בשמירה משאיר את קבצי הגרסה הישנה פעילים', () async {
      const pluginId = 'test.filesystem.rollback';
      final oldInstallPath = await AppPaths.getPluginInstallPath(pluginId);
      final oldEntrypoint = File(p.join(oldInstallPath, 'index.html'));
      await oldEntrypoint.create(recursive: true);
      await oldEntrypoint.writeAsString('old-version');
      repository.plugin = InstalledPlugin(
        pluginId: pluginId,
        name: 'Filesystem Rollback',
        version: '1.0.0',
        installPath: oldInstallPath,
        entrypointPath: 'index.html',
        enabled: true,
        pinned: false,
        manifest: _buildInstalledManifest(
          id: pluginId,
          version: '1.0.0',
          name: 'Filesystem Rollback',
          permissions: const ['app.startup_contributions'],
        ),
        installedAt: DateTime(2024),
        updatedAt: DateTime(2024),
      );
      repository.permissions['$pluginId|app.startup_contributions'] = true;
      repository.failAtomicSave = true;
      final stagedDir = Directory(p.join(tempDir.path, 'new-release'))
        ..createSync();
      File(p.join(stagedDir.path, 'index.html')).writeAsStringSync(
        'new-version',
      );
      final newManifest = _buildInstalledManifest(
        id: pluginId,
        version: '2.0.0',
        name: 'Filesystem Rollback',
        permissions: const ['app.startup_contributions'],
      );

      await expectLater(
        installer.finalizeInstall(
          stagedDir.path,
          newManifest,
          grantedPermissions: const {'app.startup_contributions': false},
        ),
        throwsStateError,
      );

      expect(await oldEntrypoint.readAsString(), 'old-version');
      expect(repository.savedPlugins, isEmpty);
      expect(
        repository.permissions['$pluginId|app.startup_contributions'],
        isTrue,
      );
      final releases = Directory(p.dirname(oldInstallPath))
          .listSync()
          .whereType<Directory>()
          .where(
            (directory) => p.basename(directory.path).startsWith('.release-'),
          );
      expect(releases, isEmpty);
    });

    // #7339: דיסק נתונים שמתנתק באמצע (Win32 1006) אסור שישאיר תוסף רשום
    // עם release חלקי.
    for (final isUpdate in [true, false]) {
      test('כשל כתיבה באמצע ההעתקה אינו רושם release חלקי '
          '(${isUpdate ? 'עדכון' : 'התקנה'}, #7339)', () async {
        const pluginId = 'test.partial.write';
        final oldInstallPath = await AppPaths.getPluginInstallPath(pluginId);
        final oldEntrypoint = File(p.join(oldInstallPath, 'index.html'));
        if (isUpdate) {
          await oldEntrypoint.create(recursive: true);
          await oldEntrypoint.writeAsString('old-version');
          repository.plugin = InstalledPlugin(
            pluginId: pluginId,
            name: 'Partial Write',
            version: '1.0.0',
            installPath: oldInstallPath,
            entrypointPath: 'index.html',
            enabled: true,
            pinned: false,
            manifest: _buildInstalledManifest(
              id: pluginId,
              version: '1.0.0',
              name: 'Partial Write',
            ),
            installedAt: DateTime(2024),
            updatedAt: DateTime(2024),
          );
        }
        final sourceDir = Directory(p.join(tempDir.path, 'partial-source'))
          ..createSync();
        File(p.join(sourceDir.path, 'index.html')).writeAsStringSync('new');
        File(p.join(sourceDir.path, 'assets', 'app.js'))
          ..createSync(recursive: true)
          ..writeAsStringSync('js');

        await expectLater(
          IOOverrides.runZoned(
            () => installer.finalizeInstall(
              sourceDir.path,
              _buildInstalledManifest(
                id: pluginId,
                version: '2.0.0',
                name: 'Partial Write',
              ),
              grantedPermissions: const {},
            ),
            createDirectory: (path) =>
                p.basename(path) == 'assets' && path.contains('.release-')
                ? _FailingCreateDirectory(path)
                : _realDirectory(path),
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect(repository.savedPlugins, isEmpty);
        if (isUpdate) {
          expect(await oldEntrypoint.readAsString(), 'old-version');
        }
        final releases = Directory(p.dirname(oldInstallPath))
            .listSync()
            .where((e) => p.basename(e.path).startsWith('.release-'));
        expect(releases, isEmpty);
      });
    }

    test('commit מוצלח מצביע ל-release חדש ורק אז מוחק את הישן', () async {
      const pluginId = 'test.release.swap';
      final oldInstallPath = await AppPaths.getPluginInstallPath(pluginId);
      final oldEntrypoint = File(p.join(oldInstallPath, 'index.html'));
      await oldEntrypoint.create(recursive: true);
      await oldEntrypoint.writeAsString('old-version');
      repository.plugin = InstalledPlugin(
        pluginId: pluginId,
        name: 'Release Swap',
        version: '1.0.0',
        installPath: oldInstallPath,
        entrypointPath: 'index.html',
        enabled: true,
        pinned: false,
        manifest: _buildInstalledManifest(
          id: pluginId,
          version: '1.0.0',
          name: 'Release Swap',
        ),
        installedAt: DateTime(2024),
        updatedAt: DateTime(2024),
      );
      final sourceDir = Directory(p.join(tempDir.path, 'swap-source'))
        ..createSync();
      File(p.join(sourceDir.path, 'index.html')).writeAsStringSync(
        'new-version',
      );
      final newManifest = _buildInstalledManifest(
        id: pluginId,
        version: '2.0.0',
        name: 'Release Swap',
      );

      await installer.finalizeInstall(
        sourceDir.path,
        newManifest,
        grantedPermissions: const {},
      );

      expect(
        repository.savedPlugins.single.resolvedWindowsStorageOrigin,
        PluginWindowsStorageOrigin.legacyFile,
      );
      final activePath = repository.savedPlugins.single.installPath;
      expect(activePath, isNot(oldInstallPath));
      expect(p.dirname(activePath), p.dirname(oldInstallPath));
      expect(
        await File(p.join(activePath, 'index.html')).readAsString(),
        'new-version',
      );
      expect(await Directory(oldInstallPath).exists(), isFalse);
    });

    test('finalizeInstall preserves existingPlugin.userOrder on update — '
        'manual reorder must survive plugin updates/reinstalls', () async {
      const pluginId = 'test.reorder.persist';
      repository.plugin = InstalledPlugin(
        pluginId: pluginId,
        name: 'Reorder Pers',
        version: '1.0.0',
        installPath: tempDir.path,
        entrypointPath: 'index.html',
        enabled: true,
        pinned: true,
        manifest: _buildInstalledManifest(
          id: pluginId,
          version: '1.0.0',
          name: 'Reorder Pers',
        ),
        installedAt: DateTime(2024),
        updatedAt: DateTime(2024),
        userOrder: 7,
      );

      // מכינים tempDir שמדמה את מה ש-prepareInstall מייצר.
      final stagedDir = Directory.systemTemp.createTempSync(
        'otzaria_install_staging_',
      );
      File(p.join(stagedDir.path, 'manifest.json')).writeAsStringSync(
        jsonEncode({
          'schemaVersion': 1,
          'id': pluginId,
          'version': '1.0.1',
          'name': 'Reorder Pers',
          'entrypoint': 'index.html',
        }),
      );
      File(p.join(stagedDir.path, 'index.html')).writeAsStringSync('<html/>');

      final newManifest = PluginManifest.fromJson({
        'schemaVersion': 1,
        'id': pluginId,
        'version': '1.0.1',
        'name': 'Reorder Pers',
        'entrypoint': 'index.html',
      });

      await installer.finalizeInstall(
        stagedDir.path,
        newManifest,
        grantedPermissions: const {},
      );

      expect(repository.savedPlugins, hasLength(1));
      expect(
        repository.savedPlugins.single.userOrder,
        7,
        reason:
            'userOrder of the previously installed plugin must be '
            'preserved across updates — otherwise the user loses their '
            'manual ordering on every reinstall.',
      );
    });

    test(
      'finalizeInstall preserves showInTools=false on update — '
      'a plugin hidden from tools must stay hidden after an update',
      () async {
        const pluginId = 'test.hidden.persist';
        repository.plugin = InstalledPlugin(
          pluginId: pluginId,
          name: 'Hidden Pers',
          version: '1.0.0',
          installPath: tempDir.path,
          entrypointPath: 'index.html',
          enabled: true,
          pinned: false,
          showInTools: false,
          manifest: _buildInstalledManifest(
            id: pluginId,
            version: '1.0.0',
            name: 'Hidden Pers',
          ),
          installedAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final stagedDir = Directory.systemTemp.createTempSync(
          'otzaria_install_staging_',
        );
        File(p.join(stagedDir.path, 'manifest.json')).writeAsStringSync(
          jsonEncode({
            'schemaVersion': 1,
            'id': pluginId,
            'version': '1.0.1',
            'name': 'Hidden Pers',
            'entrypoint': 'index.html',
          }),
        );
        File(p.join(stagedDir.path, 'index.html')).writeAsStringSync('<html/>');

        final newManifest = PluginManifest.fromJson({
          'schemaVersion': 1,
          'id': pluginId,
          'version': '1.0.1',
          'name': 'Hidden Pers',
          'entrypoint': 'index.html',
        });

        await installer.finalizeInstall(
          stagedDir.path,
          newManifest,
          grantedPermissions: const {},
        );

        expect(repository.savedPlugins, hasLength(1));
        expect(
          repository.savedPlugins.single.showInTools,
          isFalse,
          reason:
              '"הסתר מהממשק" is a user decision — an update must not reset it.',
        );
      },
    );

    test('finalizeInstall leaves userOrder=null on a fresh first-time install '
        'when no other plugin has a manual order yet', () async {
      // אין plugin קיים — repository.plugin = null
      // וגם אין סדר ידני בשום תוסף אחר — nextUserOrderForNewPlugin = null
      const pluginId = 'test.fresh.install';

      final stagedDir = Directory.systemTemp.createTempSync(
        'otzaria_install_staging_',
      );
      File(p.join(stagedDir.path, 'manifest.json')).writeAsStringSync(
        jsonEncode({
          'schemaVersion': 1,
          'id': pluginId,
          'version': '1.0.0',
          'name': 'Fresh',
          'entrypoint': 'index.html',
        }),
      );
      File(p.join(stagedDir.path, 'index.html')).writeAsStringSync('<html/>');

      final newManifest = PluginManifest.fromJson({
        'schemaVersion': 1,
        'id': pluginId,
        'version': '1.0.0',
        'name': 'Fresh',
        'entrypoint': 'index.html',
      });

      await installer.finalizeInstall(
        stagedDir.path,
        newManifest,
        grantedPermissions: const {},
      );

      expect(
        repository.savedPlugins.single.userOrder,
        isNull,
        reason:
            'a fresh install with no prior manual order should '
            'default to manifest order',
      );
    });

    test('finalizeInstall assigns userOrder=max+1 for a new plugin when '
        'others were already ordered manually — preserves the manual block '
        'and appends the new plugin at the end', () async {
      // user already reordered some plugins — repository tells us the next
      // free slot is 3 (i.e. existing manual orders were 0,1,2).
      repository.plugin = null; // new install
      repository.nextUserOrderForNewPlugin = 3;

      const pluginId = 'test.append.after.manual';
      final stagedDir = Directory.systemTemp.createTempSync(
        'otzaria_install_staging_',
      );
      File(p.join(stagedDir.path, 'manifest.json')).writeAsStringSync(
        jsonEncode({
          'schemaVersion': 1,
          'id': pluginId,
          'version': '1.0.0',
          'name': 'New',
          'entrypoint': 'index.html',
        }),
      );
      File(p.join(stagedDir.path, 'index.html')).writeAsStringSync('<html/>');

      final newManifest = PluginManifest.fromJson({
        'schemaVersion': 1,
        'id': pluginId,
        'version': '1.0.0',
        'name': 'New',
        'entrypoint': 'index.html',
      });

      await installer.finalizeInstall(
        stagedDir.path,
        newManifest,
        grantedPermissions: const {},
      );

      expect(
        repository.savedPlugins.single.userOrder,
        3,
        reason:
            'new plugin must inherit max+1 so it lands AFTER the '
            'manually-ordered block, not before it',
      );
    });
  });
}

/// כותב חבילת תוסף מינימלית (manifest + entrypoint) ומחזיר את נתיב ה-zip.
String _writeArchive(
  Directory dir,
  String fileName,
  Map<String, dynamic> manifest,
) {
  final archive = Archive()
    ..addFile(ArchiveFile.string('manifest.json', jsonEncode(manifest)))
    ..addFile(ArchiveFile.string('index.html', '<html></html>'));
  final archivePath = p.join(dir.path, fileName);
  File(archivePath).writeAsBytesSync(ZipEncoder().encode(archive));
  return archivePath;
}

PluginManifest _buildInstalledManifest({
  required String id,
  required String version,
  required String name,
  List<String> permissions = const [],
}) {
  return PluginManifest(
    schemaVersion: 1,
    id: id,
    name: name,
    version: version,
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '0.0.0',
    sdkVersion: '1.x',
    permissions: permissions,
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: name,
    toolTabOrder: 900,
    defaultPinned: false,
    publishedDataTypes: const [],
  );
}

/// [Directory] אמיתי, שנבנה מחוץ ל-IOOverrides של הבדיקה.
Directory _realDirectory(String path) =>
    IOOverrides.runWithIOOverrides(() => Directory(path), _NoOverrides());

final class _NoOverrides extends IOOverrides {}

/// תיקייה שיצירתה נכשלת כמו בדיסק שהתנתק באמצע הכתיבה.
class _FailingCreateDirectory implements Directory {
  _FailingCreateDirectory(this.path);

  @override
  final String path;

  @override
  Future<Directory> create({bool recursive = false}) async =>
      throw FileSystemException(
        'The volume for a file has been externally altered',
        path,
        const OSError('externally altered', 1006),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
