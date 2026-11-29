import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/personal_book_source_action.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../test_helpers/memory_cache_provider.dart';

class _Launcher extends UrlLauncherPlatform {
  final calls = <({Uri uri, LaunchOptions options})>[];
  bool result = true;
  bool throws = false;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    calls.add((uri: Uri.parse(url), options: options));
    if (throws) throw PlatformException(code: 'no_application');
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _Launcher launcher;
  late UrlLauncherPlatform previousLauncher;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    directory = Directory.systemTemp.createTempSync('otzaria-source-');
    previousLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher = _Launcher();
    AppWindowKeys.resetForTest();
  });

  tearDown(() {
    UiSnack.hide();
    UrlLauncherPlatform.instance = previousLauncher;
    AppWindowKeys.resetForTest();
    directory.deleteSync(recursive: true);
  });

  Future<BuildContext> contextFor(
    WidgetTester tester, {
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    late BuildContext context;
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: MaterialApp(
          navigatorKey: AppWindowKeys.current.navigator,
          home: Builder(
            builder: (value) {
              context = value;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );
    return context;
  }

  Future<void> invoke(WidgetTester tester, VoidCallback callback) async {
    await tester.runAsync(() async {
      callback();
      // הפעולה ממתינה לבדיקת קיום הקובץ ולתשובת הפלטפורמה.
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
        if (launcher.calls.isNotEmpty) break;
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  }

  for (final extension in ['docx', 'txt', 'pdf']) {
    testWidgets('פותח מקור $extension עם עברית ורווחים ביישום חיצוני', (
      tester,
    ) async {
      final file = File('${directory.path}/ספר אישי #1 50%.$extension')
        ..writeAsStringSync('source');
      final Book book = switch (extension) {
        'docx' => DocxBook(
          title: 'ספר אישי',
          path: file.path,
          source: BookSource.user,
        ).toTextBook(),
        'pdf' => PdfBook(
          title: 'ספר אישי',
          path: file.path,
          source: BookSource.user,
        ),
        _ => TextBook(
          title: 'ספר אישי',
          filePath: file.path,
          source: BookSource.user,
        ),
      };
      final context = await contextFor(tester);
      final action = buildPersonalBookSourceAction(context, book)!;
      await invoke(tester, action.onPressed!);
      expect(launcher.calls, hasLength(1));
      expect(launcher.calls.single.uri.scheme, 'file');
      expect(launcher.calls.single.uri.toFilePath(), file.absolute.path);
      expect(launcher.calls.single.uri.query, isEmpty);
      expect(launcher.calls.single.uri.fragment, isEmpty);
      expect(
        launcher.calls.single.options.mode,
        PreferredLaunchMode.externalApplication,
      );
    });
  }

  testWidgets('תפריט הספרייה משתמש במקור המפורש ולא בקובץ ההמרה', (
    tester,
  ) async {
    final original = File('${directory.path}/מקור.docx')
      ..writeAsStringSync('x');
    final converted = File('${directory.path}/converted.html')
      ..writeAsStringSync('<p>x</p>');
    final book = DocxBook(
      title: 'ספר אישי',
      path: converted.path,
      filePath: original.path,
      source: BookSource.user,
    );
    final context = await contextFor(tester);
    final entry = buildPersonalBookSourceMenuEntry(context, book)!;
    expect(entry.label, 'פתח ביישום ברירת המחדל');
    await invoke(tester, entry.onTap!);
    expect(launcher.calls.single.uri.toFilePath(), original.path);
  });

  testWidgets('מקור שנמחק מציג משוב ולא פותח המרה שנותרה', (tester) async {
    final converted = File('${directory.path}/converted.html')
      ..writeAsStringSync('<p>x</p>');
    final book = DocxBook(
      title: 'ספר אישי',
      path: converted.path,
      filePath: '${directory.path}/missing.docx',
      source: BookSource.user,
    ).toTextBook();
    final context = await contextFor(tester);
    await invoke(
      tester,
      buildPersonalBookSourceAction(context, book)!.onPressed!,
    );
    expect(launcher.calls, isEmpty);
    expect(
      find.text(LibraryMessages.personalBookSourceMissing),
      findsOneWidget,
    );
  });

  testWidgets('תיקייה במקום קובץ אינה נפתחת', (tester) async {
    final context = await contextFor(tester);
    final book = TextBook(
      title: 'ספר אישי',
      filePath: directory.path,
      source: BookSource.user,
    );
    await invoke(
      tester,
      buildPersonalBookSourceAction(context, book)!.onPressed!,
    );
    expect(launcher.calls, isEmpty);
    expect(
      find.text(LibraryMessages.personalBookSourceMissing),
      findsOneWidget,
    );
  });

  for (final throws in [false, true]) {
    testWidgets('כשל שיוך מערכת ההפעלה מציג משוב (throws=$throws)', (
      tester,
    ) async {
      launcher.result = false;
      launcher.throws = throws;
      final file = File('${directory.path}/book.docx')..writeAsStringSync('x');
      final context = await contextFor(tester);
      final book = TextBook(
        title: 'ספר אישי',
        filePath: file.path,
        source: BookSource.user,
      );
      await invoke(
        tester,
        buildPersonalBookSourceAction(context, book)!.onPressed!,
      );
      expect(launcher.calls, hasLength(1));
      expect(
        find.text(LibraryMessages.personalBookSourceOpenFailed),
        findsOneWidget,
      );
    });
  }

  testWidgets('ספר רשמי וספר אישי ללא נתיב אינם מציעים פתיחה חיצונית', (
    tester,
  ) async {
    final context = await contextFor(tester);
    for (final book in <Book>[
      TextBook(title: 'ספר רשמי', filePath: '${directory.path}/official.txt'),
      PdfBook(title: 'PDF רשמי', path: '${directory.path}/official.pdf'),
      TextBook(title: 'ספר אישי', source: BookSource.user),
      TextBook(title: 'ספר אישי', source: BookSource.user, filePath: '  '),
    ]) {
      expect(buildPersonalBookSourceAction(context, book), isNull);
      expect(buildPersonalBookSourceMenuEntry(context, book), isNull);
    }
    expect(launcher.calls, isEmpty);
  });

  testWidgets('ספר ממסד מצורף עם מקור מקומי נשאר ניתן לפתיחה', (tester) async {
    final file = File('${directory.path}/attached.txt')..writeAsStringSync('x');
    final context = await contextFor(
      tester,
      language: SettingsLanguage.english,
    );
    final book = TextBook(
      title: 'ספר מצורף',
      source: BookSource.attached('fixture'),
      filePath: file.path,
    );
    final entry = buildPersonalBookSourceMenuEntry(context, book)!;
    expect(entry.label, 'Open in the default app');
    await invoke(tester, entry.onTap!);
    expect(launcher.calls.single.uri.toFilePath(), file.path);
  });

  testWidgets('callback שנשמר לאחר פירוק הקורא לא פותח קובץ', (tester) async {
    final file = File('${directory.path}/book.txt')..writeAsStringSync('x');
    final context = await contextFor(tester);
    final callback = buildPersonalBookSourceAction(
      context,
      TextBook(title: 'ספר אישי', filePath: file.path, source: BookSource.user),
    )!.onPressed!;
    await tester.pumpWidget(const SizedBox.shrink());
    await invoke(tester, callback);
    expect(launcher.calls, isEmpty);
  });
}
