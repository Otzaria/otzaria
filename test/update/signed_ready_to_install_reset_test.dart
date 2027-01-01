// A downloaded installer that fails the last-moment verification must stop being "ready to
// install": the status leaves readyToInstall and the installer reference is dropped, so closing
// the application does not try to install the changed file again. The release is a REAL signed
// one (throw-away gpg key, SHA256SUMS and the asset list signed), so the installer carries a
// verified identity, as in production.
//
// Needs gpg. CI (signing_update_e2e.yml) sets OTZARIA_E2E_REQUIRED=1 so that a missing tool
// fails instead of skipping; locally the test skips without it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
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
import 'package:otzaria/update/my_update_widget.dart';
import 'package:otzaria/update/updat_compat.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

final bool _required = Platform.environment['OTZARIA_E2E_REQUIRED'] == '1';
const _tag = '9.0.0';

String _posix(String path) =>
    Platform.isWindows && path.length > 1 && path[1] == ':'
    ? '/${path[0].toLowerCase()}${path.substring(2).replaceAll('\\', '/')}'
    : path;

Future<String> _gpg(Directory home, List<String> args) async {
  final result = await Process.run('gpg', [
    '--homedir',
    _posix(home.path),
    '--batch',
    '--yes',
    '--pinentry-mode',
    'loopback',
    '--passphrase',
    '',
    ...args,
  ]);
  if (result.exitCode != 0) {
    throw StateError('gpg ${args.first} failed: ${result.stderr}');
  }
  return result.stdout as String;
}

String _sha(List<int> bytes) => crypto.sha256.convert(bytes).toString();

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

/// One signed release: the installer of every platform, SHA256SUMS and the asset list, signed.
class _SignedRelease {
  final files = <String, Uint8List>{};
  late final String fingerprint;

  static const installers = {
    'otzaria-macos.dmg': ('macos', 'universal'),
    'otzaria-9.0.0-linux.deb': ('linux', 'x64'),
    'otzaria-9.0.0-linux-arm64.deb': ('linux', 'arm64'),
    'otzaria-9.0.0-windows.exe': ('windows', 'x64'),
    'otzaria-9.0.0-windows_arm64.exe': ('windows', 'arm64'),
  };

  static Future<_SignedRelease> create(Directory tmp) async {
    final release = _SignedRelease();
    final home = Directory(p.join(tmp.path, 'gnupg'))..createSync();
    if (!Platform.isWindows) await Process.run('chmod', ['700', home.path]);
    await _gpg(home, [
      '--quick-generate-key',
      'Otzaria Reset (TEST) <reset@example.invalid>',
      'rsa3072',
      'cert',
      '5y',
    ]);
    release.fingerprint = RegExp(
      r'^fpr:+([0-9A-F]{40}):',
      multiLine: true,
    ).firstMatch(await _gpg(home, ['--list-keys', '--with-colons']))!.group(1)!;
    await _gpg(home, [
      '--quick-add-key',
      release.fingerprint,
      'rsa3072',
      'sign',
      '1y',
    ]);

    for (final name in installers.keys) {
      release.files[name] = Uint8List.fromList(
        utf8.encode('installer bytes of $name'),
      );
    }
    final assets = [
      for (final entry in installers.entries)
        {
          'name': entry.key,
          'platform': entry.value.$1,
          'architecture': entry.value.$2,
          'kind': 'installer',
          'nativeSignature': 'none',
          'size': release.files[entry.key]!.length,
          'sha256': _sha(release.files[entry.key]!),
          'signatureType': 'signed-manifest',
        },
    ];
    release.files['otzaria-release-assets.json'] = Uint8List.fromList(
      utf8.encode(
        '${const JsonEncoder.withIndent('  ').convert({'schemaVersion': 1, 'project': 'Otzaria', 'publisher': 'otzaria.org', 'repository': 'Otzaria/otzaria', 'releaseTag': _tag, 'assets': assets})}\n',
      ),
    );
    release.files['otzaria-release-signing-key.asc'] = Uint8List.fromList(
      utf8.encode(
        await _gpg(home, ['--armor', '--export', release.fingerprint]),
      ),
    );
    final names = release.files.keys.toList()..sort();
    release.files['SHA256SUMS'] = Uint8List.fromList(
      utf8.encode(
        '${[for (final n in names) '${_sha(release.files[n]!)}  $n'].join('\n')}\n',
      ),
    );
    final scratch = Directory(p.join(tmp.path, 'sign'))..createSync();
    for (final n in ['SHA256SUMS', 'otzaria-release-assets.json']) {
      final input = File(p.join(scratch.path, n))
        ..writeAsBytesSync(release.files[n]!);
      final signature = p.join(scratch.path, '$n.asc');
      await _gpg(home, [
        '--armor',
        '--detach-sign',
        '--output',
        _posix(signature),
        _posix(input.path),
      ]);
      release.files['$n.asc'] = File(signature).readAsBytesSync();
    }
    await Process.run('gpgconf', [
      '--homedir',
      _posix(home.path),
      '--kill',
      'all',
    ]);
    return release;
  }

  Map<String, dynamic> get apiRelease => {
    'tag_name': _tag,
    'assets': [
      for (final name in files.keys)
        {'name': name, 'browser_download_url': 'https://good.test/$name'},
    ],
  };

  late final client = MockClient.streaming((request, _) async {
    http.StreamedResponse ok(List<int> body) =>
        http.StreamedResponse(Stream.value(body), 200);
    if (request.method == 'HEAD') {
      return http.StreamedResponse(
        const Stream.empty(),
        302,
        headers: {'location': '/Otzaria/otzaria/releases/tag/$_tag'},
      );
    }
    if (request.url.host == 'api.github.com') {
      return ok(utf8.encode(jsonEncode(apiRelease)));
    }
    if (request.url.host == 'raw.githubusercontent.com') {
      return ok(utf8.encode('## $_tag\nchange'));
    }
    final bytes = files[request.url.pathSegments.last];
    return bytes == null
        ? http.StreamedResponse(const Stream.empty(), 404)
        : ok(bytes);
  });

  Future<Uint8List> fetch(Uri url, {required int maxBytes}) async =>
      files[url.pathSegments.last] ?? (throw StateError('404 $url'));
}

void main() {
  late bool haveGpg;
  late Directory tmp;
  late Directory isolatedTemp;
  late _SignedRelease release;
  late _Settings settings;
  late _Tour tour;
  late ManagedUpdateScope update;

  setUpAll(() async {
    try {
      haveGpg = (await Process.run('gpg', ['--version'])).exitCode == 0;
    } on ProcessException {
      haveGpg = false;
    }
    if (!haveGpg && _required) fail('gpg is required (OTZARIA_E2E_REQUIRED=1)');
  });

  setUp(() async {
    if (!haveGpg) return;
    tmp = Directory.systemTemp.createTempSync('signed_reset_');
    isolatedTemp = Directory.systemTemp.createTempSync('signed_reset_tmp_');
    release = await _SignedRelease.create(tmp);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    PackageInfo.setMockInitialValues(
      appName: 'otzaria',
      packageName: 'otzaria',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    releasePinsForTesting = [release.fingerprint];
    releaseFileFetcherForTesting = release.fetch;
    settings = _Settings();
    tour = _Tour();
  });

  tearDown(() async {
    if (!haveGpg) return;
    releasePinsForTesting = null;
    releaseFileFetcherForTesting = null;
    releaseCacheForTesting.clear();
    await settings.close();
    await tour.close();
    isolatedTemp.deleteSync(recursive: true);
    tmp.deleteSync(recursive: true);
  });

  testWidgets(
    'an installer changed after it was verified stops being ready to install',
    (tester) async {
      if (!haveGpg) {
        markTestSkipped('gpg is not installed');
        return;
      }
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

          await tester.runAsync(() async {
            update.startUpdate();
          });
          // The wait is bounded by time, not by a count of turns: on Windows the download
          // passes isPrivateDirectory, which starts powershell.exe (Get-Acl), and the first
          // start of Windows PowerShell on a fresh CI runner takes seconds (up to 11.6 s
          // measured), while a 5 ms turn is 16-30 ms there.
          final waited = Stopwatch()..start();
          while (update.status != UpdatStatus.readyToInstall &&
              waited.elapsed < const Duration(minutes: 2)) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          expect(
            update.status,
            UpdatStatus.readyToInstall,
            reason:
                'the signed release verifies and the installer is downloaded',
          );

          final installer = isolatedTemp
              .listSync(recursive: true)
              .whereType<File>()
              .singleWhere(
                (f) => p.basename(f.path).startsWith('otzaria-$_tag.'),
              );
          installer.writeAsBytesSync([
            ...installer.readAsBytesSync(),
            0,
          ], flush: true);

          final logged = <String>[];
          final originalDebugPrint = debugPrint;
          debugPrint = (message, {wrapWidth}) => logged.add(message ?? '');
          addTearDown(() => debugPrint = originalDebugPrint);
          int refusals() => logged
              .where((m) => m.contains('changed after verification'))
              .length;

          await tester.runAsync(update.launchInstaller);
          await tester.pump();

          expect(refusals(), 1, reason: 'the changed installer is refused');
          expect(
            update.status,
            isNot(UpdatStatus.readyToInstall),
            reason: 'a changed installer is not ready to install any more',
          );

          // Closing the application (or another click) must not try the same file again.
          await tester.runAsync(update.launchInstaller);
          await tester.pump();
          expect(
            refusals(),
            1,
            reason: 'the refused installer reference was dropped',
          );
          await tester.pumpWidget(const SizedBox());
        }, () => release.client),
        getSystemTempDirectory: () => isolatedTemp,
      );
    },
  );
}
