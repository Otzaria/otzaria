import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import 'page_shape_commentary_no_links_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'Page shape: a commentator linked only to EARLIER lines shows its empty state, not text from another place (#7071)',
    (tester) async {
      await expectNoRashiHere(
        tester,
        initialIndex: 1500,
        rashiSources: [for (var i = 1; i <= 40; i += 2) i],
      );
    },
  );
}
