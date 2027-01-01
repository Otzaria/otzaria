import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

final _reloading = find.descendant(
  of: find.byTooltip('הגדרות הספרייה'),
  matching: find.byType(LoadingIndicator),
);
const _sidecarError = 'מגילה_links.json: ספר היעד "ספר חסר" לא נמצא';

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<(LibraryPanelHarness, List<RefreshLibrary>)> pumpPanel(
    WidgetTester tester, {
    required int unrecognized,
    required List<CustomFolder> folders,
    required Future<FileSyncResult> Function() sync,
    PanelOptions? options,
  }) async {
    DataRepository.instance.localHebrewBooksScan = Future.value((
      books: const <Book>[],
      unrecognizedPdfCount: unrecognized,
    ));
    final refreshes = <RefreshLibrary>[];
    final bloc = CustomFoldersBloc(
      addLibraryEvent: (event) => refreshes.add(event as RefreshLibrary),
      loadFolders: () => folders,
      syncFolders: (_, {String? onlyFolderPath}) => sync(),
    );
    addTearDown(() {
      DataRepository.instance.invalidateHebrewBooksCache();
      unawaited(bloc.close());
    });
    final harness = await LibraryPanelHarness.pump(
      tester,
      state: LibraryState(library: panelLibrary([])),
      options: PanelOptions(
        folders: bloc,
        size: options?.size ?? const Size(1200, 900),
        textScale: options?.textScale ?? 1,
        theme: options?.theme,
      ),
    );
    return (harness, refreshes);
  }

  Future<void> tapReload(
    WidgetTester tester,
    LibraryPanelHarness harness,
  ) async {
    await tester.tap(find.byTooltip('הגדרות הספרייה'));
    await harness.settle(tester);
    final button = find.text('טעינת הספרייה מחדש');
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await harness.settle(tester);
  }

  // סריקה שלא התחילה מהחלונית (הוספת תיקייה, ייבוא, תוסף) אינה מוצגת בה,
  // והודעותיה אינן מוצגות בספרייה (#2164).
  for (final (fromButton, unrecognized, scanFails, hasSidecarError) in [
    (true, 2, false, false),
    (false, 2, false, false),
    (true, 0, false, false),
    (true, 2, true, false),
    (true, 2, false, true),
    (false, 2, false, true),
  ]) {
    testWidgets(
      '${fromButton ? 'הטעינה מוצגת כבר בזמן סריקת התיקיות האישיות' : 'סריקה שלא התחילה מהחלונית אינה מציגה טעינה'}'
      ' ($unrecognized קבצי היברובוקס לא מזוהים${scanFails ? ', הסריקה נכשלה' : ''}${hasSidecarError ? ', שגיאת קובץ קישורים' : ''})',
      (tester) async {
        final scan = Completer<FileSyncResult>();
        final (harness, refreshes) = await pumpPanel(
          tester,
          unrecognized: unrecognized,
          folders: [CustomFolder(path: 'C:/a', addedAt: DateTime(2026))],
          sync: () => scan.future,
        );
        expect(_reloading, findsNothing);

        if (fromButton) {
          await tapReload(tester, harness);
        } else {
          harness.folders.add(const RescanCustomFolders());
          await harness.settle(tester);
        }
        expect(harness.folders.state.isSyncing, isTrue);
        expect(_reloading, fromButton ? findsOneWidget : findsNothing);

        if (scanFails) {
          scan.completeError(Exception('scan failed'));
        } else {
          scan.complete(
            FileSyncResult(
              errors: hasSidecarError ? const [_sidecarError] : const [],
            ),
          );
        }
        await harness.settle(tester);
        expect(
          _reloading,
          fromButton && !scanFails ? findsOneWidget : findsNothing,
        );
        expect(
          find.textContaining(_sidecarError),
          fromButton && hasSidecarError ? findsOneWidget : findsNothing,
        );
        if (scanFails) {
          expect(
            find.textContaining('סנכרון התיקיות האישיות נכשל'),
            findsOneWidget,
          );
          expect(find.textContaining('scan failed'), findsNothing);
        }

        // #2964: קבצים לא מזוהים מדווחים רק אחרי "טעינת הספרייה מחדש".
        final library = harness.library.state.library;
        await harness.show(
          tester,
          LibraryState(library: library, isLoading: true),
        );
        await harness.show(
          tester,
          LibraryState(
            library: library,
            completedRefreshRequestIds: refreshes.lastOrNull?.requestIds,
          ),
        );
        expect(_reloading, findsNothing);
        expect(
          find.text(LibraryMessages.unrecognizedHebrewBooksFiles(unrecognized)),
          fromButton && unrecognized > 0 && !scanFails && !hasSidecarError
              ? findsOneWidget
              : findsNothing,
        );
        await tester.pump(const Duration(seconds: 10));
      },
    );
  }

  // תיקיית HebrewBooks נטענת מחדש גם למי שאין לו תיקיות אישיות.
  for (final (name, seed, brightness) in [
    ('בהיר', AppSeedColors.blue, Brightness.light),
    ('כהה', AppSeedColors.blue, Brightness.dark),
    ('לבן', AppSeedColors.white, Brightness.light),
  ]) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('טעינה מחדש בלי תיקיות אישיות: $name, $width', (
        tester,
      ) async {
        final (harness, refreshes) = await pumpPanel(
          tester,
          unrecognized: 2,
          folders: const [],
          sync: () => throw StateError('No personal folders'),
          options: PanelOptions(
            size: Size(width, 900),
            textScale: 1.3,
            theme: panelTheme(seed: seed, brightness: brightness),
          ),
        );
        await tapReload(tester, harness);
        expect(refreshes, hasLength(1));
        expect(harness.folders.state.error, isNull);

        await harness.show(
          tester,
          LibraryState(
            library: harness.library.state.library,
            completedRefreshRequestIds: refreshes.single.requestIds,
          ),
        );
        expect(
          find.text(LibraryMessages.unrecognizedHebrewBooksFiles(2)),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 10));
      });
    }
  }
}
