import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import 'page_shape_inline_markers_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'Inside a long paragraph the columns follow the inline marker already read (#7015)',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('7015-markers-');
      AppPaths.debugOverrideDataRootPath(root.path);
      addTearDown(() async {
        AppPaths.debugOverrideDataRootPath(null);
        LibraryProviderManager.instance.resetForTesting();
        await root.delete(recursive: true);
      });
      LibraryProviderManager.instance.resetForTesting();
      final (bloc, tab) = await pumpMarkersPageShape(tester);
      await pumpMarkersUntil(
        tester,
        () => markersCommentaryViewer().evaluate().length == 2,
      );
      final main = find.byWidgetPredicate(
        (w) => w is SimpleTextViewer && w.isMainText,
      );
      for (final dy in [-500.0, -700.0]) {
        await tester.drag(main, Offset(0, dy));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
      }

      // היכן קו הסנכרון (שליש התצוגה) עובר בתוך הפסקה, לפי גובה הפריט.
      final paragraph = tab.lines.positionsListener.itemPositions.value
          .firstWhere((p) => p.index == markersLongLine);
      final passed =
          (1 / 3 - paragraph.itemLeadingEdge) /
          (paragraph.itemTrailingEdge - paragraph.itemLeadingEdge);
      final offset = (passed * markersContent[markersLongLine].length).floor();
      final k = offset ~/ markerStep;
      // הקו באמצע הסימן, רחוק מהסמן הראשון ומהאחרון.
      expect(
        k,
        inInclusiveRange(2, markerCount - 3),
        reason: 'passed=$passed',
      );

      void expectCommentaryTarget(Matcher target) {
        for (final name in [markersLeft, markersRight]) {
          final positions = tester
              .widgetList<SimpleTextViewer>(markersCommentaryViewer())
              .firstWhere((w) => w.bookTitle == name)
              .positionsListener!
              .itemPositions
              .value;
          final atLine = positions
              .where(
                (p) => p.itemLeadingEdge <= 1 / 3 && p.itemTrailingEdge > 1 / 3,
              )
              .map((p) => p.index + 1)
              .firstOrNull;
          expect(
            atLine,
            target,
            reason: '$name offset=$offset positions=$positions',
          );
        }
      }

      final markerTarget = inInclusiveRange(
        markerCommentaryLine(k - 1),
        markerCommentaryLine(k + 1),
      );
      expectCommentaryTarget(markerTarget);

      bloc.add(
        const ApplyDisplayPatch(
          target: TextTarget.body,
          patch: TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        (bloc.state as TextBookLoaded).bodyDisplayProfile.showAnchorMarkers,
        isFalse,
      );
      expectCommentaryTarget(equals(markerCommentaryLine(0)));

      bloc.add(
        const ApplyDisplayPatch(
          target: TextTarget.body,
          patch: TextDisplayPatch(anchorMarkers: MarkVisibility.show),
        ),
      );
      await tester.pumpAndSettle();
      expectCommentaryTarget(markerTarget);
    },
  );
}
