import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import 'page_shape_commentary_no_links_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'Page shape follows a sparse commentary into and out of empty windows',
    expectRashiTracksWindow,
  );
}
