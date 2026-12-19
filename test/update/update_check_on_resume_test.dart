import 'dart:io';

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

/// issue #7351: בדיקת העדכון רצה גם כשהחלון חוזר ממיזעור או מהשינה —
/// אך לא יותר מפעם בכמה שעות, ובכפוף לתדירות שנבחרה בהגדרות.
void main() {
  late Directory isolatedTemp;
  late _Settings settings;
  late _Tour tour;
  late ManagedUpdateScope update;
  var checks = 0;
  var networkAvailable = true;
  var latestAvailable = true;
  var now = DateTime.now();

  // הגרסה המותקנת היא גם האחרונה — "מעודכן", ובלי בקשות מעבר להפניה.
  final client = MockClient((request) async {
    if (request.method == 'HEAD') {
      checks++;
      if (!networkAvailable) throw const SocketException('offline');
      if (!latestAvailable) return http.Response('', 503);
      return http.Response(
        '',
        302,
        headers: {'location': '/Otzaria/otzaria/releases/tag/1.0.0'},
      );
    }
    if (!networkAvailable && request.url.host == 'api.github.com') {
      throw const SocketException('offline');
    }
    if (!latestAvailable && request.url.host == 'api.github.com') {
      if (request.url.path == '/repos/Otzaria/SeforimLibrary/releases/latest') {
        return http.Response(
          '',
          200,
          headers: {'x-github-request-id': 'probe'},
        );
      }
      return http.Response('', 503);
    }
    throw StateError('Unexpected request: ${request.url}');
  });

  setUp(() async {
    checks = 0;
    networkAvailable = true;
    latestAvailable = true;
    // שעון אמיתי: הבדיקה בעלייה נמדדת מול DateTime.now(), ותאריך קבוע היה
    // מכשיל את בדיקת התדירות השבועית שבוע אחרי שנכתבה.
    now = DateTime.now();
    updateCheckNow = () => now;
    isolatedTemp = Directory.systemTemp.createTempSync('otzaria-resume-test-');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    PackageInfo.setMockInitialValues(
      appName: 'otzaria',
      packageName: 'otzaria',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    settings = _Settings();
    tour = _Tour();
  });

  tearDown(() async {
    updateCheckNow = DateTime.now;
    await settings.close();
    await tour.close();
    isolatedTemp.deleteSync(recursive: true);
  });

  Future<void> withNetwork(Future<void> Function() body) =>
      IOOverrides.runZoned(
        () => http.runWithClient(body, () => client),
        getSystemTempDirectory: () => isolatedTemp,
      );

  Future<void> mount(WidgetTester tester) async {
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
  }

  /// מיזעור והחזרה (או שינה והתעוררות) של החלון.
  Future<void> minimizeAndRestore(WidgetTester tester) async {
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  }

  testWidgets('returning after several hours re-runs the update check', (
    tester,
  ) async {
    await withNetwork(() async {
      await mount(tester);
      expect(checks, 1, reason: 'the startup check');
      expect(update.status, UpdatStatus.upToDate);

      now = now.add(const Duration(hours: 7));
      await minimizeAndRestore(tester);
      expect(checks, 2, reason: 'back after 7 hours → check again');
      expect(update.status, UpdatStatus.upToDate);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('returning soon after the last check does not re-check', (
    tester,
  ) async {
    await withNetwork(() async {
      await mount(tester);
      expect(checks, 1);

      now = now.add(const Duration(minutes: 30));
      await minimizeAndRestore(tester);
      now = now.add(const Duration(hours: 2));
      await minimizeAndRestore(tester);
      expect(checks, 1, reason: 'throttled: at most once per several hours');

      now = now.add(const Duration(hours: 5));
      await minimizeAndRestore(tester);
      expect(checks, 2);
      await minimizeAndRestore(tester);
      expect(checks, 2, reason: 'the resume check itself restarts the wait');
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('successful resume check cancels a pending offline retry', (
    tester,
  ) async {
    await Settings.setValue(
      SettingsRepository.keyUpdateCheckFrequency,
      'weekly',
    );
    await withNetwork(() async {
      networkAvailable = false;
      await mount(tester);
      expect(checks, 1);
      expect(update.status, UpdatStatus.upToDate);
      expect(
        Settings.getValue<String>(
          SettingsRepository.keyLastSoftwareUpdateCheck,
        ),
        isNull,
      );

      // שעון הקיר מתקדם בזמן השינה גם כשהטיימר הקודם עדיין ממתין.
      now = now.add(const Duration(hours: 7));
      networkAvailable = true;
      await minimizeAndRestore(tester);
      expect(checks, 2);
      expect(
        Settings.getValue<String>(
          SettingsRepository.keyLastSoftwareUpdateCheck,
        ),
        isNotNull,
      );

      await tester.pump(const Duration(minutes: 2));
      await tester.pumpAndSettle();
      expect(checks, 2, reason: 'the successful check supersedes the timer');
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a temporary Latest failure allows a later resume check', (
    tester,
  ) async {
    await withNetwork(() async {
      await mount(tester);
      expect(checks, 1);

      now = now.add(const Duration(hours: 7));
      latestAvailable = false;
      await minimizeAndRestore(tester);
      expect(checks, 2);

      latestAvailable = true;
      await minimizeAndRestore(tester);
      expect(checks, 2, reason: 'the failed check still counts for throttling');

      now = now.add(const Duration(hours: 7));
      await minimizeAndRestore(tester);
      expect(checks, 3, reason: 'the previous failure must not block recovery');
      expect(update.status, UpdatStatus.upToDate);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('resume check respects the chosen weekly frequency', (
    tester,
  ) async {
    await Settings.setValue(
      SettingsRepository.keyUpdateCheckFrequency,
      'weekly',
    );
    await Settings.setValue(
      SettingsRepository.keyLastSoftwareUpdateCheck,
      now.toIso8601String(),
    );
    await withNetwork(() async {
      await mount(tester);
      expect(checks, 0, reason: 'checked earlier this week');

      now = now.add(const Duration(hours: 7));
      await minimizeAndRestore(tester);
      expect(checks, 0, reason: 'weekly frequency is not due yet');
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('no resume check while offline mode blocks updates', (
    tester,
  ) async {
    await Settings.setValue(SettingsRepository.keyOfflineMode, true);
    await withNetwork(() async {
      await mount(tester);
      now = now.add(const Duration(hours: 7));
      await minimizeAndRestore(tester);
      expect(checks, 0);
      await tester.pumpWidget(const SizedBox());
    });
  });

  test('shouldCheckForUpdateOnResume', () {
    final t = DateTime(2026, 12, 14, 9);
    bool check({
      UpdatStatus status = UpdatStatus.upToDate,
      bool due = true,
      DateTime? last,
      Duration after = const Duration(hours: 7),
    }) => shouldCheckForUpdateOnResume(
      status: status,
      autoCheckDue: due,
      lastCheckAttempt: last,
      now: (last ?? t).add(after),
    );

    expect(check(last: t), isTrue);
    expect(check(), isTrue, reason: 'no check yet in this run');
    expect(check(last: t, after: const Duration(hours: 1)), isFalse);
    expect(check(last: t, after: resumeUpdateCheckInterval), isTrue);
    expect(
      check(last: t, after: const Duration(hours: -2)),
      isTrue,
      reason: 'clock moved back must not block checks forever',
    );
    expect(check(last: t, due: false), isFalse);
    for (final busy in [
      UpdatStatus.checking,
      UpdatStatus.availableWithChangelog,
      UpdatStatus.downloading,
      UpdatStatus.readyToInstall,
      UpdatStatus.dismissed,
    ]) {
      expect(
        check(last: t, status: busy),
        isFalse,
        reason: '$busy',
      );
    }
  });
}
