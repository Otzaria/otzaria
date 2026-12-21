import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/update/updat_compat.dart';

// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _RecordingUrlLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  final List<String> launched = [];

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }

  @override
  LinkDelegate? get linkDelegate => null;
}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => true;

  @override
  bool verifyProtectedModePassword(String password) => password == '1234';
}

class _SaferSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SaferSettingsBloc()
    : super(SettingsState.initial().copyWith(protectedModeEnabled: true));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// #7990 (QA): קובץ ההתקנה של העדכון שהאפליקציה הורידה ואימתה אינו קישור
/// חיצוני. הוא נפתח גם בסגירת החלון, ושם דיאלוג סיסמה שבוטל איבד את העדכון
/// בשקט — לכן אין לבקש עליו סיסמת סייפר.
void main() {
  late _RecordingUrlLauncher launcher;
  late UrlLauncherPlatform previousLauncher;

  setUp(() {
    launcher = _RecordingUrlLauncher();
    previousLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
  });
  tearDown(() => UrlLauncherPlatform.instance = previousLauncher);

  Future<void> pumpSaferApp(WidgetTester tester) async {
    final bloc = _SaferSettingsBloc();
    addTearDown(bloc.close);
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _FakeSettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: bloc,
          child: MaterialApp(
            navigatorKey: AppWindowKeys.current.navigator,
            home: const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }

  testWidgets('במצב סייפר קובץ ההתקנה נפתח בלי דיאלוג סיסמה', (tester) async {
    await pumpSaferApp(tester);
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('otzaria_installer_'),
    );
    addTearDown(() => dir!.deleteSync(recursive: true));
    final installer = File('${dir!.path}/otzaria-setup.exe')
      ..writeAsStringSync('x');

    var finished = false;
    openInstaller(installer, 'otzaria').then((_) => finished = true);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byType(SaferModePasswordDialog), findsNothing);
    expect(finished, isTrue);
    expect(launcher.launched, [Uri.file(installer.absolute.path).toString()]);
  });

  testWidgets('במצב סייפר קישור חיצוני עדיין דורש סיסמה', (tester) async {
    await pumpSaferApp(tester);
    launchExternalUrl(Uri.parse('https://example.com'));
    await tester.pumpAndSettle();
    expect(find.byType(SaferModePasswordDialog), findsOneWidget);
    expect(launcher.launched, isEmpty);
  });
}
