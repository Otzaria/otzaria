import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart' show navigatorKey;
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

/// מחוון הטעינה שבכפתור ההגדרות בזמן טעינה מחדש.
final _reloading = find.descendant(
  of: find.byTooltip('הגדרות הספרייה'),
  matching: find.byType(LoadingIndicator),
);

final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<(LibraryPanelHarness, List<LibraryEvent>)> pumpPanel(
    WidgetTester tester, {
    List<CustomFolder> folders = const [],
    Future<FileSyncResult> Function(String? onlyFolderPath)? sync,
  }) async {
    final events = <LibraryEvent>[];
    final bloc = CustomFoldersBloc(
      addLibraryEvent: events.add,
      loadFolders: () => folders,
      syncFolders: (_, {String? onlyFolderPath}) async => sync != null
          ? await sync(onlyFolderPath)
          : throw StateError('No personal folders should be synchronized'),
    );
    addTearDown(() => unawaited(bloc.close()));
    final harness = await LibraryPanelHarness.pump(
      tester,
      state: LibraryState(library: Library(categories: [])),
      options: PanelOptions(folders: bloc),
    );
    return (harness, events);
  }

  testWidgets('F5 בחלונית הספרייה טוען מחדש את הספרייה (issue #7370)', (
    tester,
  ) async {
    final (harness, events) = await pumpPanel(tester);
    expect(events, isEmpty);
    await harness.press(tester, LogicalKeyboardKey.f5);
    expect(events.whereType<RefreshLibrary>(), hasLength(1));
  }, variant: _desktop);

  testWidgets('קיצור הרענון שהמשתמש הקצה פועל גם בספרייה', (tester) async {
    await Settings.setValue<String>(
      ShortcutValidator.refreshBookKey,
      'ctrl+f5',
    );
    final (harness, events) = await pumpPanel(tester);
    await harness.press(tester, LogicalKeyboardKey.f5);
    expect(events, isEmpty);

    final modifier = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.sendKeyUpEvent(modifier);
    await harness.settle(tester);
    expect(events.whereType<RefreshLibrary>(), hasLength(1));
  }, variant: _desktop);

  testWidgets('F5 שהוקצה לפעולה אחרת לא מרענן את הספרייה', (tester) async {
    await Settings.setValue<String>('key-shortcut-open-tool-notes', 'f5');
    final (harness, events) = await pumpPanel(tester);
    await harness.press(tester, LogicalKeyboardKey.f5);
    expect(events, isEmpty);
  }, variant: _desktop);

  for (final fromSettings in [false, true]) {
    testWidgets(
      fromSettings
          ? 'F5 בזמן סריקה שהתחילה בהגדרות לא מתחיל סריקה נוספת'
          : 'F5 נוסף בזמן הסריקה של F5 לא מתחיל סריקה נוספת',
      (tester) async {
        final scan = Completer<FileSyncResult>();
        var scans = 0;
        final (harness, events) = await pumpPanel(
          tester,
          folders: [CustomFolder(path: '/personal', addedAt: DateTime(2026))],
          sync: (_) {
            scans++;
            return scan.future;
          },
        );
        if (fromSettings) {
          harness.folders.add(const RescanCustomFolders());
          await harness.settle(tester);
        } else {
          await harness.press(tester, LogicalKeyboardKey.f5);
        }
        expect(scans, 1);
        await harness.press(tester, LogicalKeyboardKey.f5);
        expect(scans, 1);

        scan.complete(const FileSyncResult());
        await harness.settle(tester);
        expect(events.whereType<RefreshLibrary>(), hasLength(1));
      },
      variant: _desktop,
    );
  }

  testWidgets('F5 בספרייה מרענן את כל התיקיות בזמן רענון ספר אישי', (
    tester,
  ) async {
    final targetedScan = Completer<FileSyncResult>();
    final fullScan = Completer<FileSyncResult>();
    final scanPaths = <String?>[];
    final (harness, events) = await pumpPanel(
      tester,
      folders: [
        CustomFolder(path: '/personal', addedAt: DateTime(2026)),
        CustomFolder(path: '/other', addedAt: DateTime(2026)),
      ],
      sync: (onlyFolderPath) {
        scanPaths.add(onlyFolderPath);
        return onlyFolderPath == null ? fullScan.future : targetedScan.future;
      },
    );
    final library = harness.library.state.library;
    harness.folders.add(
      const RescanCustomFolders(folderOfFile: '/personal/book.txt'),
    );
    await harness.settle(tester);
    expect(scanPaths, ['/personal']);

    await harness.press(tester, LogicalKeyboardKey.f5);
    expect(scanPaths, ['/personal', null]);
    expect(_reloading, findsOneWidget);

    targetedScan.complete(const FileSyncResult());
    await harness.settle(tester);
    expect(events.whereType<RefreshLibrary>(), hasLength(1));
    await harness.show(tester, LibraryState(library: library, isLoading: true));
    await harness.show(tester, LibraryState(library: library));
    expect(_reloading, findsOneWidget);

    fullScan.complete(const FileSyncResult());
    await harness.settle(tester);
    final refreshes = events.whereType<RefreshLibrary>().toList();
    expect(refreshes, hasLength(2));
    expect(_reloading, findsOneWidget);
    await harness.press(tester, LogicalKeyboardKey.f5);
    expect(scanPaths, ['/personal', null]);

    await harness.show(
      tester,
      LibraryState(
        library: library,
        completedRefreshRequestIds: refreshes.last.requestIds,
      ),
    );
    expect(_reloading, findsNothing);
  }, variant: _desktop);

  testWidgets('F5 בתוך דיאלוג שנפתח מעל הספרייה לא מרענן אותה', (
    tester,
  ) async {
    final (_, events) = await pumpPanel(tester);
    unawaited(
      showDialog<void>(
        context: navigatorKey.currentContext!,
        builder: (_) => const AlertDialog(content: TextField(autofocus: true)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pump();
    await tester.pump();
    expect(events, isEmpty);
  }, variant: _desktop);
}
