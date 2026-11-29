import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/library/view/library_problem_report.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  late AppWindowKeys window;
  late _Launcher launcher;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    window = AppWindowKeys();
    AppWindowKeys.activate(window);
    launcher = _Launcher();
    final original = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() {
      UrlLauncherPlatform.instance = original;
      AppWindowKeys.resetForTest();
    });
  });

  Future<BuildContext> pumpContext(
    WidgetTester tester, {
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    late BuildContext captured;
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: MaterialApp(
          navigatorKey: window.navigator,
          home: Builder(
            builder: (context) {
              captured = context;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );
    addTearDown(() async {
      UiSnack.hide(window: window);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    return captured;
  }

  testWidgets('הפעולה פותחת טיוטה בדפדפן חיצוני עם הספר שסופק', (tester) async {
    final context = await pumpContext(tester);
    await openLibraryProblemReport(
      context,
      book: TextBook(title: 'ספר נבחר', id: 7),
      versionReader: () async => '2026.11',
    );
    expect(launcher.urls, hasLength(1));
    final uri = Uri.parse(launcher.urls.single);
    expect(uri.path, '/Otzaria/otzaria-library/issues/new');
    expect(uri.queryParameters['title'], contains('ספר נבחר'));
    expect(uri.queryParameters['body'], contains('גרסת הספרייה: 2026.11'));
    expect(launcher.modes, [PreferredLaunchMode.externalApplication]);
  });

  for (final language in SettingsLanguage.values) {
    testWidgets('מצב מנותק עוצר לפני קריאת נתונים ופתיחת דפדפן: $language', (
      tester,
    ) async {
      final context = await pumpContext(tester, language: language);
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      var versionReads = 0;
      await openLibraryProblemReport(
        context,
        versionReader: () async {
          versionReads++;
          return '1';
        },
      );
      await tester.pump();
      expect(versionReads, 0);
      expect(launcher.urls, isEmpty);
      expect(
        find.text(
          language == SettingsLanguage.hebrew
              ? 'אין כרגע חיבור לאינטרנט.'
              : 'There is currently no internet connection.',
        ),
        findsOneWidget,
      );
      UiSnack.hide(window: window);
      await tester.pump();
    });

    for (final throws in [false, true]) {
      testWidgets('כשל פתיחה גלוי ומתורגם: $language, throws=$throws', (
        tester,
      ) async {
        final context = await pumpContext(tester, language: language);
        await openLibraryProblemReport(
          context,
          versionReader: () async => '1',
          openDraft: (_) async {
            if (throws) throw StateError('פרטי מערכת פנימיים');
            return false;
          },
        );
        await tester.pump();
        expect(
          find.text(
            language == SettingsLanguage.hebrew
                ? 'לא ניתן לפתוח את הדיווח בדפדפן.'
                : 'The report could not be opened in the browser.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('פרטי מערכת'), findsNothing);
        UiSnack.hide(window: window);
        await tester.pump();
      });
    }
  }

  testWidgets('מעבר למצב מנותק במהלך קריאת הגרסה מונע פתיחה', (tester) async {
    final context = await pumpContext(tester);
    final version = Completer<String>();
    final opening = openLibraryProblemReport(
      context,
      versionReader: () => version.future,
    );
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
    version.complete('1');
    await opening;
    await tester.pump();
    expect(launcher.urls, isEmpty);
    expect(find.text('אין כרגע חיבור לאינטרנט.'), findsOneWidget);
    UiSnack.hide(window: window);
    await tester.pump();
  });

  testWidgets('פירוק המסך בזמן קריאת הגרסה מבטל את פתיחת הטיוטה', (
    tester,
  ) async {
    final context = await pumpContext(tester);
    final version = Completer<String>();
    final opening = openLibraryProblemReport(
      context,
      versionReader: () => version.future,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    version.complete('1');
    await opening;
    expect(launcher.urls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('כשל פתיחה אחרי פירוק המסך אינו מציג הודעה מאוחרת', (
    tester,
  ) async {
    final context = await pumpContext(tester);
    final launch = Completer<bool>();
    final opening = openLibraryProblemReport(
      context,
      versionReader: () async => '1',
      openDraft: (_) => launch.future,
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    launch.complete(false);
    await opening;
    expect(tester.takeException(), isNull);
  });

  testWidgets('כשל מאוחר נשאר בחלון המקור אחרי החלפת החלון הפעיל', (
    tester,
  ) async {
    final context = await pumpContext(tester);
    final version = Completer<String>();
    final opening = openLibraryProblemReport(
      context,
      versionReader: () => version.future,
      openDraft: (_) async => false,
    );
    AppWindowKeys.activate(AppWindowKeys(id: const AppWindowId('other')));
    version.complete('1');
    await opening;
    await tester.pump();
    expect(find.text('לא ניתן לפתוח את הדיווח בדפדפן.'), findsOneWidget);
    UiSnack.hide(window: window);
    await tester.pump();
  });
}

class _Launcher extends UrlLauncherPlatform {
  final urls = <String>[];
  final modes = <PreferredLaunchMode>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    urls.add(url);
    modes.add(options.mode);
    return true;
  }
}
