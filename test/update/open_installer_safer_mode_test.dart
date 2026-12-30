import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/update/updat_compat.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../helpers/memory_settings_cache.dart';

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

  Future<void> pumpSaferApp(
    WidgetTester tester, {
    Widget home = const SizedBox.shrink(),
  }) async {
    final bloc = _SaferSettingsBloc();
    addTearDown(bloc.close);
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _FakeSettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: bloc,
          child: MaterialApp(
            navigatorKey: AppWindowKeys.current.navigator,
            home: home,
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

  for (final fullHtml in [true, false]) {
    testWidgets(
      'ביטול סייפר בקישור ספר ($fullHtml) אינו פותח קישור ואינו חוזר',
      (
        tester,
      ) async {
        const url = 'https://example.com';
        const label = 'קישור לדוגמה';
        SmartTextWidget.debugForceHtmlWidget = fullHtml;
        addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
        await pumpSaferApp(
          tester,
          home: Scaffold(
            body: SmartTextWidget(
              text: '<a href="$url">$label</a>',
              settings: const RenderSettings(),
              onOpenBook: (_) => fail('קישור חיצוני טופל כקישור לספר'),
            ),
          ),
        );
        expect(
          find.byType(HtmlWidget),
          fullHtml ? findsOneWidget : findsNothing,
        );
        final text = tester
            .renderObjectList<RenderParagraph>(
              find.byWidgetPredicate((widget) => widget is RichText),
            )
            .singleWhere((text) => text.text.toPlainText().contains(label));
        final start = text.text.toPlainText().indexOf(label);
        final box = text
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + label.length,
              ),
            )
            .first;
        final link = text.localToGlobal(box.toRect().center);

        await tester.tapAt(link);
        await tester.pumpAndSettle();
        expect(find.byType(SaferModePasswordDialog), findsOneWidget);
        await tester.tap(find.text('ביטול'));
        await tester.pumpAndSettle();
        expect(find.byType(SaferModePasswordDialog), findsNothing);
        expect(launcher.launched, isEmpty);

        await tester.tapAt(link);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(RtlTextField), '1234');
        await tester.tap(find.text('אישור'));
        await tester.pumpAndSettle();
        expect(launcher.launched, [url]);
      },
    );
  }

  testWidgets('מצב סייפר נבדק גם כשה-Navigator חסר או בלי ספק הגדרות', (
    tester,
  ) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    addTearDown(() => Settings.init(cacheProvider: MemorySettingsCache()));
    final settings = SettingsRepository();
    await settings.updateProtectedModePassword('1234');
    await settings.updateProtectedModeEnabled(true);
    final uri = Uri.parse('https://example.com');

    expect(await launchExternalUrl(uri), isFalse);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: AppWindowKeys.current.navigator,
        home: const SizedBox.shrink(),
      ),
    );
    expect(await launchExternalUrl(uri), isFalse);
    expect(launcher.launched, isEmpty);

    await settings.clearProtectedModePassword();
    expect(await launchExternalUrl(uri), isTrue);
    expect(launcher.launched, [uri.toString()]);
  });
}
