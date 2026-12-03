import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/page_shape_sync_diagnostics.dart';
import 'package:otzaria/core/diagnostics/app_context_snapshot.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';

import '../helpers/memory_settings_cache.dart';

void main() {
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  test('captures are lazy, bounded and released with their pane', () {
    final diagnostics = PageShapeSyncDiagnostics();
    var calls = 0;
    final owners = List.generate(100, (_) => Object());
    for (final owner in owners) {
      diagnostics.register(owner, () {
        calls++;
        return {'index': calls};
      });
    }
    expect(calls, 0);
    final snapshot = diagnostics.collect();
    expect(calls, PageShapeSyncDiagnostics.maxPanes);
    expect(snapshot['paneCount'], 100);
    expect(snapshot['truncated'], isTrue);
    expect(
      snapshot['panes'] as List,
      hasLength(PageShapeSyncDiagnostics.maxPanes),
    );
    for (final owner in owners) {
      diagnostics.unregister(owner);
    }
    expect(diagnostics.collect()['panes'], isEmpty);
    expect(calls, PageShapeSyncDiagnostics.maxPanes);
  });

  test('one failed pane does not hide the others or expose book text', () {
    final diagnostics = PageShapeSyncDiagnostics()
      ..register(Object(), () => throw StateError('private text'))
      ..register(Object(), () => {'attached': true});
    expect(diagnostics.collect()['panes'], [
      {'error': 'StateError'},
      {'attached': true},
    ]);
  });

  test('background tabs and unmounted readers are never captured', () {
    final current = TextBookTab(book: TextBook(title: 'current'), index: 0);
    final background = TextBookTab(
      book: TextBook(title: 'background'),
      index: 0,
    );
    addTearDown(current.dispose);
    addTearDown(background.dispose);
    final owner = Object();
    current.pageShapeSyncDiagnostics.register(owner, () => {'column': 'right'});
    background.pageShapeSyncDiagnostics.register(
      Object(),
      () => throw StateError('background'),
    );
    final tabs = TabsState(tabs: [current, background], currentTabIndex: 0);
    expect(describeReadingSync(tabs), {
      'schema': 1,
      'tabIndex': 0,
      'readers': [
        {
          'pane': 0,
          'activePane': true,
          'bookId': null,
          'source': 'official',
          'alternateVersion': false,
          'paneCount': 1,
          'truncated': false,
          'panes': [
            {'column': 'right'},
          ],
        },
      ],
    });
    current.pageShapeSyncDiagnostics.unregister(owner);
    expect(describeReadingSync(tabs), isNull);
  });
}
