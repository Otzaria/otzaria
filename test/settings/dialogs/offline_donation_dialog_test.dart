import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/connectivity_status_service.dart';
import 'package:otzaria/settings/tabs/about_settings_tab.dart';
import 'package:otzaria/settings/dialogs/offline_donation_dialog.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';

/// קולט את הכתובות שנשלחו לדפדפן, במקום לפתוח אותן באמת.
class _RecordingUrlLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  final List<String> launched = [];
  bool launchResult = true;
  bool throwOnLaunch = false;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    if (throwOnLaunch) throw PlatformException(code: 'unavailable');
    return launchResult;
  }

  @override
  LinkDelegate? get linkDelegate => null;
}

void main() {
  const donationUrl = 'https://nedar.im/7019807';
  final originalService = ConnectivityStatusService.instance;
  late _RecordingUrlLauncher launcher;

  setUp(() {
    launcher = _RecordingUrlLauncher();
    final previousLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);
  });

  tearDown(() => ConnectivityStatusService.instance = originalService);

  void useConnectivity({
    required bool offlineMode,
    required bool hasNetwork,
    Future<bool> Function()? networkProbe,
  }) {
    ConnectivityStatusService.instance = ConnectivityStatusService(
      offlineModeReader: () => offlineMode,
      networkProbe: networkProbe ?? () async => hasNetwork,
    );
  }

  Future<void> tapDonate(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AboutSettingsTab())),
    );
    final donateButton = find.text('נדרים+');
    await tester.ensureVisible(donateButton);
    await tester.pumpAndSettle();
    await tester.tap(donateButton);
    await tester.pumpAndSettle();
  }

  group('כפתור התרומה בנדרים+', () {
    testWidgets('בלי חיבור לאינטרנט — מציג את הוראות התרומה', (tester) async {
      useConnectivity(offlineMode: false, hasNetwork: false);

      await tapDonate(tester);

      expect(find.text('תרומה בנדרים+'), findsOneWidget);
      expect(find.text('ניתן לתרום מכל מכשיר בנדרים+'), findsOneWidget);
      expect(find.text('אוצריא - סעיף 46'), findsOneWidget);
      expect(find.text('7019807'), findsOneWidget);
      expect(find.text('קטגוריה:'), findsNothing);
      expect(find.text('7001976'), findsNothing);
      expect(find.text('קרן צרכי הרבים - קרנות'), findsNothing);
      expect(find.text('אוצריא - מאגר תורני חינמי (146)'), findsNothing);
      expect(find.text(donationUrl), findsOneWidget);
      expect(find.text('העתק פרטים'), findsOneWidget);
      expect(launcher.launched, isEmpty);
    });

    testWidgets('העתקת פרטים כוללת רק את פרטי הקופה החדשה', (tester) async {
      String? copiedText;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      useConnectivity(offlineMode: false, hasNetwork: false);

      await tapDonate(tester);
      final copyButton = find.text('העתק פרטים');
      await tester.ensureVisible(copyButton);
      await tester.pumpAndSettle();
      await tester.tap(copyButton);
      await tester.pumpAndSettle();

      expect(copiedText, isNotNull);
      expect(copiedText, contains('אוצריא - סעיף 46'));
      expect(copiedText, contains('7019807'));
      expect(copiedText, contains(donationUrl));
      expect(copiedText, contains('03-7630585'));
      expect(copiedText, isNot(contains('7001976')));
      expect(copiedText, isNot(contains('קטגוריה:')));
      expect(copiedText, isNot(contains('קרן צרכי הרבים')));
    });

    testWidgets('לחיצה על הקישור בחלונית פותחת את דף התרומה', (tester) async {
      useConnectivity(offlineMode: false, hasNetwork: false);

      await tapDonate(tester);
      await tester.ensureVisible(find.text(donationUrl));
      await tester.pumpAndSettle();
      await tester.tap(find.text(donationUrl));
      await tester.pumpAndSettle();

      expect(launcher.launched, [donationUrl]);
    });

    testWidgets('במצב "ללא גישה לאינטרנט" בהגדרות — אותן הוראות', (
      tester,
    ) async {
      useConnectivity(offlineMode: true, hasNetwork: true);

      await tapDonate(tester);

      expect(find.text('תרומה בנדרים+'), findsOneWidget);
      expect(find.text('7019807'), findsOneWidget);
    });

    testWidgets('עם חיבור לאינטרנט — נפתח דף התרומה בלי חלונית', (
      tester,
    ) async {
      useConnectivity(offlineMode: false, hasNetwork: true);

      await tapDonate(tester);

      expect(find.text('תרומה בנדרים+'), findsNothing);
      expect(launcher.launched, [donationUrl]);
    });

    testWidgets('פרטי תרומה זמינים גם כשיש אינטרנט', (tester) async {
      useConnectivity(offlineMode: false, hasNetwork: true);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AboutSettingsTab())),
      );
      final details = find.text('פרטי תרומה');
      await tester.ensureVisible(details);
      await tester.pumpAndSettle();
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.text('תרומה בנדרים+'), findsOneWidget);
      expect(find.text('03-7630585'), findsOneWidget);
      expect(launcher.launched, isEmpty);
    });

    for (final failure in ['none', 'false', 'exception']) {
      testWidgets('טלפון: פתיחה או העתקה כשהחייגן $failure', (tester) async {
        String? copied;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        launcher.launchResult = failure != 'false';
        launcher.throwOnLaunch = failure == 'exception';
        useConnectivity(offlineMode: false, hasNetwork: false);
        await tapDonate(tester);
        await tester.ensureVisible(find.text('03-7630585'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('03-7630585'));
        await tester.pumpAndSettle();
        expect(launcher.launched, ['tel:03-7630585']);
        expect(copied, failure == 'none' ? isNull : '03-7630585');
      });
    }

    testWidgets('מספר הטלפון נגיש ככפתור ופועל עם Enter ו-Space', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      useConnectivity(offlineMode: false, hasNetwork: false);
      await tapDonate(tester);
      final phone = find.text('03-7630585');
      await tester.ensureVisible(phone);
      await tester.pumpAndSettle();
      expect(Directionality.of(tester.element(phone)), TextDirection.ltr);
      expect(
        tester.getSemantics(phone).flagsCollection.isButton,
        isTrue,
      );
      Focus.of(tester.element(phone)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(launcher.launched, ['tel:03-7630585', 'tel:03-7630585']);
      semantics.dispose();
    });

    for (final brightness in Brightness.values) {
      for (final white in [false, true]) {
        for (final width in [360.0, 1200.0]) {
          testWidgets('פריסה RTL $brightness לבן=$white רוחב=$width טקסט 1.3', (
            tester,
          ) async {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            await tester.pumpWidget(
              MaterialApp(
                theme: AppThemeData.light(
                  AppThemeData.createColorScheme(
                    white ? AppSeedColors.white : AppSeedColors.defaultLight,
                    brightness,
                  ),
                  compactMenuMode: false,
                  variant: white
                      ? AppThemeVariant.white
                      : AppThemeVariant.standard,
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(1.3)),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: child!,
                  ),
                ),
                home: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => showOfflineDonationDialog(context),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            );
            await tester.tap(find.text('open'));
            await tester.pumpAndSettle();
            await tester.ensureVisible(find.text('03-7630585'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final phone = tester.getRect(find.text('03-7630585'));
            expect(phone.left, greaterThanOrEqualTo(0));
            expect(phone.right, lessThanOrEqualTo(width));
          });
        }
      }
    }

    testWidgets('בדיקת רשת חדשה מונעת פתיחת דפדפן אחרי נפילת חיבור', (
      tester,
    ) async {
      var hasNetwork = true;
      useConnectivity(
        offlineMode: false,
        hasNetwork: true,
        networkProbe: () async => hasNetwork,
      );
      await ConnectivityStatusService.instance.snapshot();
      hasNetwork = false;

      await tapDonate(tester);

      expect(find.text('תרומה בנדרים+'), findsOneWidget);
      expect(launcher.launched, isEmpty);
    });
  });
}
