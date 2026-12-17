import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import 'page_shape_commentary_no_links_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'Page shape: near the edge of the loaded links window the column is the same whether scrolled to or opened there (#7071)',
    (tester) async {
      // גלילה של 60 שורות אינה טוענת חלון חדש (סף 120), ולכן הקישור של רש"י
      // בשורה 1250 לא נטען אחרי הגלילה — אבל כן נטען בפתיחה ישירה בשורה 1060.
      final result = await rashiEmptyScrolledVsOpened(
        tester,
        openAt: 1000,
        scrollTo: 1060,
        rashiSource: 1250,
      );
      expect(result.scrolled, result.opened);
    },
  );
}
