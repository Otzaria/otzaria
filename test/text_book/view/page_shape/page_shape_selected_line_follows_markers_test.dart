import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import 'page_shape_inline_markers_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'A selected long paragraph keeps following its inline markers (issue #7846)',
    (tester) async {
      useTempMarkersDataRoot('7846-markers-');
      final (bloc, tab) = await pumpMarkersPageShape(tester);
      await pumpMarkersUntil(
        tester,
        () => markersCommentaryViewer().evaluate().length == 2,
      );
      final main = find.byWidgetPredicate(
        (w) => w is SimpleTextViewer && w.isMainText,
      );
      await tester.drag(main, const Offset(0, -500));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();

      bloc.add(const UpdateSelectedIndex(markersLongLine));
      await tester.pumpAndSettle();

      // קריאה בתוך הסימן הנבחר: המפרש ממשיך לפי הסמן שכבר נקרא.
      await tester.drag(main, const Offset(0, -700));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect((bloc.state as TextBookLoaded).selectedIndex, markersLongLine);
      final k = markerAtSyncLine(tab);
      expect(k, inInclusiveRange(2, markerCount - 3));
      expectMarkersCommentaryTarget(
        tester,
        inInclusiveRange(
          markerCommentaryLine(k - 1),
          markerCommentaryLine(k + 1),
        ),
        reason: 'marker=$k',
      );

      // שורה נבחרת בלי סמנים — המפרש נצמד אליה כמו היום.
      bloc.add(const UpdateSelectedIndex(30));
      await tester.pumpAndSettle();
      expectMarkersCommentaryTarget(tester, equals(31 * 8));
    },
  );
}
