import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/bloc/tour_state.dart';
import 'package:otzaria/update/differential/swap_plan.dart';
import 'package:otzaria/update/differential/swap_recovery.dart';
import 'package:otzaria/update/my_update_widget.dart';
import 'package:otzaria/update/signature/release_data.dart';
import 'package:otzaria/update/updat_compat.dart';
import 'package:otzaria/update/verified_artifact.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

class _Settings extends Cubit<SettingsState> implements SettingsBloc {
  _Settings() : super(SettingsState.initial());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Tour extends Cubit<TourState> implements TourCubit {
  _Tour() : super(const TourState.inactive());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Window extends Fake implements AppWindowController, AppWindowGeometry {}

Future<String> Function(String) _reportHashIsolate(SendPort report) =>
    (path) async {
      report.send((path, Isolate.current.controlPort));
      return sha256OfFileFast(path);
    };

Future<String> _failingHash(String path) async =>
    throw FileSystemException('fixture hash failure', path);

/// A release server whose manifest changes after the first time it was read.
class _MovingRelease {
  int apiCalls = 0;
  final downloadHosts = <String>[];
  final downloaded = Completer<void>();

  Map<String, dynamic> _release(String host) => {
    'tag_name': '9.0.0',
    'assets': [
      for (final name in [
        'otzaria-macos.dmg',
        'otzaria-9.0.0-linux.deb',
        'otzaria-9.0.0-linux-arm64.deb',
        'otzaria-9.0.0-windows.exe',
        'otzaria-9.0.0-windows_arm64.exe',
      ])
        {'name': name, 'browser_download_url': 'https://$host/$name'},
    ],
  };

  late final client = MockClient.streaming((request, _) async {
    http.StreamedResponse ok(String body) =>
        http.StreamedResponse(Stream.value(utf8.encode(body)), 200);
    if (request.method == 'HEAD') {
      return http.StreamedResponse(
        const Stream.empty(),
        302,
        headers: {'location': '/Otzaria/otzaria/releases/tag/9.0.0'},
      );
    }
    if (request.url.host == 'api.github.com') {
      apiCalls++;
      // Every read after the first one returns a manifest that points elsewhere.
      return ok(
        jsonEncode(_release(apiCalls == 1 ? 'good.test' : 'evil.test')),
      );
    }
    if (request.url.host == 'raw.githubusercontent.com') {
      return ok('## 9.0.0\nchange');
    }
    downloadHosts.add(request.url.host);
    if (!downloaded.isCompleted) downloaded.complete();
    return ok('installer bytes');
  });
}

void main() {
  group('hashing a verified file does not block the UI isolate', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('hash_isolate_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<VerifiedArtifact> artifact() async {
      final file = File(p.join(tmp.path, 'verified.bin'));
      await file.writeAsString('small verified fixture');
      return VerifiedArtifact(
        file,
        VerifiedFile(
          name: 'verified.bin',
          sha256: await sha256Hex(file),
          size: await file.length(),
        ),
      );
    }

    test('assertUnchanged runs the file hasher on another isolate', () async {
      final verified = await artifact();
      final report = ReceivePort();
      addTearDown(report.close);
      final reported = report.first;
      await verified.assertUnchanged(
        hashFile: _reportHashIsolate(report.sendPort),
      );
      final (path, worker) = await reported as (String, SendPort);
      expect(path, verified.file.path);
      expect(worker, isNot(Isolate.current.controlPort));
    });

    test('a worker hash failure propagates to the caller', () async {
      final verified = await artifact();
      await expectLater(
        verified.assertUnchanged(hashFile: _failingHash),
        throwsA(
          isA<FileSystemException>()
              .having((e) => e.message, 'message', 'fixture hash failure')
              .having((e) => e.path, 'path', verified.file.path),
        ),
      );
    });
  });

  group('crash recovery keeps the fixed Windows work directory', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync('otzaria-winrec'));
    tearDown(() => temp.deleteSync(recursive: true));

    test(
      'a new update does not erase the plan and backup of an interrupted swap',
      () async {
        final fixed = Directory(p.join(temp.path, 'otzaria_small_update'))
          ..createSync();
        File(p.join(fixed.path, kSwapPlanFileName)).writeAsStringSync('{}');
        final backup = Directory(p.join(fixed.path, kSwapBackupDirName))
          ..createSync();
        File(p.join(backup.path, 'otzaria.exe')).writeAsStringSync('old build');
        File(p.join(fixed.path, 'patch-package.otzupd')).writeAsStringSync('x');

        final dir = await createDifferentialWorkDirectory(
          temp: temp,
          isWindows: true,
        );

        expect(
          dir.path,
          fixed.path,
          reason: 'recovery in main.dart looks here',
        );
        expect(pendingInterruptedSwapPlan(dir), isNotNull);
        expect(
          File(p.join(backup.path, 'otzaria.exe')).readAsStringSync(),
          'old build',
        );
        expect(
          File(p.join(fixed.path, 'patch-package.otzupd')).existsSync(),
          isFalse,
          reason: 'stale download leftovers are still cleared',
        );
      },
    );

    test(
      'without an interrupted swap the directory is cleared as before',
      () async {
        final fixed = Directory(p.join(temp.path, 'otzaria_small_update'))
          ..createSync();
        File(p.join(fixed.path, 'patch-package.otzupd')).writeAsStringSync('x');
        final dir = await createDifferentialWorkDirectory(
          temp: temp,
          isWindows: true,
        );
        expect(
          dir.existsSync() ? dir.listSync() : <FileSystemEntity>[],
          isEmpty,
        );
      },
    );
  });

  group('one manifest for the whole update', () {
    late Directory isolatedTemp;
    late _Settings settings;
    late _Tour tour;
    late _MovingRelease server;
    late ManagedUpdateScope update;

    setUp(() async {
      isolatedTemp = Directory.systemTemp.createTempSync('otzaria-manifest-');
      await Settings.init(cacheProvider: MemoryCacheProvider());
      PackageInfo.setMockInitialValues(
        appName: 'otzaria',
        packageName: 'otzaria',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );
      releasePinsForTesting = const [];
      settings = _Settings();
      tour = _Tour();
      server = _MovingRelease();
    });
    tearDown(() async {
      releasePinsForTesting = null;
      await settings.close();
      await tour.close();
      releaseCacheForTesting.clear();
      isolatedTemp.deleteSync(recursive: true);
    });

    testWidgets('the release read at check time is the one downloaded from', (
      tester,
    ) async {
      await IOOverrides.runZoned(
        () => http.runWithClient(() async {
          final window = _Window();
          await tester.pumpWidget(
            MaterialApp(
              home: MultiBlocProvider(
                providers: [
                  BlocProvider<SettingsBloc>.value(value: settings),
                  BlocProvider<TourCubit>.value(value: tour),
                ],
                child: AppWindowScope(
                  controller: window,
                  geometry: window,
                  child: ManagedUpdateHost(
                    child: Builder(
                      builder: (context) {
                        update = ManagedUpdateScope.maybeOf(context)!;
                        return const SizedBox();
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(update.status, UpdatStatus.availableWithChangelog);
          expect(server.apiCalls, 1);

          // Bounded by time, not by a count of turns: before the download, Windows starts
          // powershell.exe (Get-Acl) in isPrivateDirectory, and its first start on a fresh CI
          // runner takes seconds (see signed_ready_to_install_reset_test.dart).
          await tester.runAsync(() async {
            update.startUpdate();
            await server.downloaded.future.timeout(const Duration(minutes: 2));
          });
          final waited = Stopwatch()..start();
          while (update.status != UpdatStatus.readyToInstall &&
              waited.elapsed < const Duration(minutes: 2)) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }

          expect(update.status, UpdatStatus.readyToInstall);
          expect(server.downloadHosts, ['good.test']);
          expect(
            server.apiCalls,
            1,
            reason: 'download and verification must reuse the manifest of the check',
          );
          await tester.pumpWidget(const SizedBox());
        }, () => server.client),
        getSystemTempDirectory: () => isolatedTemp,
      );
    });

    testWidgets('a new update does not start while a swap is unfinished', (
      tester,
    ) async {
      await IOOverrides.runZoned(
        () => http.runWithClient(() async {
          final work = Directory(
            p.join(isolatedTemp.path, 'otzaria_small_update'),
          )..createSync();
          File(p.join(work.path, kSwapPlanFileName)).writeAsStringSync('{}');
          final backup = Directory(p.join(work.path, kSwapBackupDirName))
            ..createSync();
          File(p.join(backup.path, 'otzaria.exe'))
              .writeAsStringSync('old build');

          final window = _Window();
          await tester.pumpWidget(
            MaterialApp(
              home: MultiBlocProvider(
                providers: [
                  BlocProvider<SettingsBloc>.value(value: settings),
                  BlocProvider<TourCubit>.value(value: tour),
                ],
                child: AppWindowScope(
                  controller: window,
                  geometry: window,
                  child: ManagedUpdateHost(
                    child: Builder(
                      builder: (context) {
                        update = ManagedUpdateScope.maybeOf(context)!;
                        return const SizedBox();
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(update.status, UpdatStatus.availableWithChangelog);

          await tester.runAsync(() async {
            update.startUpdate();
            await Future<void>.delayed(const Duration(milliseconds: 300));
          });
          await tester.pump();

          expect(
            update.status,
            UpdatStatus.availableWithChangelog,
            reason: 'recovery goes first: the update does not even start downloading',
          );
          expect(server.downloadHosts, isEmpty);
          expect(pendingInterruptedSwapPlan(work), isNotNull);
          expect(
            File(p.join(backup.path, 'otzaria.exe')).readAsStringSync(),
            'old build',
            reason: 'the old backup is kept untouched',
          );
          await tester.pumpWidget(const SizedBox());
        }, () => server.client),
        getSystemTempDirectory: () => isolatedTemp,
      );
    });
  });
}
