// גלילה ביומן השינויים (issue #6694): כל פריים גלילה צייר מחדש את כל היומן
// (מאות פסקאות, גם אלה שמחוץ לחלון) ולכן הגלילה כבדה במכשירים חלשים.
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/tabs/system_settings_tab.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

void main() {
  late Directory root;
  late SettingsBloc settings;
  late _LibraryBloc library;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('changelog_scroll_');
    AppPaths.debugOverrideDataRootPath(root.path);
    AppPaths.debugOverrideDocumentsRootPath(root.path);
    UserStateDatabase.instance.overridePath(p.join(root.path, 'user_state.db'));
    PluginSystemDatabase.instance.resetForTests();
    Hive.init(root.path);
    await Settings.init(cacheProvider: HiveCache());
    DataRepository.instance.library = Future.value(Library(categories: []));
    PackageInfo.setMockInitialValues(
      appName: 'Otzaria',
      packageName: 'org.otzaria',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    settings = _SettingsBloc();
    library = _LibraryBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        settingsLanguageCode: 'he',
      ),
    );
    whenListen(
      library,
      const Stream<LibraryState>.empty(),
      initialState: const LibraryState(),
    );
  });

  tearDown(() async {
    await settings.close();
    await library.close();
    await AttachedLibraryRegistry.instance.reset();
    PluginSystemDatabase.instance.resetForTests();
    await UserStateDatabase.instance.flushWrites();
    UserStateDatabase.instance.close();
    await Hive.close();
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideDocumentsRootPath(null);
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // Windows: קובץ מסד נתונים עדיין פתוח; תיקיית temp בלבד.
    }
  });

  testWidgets('גלילה ביומן השינויים אינה מציירת מחדש את כל היומן בכל פריים', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<LibraryBloc>.value(value: library),
          ],
          child: const Scaffold(body: SystemSettingsTab()),
        ),
      ),
    );
    await tester.pump();

    final button = find.byWidgetPredicate(
      (w) => w is ActionButton && w.text == 'יומן שינויים',
    );
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(button);
      // טעינת קובץ היומן האמיתי מה-assets.
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownBody), findsOneWidget);

    final body = find.byType(MarkdownBody);
    final totalParagraphs = find
        .descendant(of: body, matching: find.byType(RichText))
        .evaluate()
        .length;
    // היומן האמיתי ארוך: מאות פסקאות, רובן מחוץ לחלון.
    expect(totalParagraphs, greaterThan(200));

    var painted = 0;
    debugOnProfilePaint = (renderObject) {
      if (renderObject is RenderParagraph) painted++;
    };
    addTearDown(() => debugOnProfilePaint = null);

    final scrollable = find
        .ancestor(of: body, matching: find.byType(Scrollable))
        .first;
    const frames = 10;
    for (var i = 0; i < frames; i++) {
      await tester.drag(scrollable, const Offset(0, -40));
      await tester.pump();
    }
    debugOnProfilePaint = null;

    // לפני התיקון: כל פריים צייר את כל הפסקאות (frames * totalParagraphs).
    // אחרי: הציור הקודם נשמר ורק מוזז; אין ציור מחדש של היומן בגלילה.
    expect(
      painted,
      lessThan(totalParagraphs),
      reason:
          'נצבעו $painted פסקאות ב-$frames פריימי גלילה '
          '(ביומן $totalParagraphs פסקאות)',
    );
  });
  // issue #7878: ביומן אין פקדים, ובכל זאת החיצים לא גללו אותו — במקלדת לא
  // הייתה שום דרך לרדת ביומן.
  testWidgets('מקשי החיצים, PageDown/PageUp ו-Home/End גוללים את היומן', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<LibraryBloc>.value(value: library),
          ],
          child: const Scaffold(body: SystemSettingsTab()),
        ),
      ),
    );
    await tester.pump();

    final button = find.byWidgetPredicate(
      (w) => w is ActionButton && w.text == 'יומן שינויים',
    );
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(button);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    final body = find.byType(MarkdownBody);
    expect(body, findsOneWidget);

    final position = tester
        .state<ScrollableState>(
          find.ancestor(of: body, matching: find.byType(Scrollable)).first,
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(1000));
    expect(position.pixels, 0);

    Future<double> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      return position.pixels;
    }

    final afterDown = await press(LogicalKeyboardKey.arrowDown);
    expect(afterDown, greaterThan(0), reason: 'חץ למטה לא גלל את היומן');
    final afterPageDown = await press(LogicalKeyboardKey.pageDown);
    expect(afterPageDown, greaterThan(afterDown));
    expect(await press(LogicalKeyboardKey.arrowUp), lessThan(afterPageDown));
    expect(await press(LogicalKeyboardKey.end), position.maxScrollExtent);
    expect(
      await press(LogicalKeyboardKey.pageUp),
      lessThan(position.maxScrollExtent),
    );
    expect(await press(LogicalKeyboardKey.home), 0);

    // Escape עדיין סוגר את היומן.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownBody), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
