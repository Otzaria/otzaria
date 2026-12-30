import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/services/windows_jump_list_service.dart';

const _view = AppWindowId('window-view-2');

void main() {
  late List<List<Map<String, Object>>> sent;
  late WindowsJumpListService service;

  setUp(() {
    sent = [];
    service = WindowsJumpListService(
      isSupported: true,
      sender: (categories) async {
        sent.add(categories);
        return true;
      },
    );
  });

  List<String> titlesOf(Map<String, Object> category) => [
    for (final item in category['items'] as List) (item as Map)['title'],
  ];

  String linkAt(int index) {
    final items = service.buildCategories().single['items'] as List;
    return (items[index] as Map)['uri'] as String;
  }

  int? resolve(String link, List<OpenedTab> tabs) {
    final action =
        ExternalUriRouter.parseUri(Uri.parse(link)) as SwitchToTabAction;
    return resolveSwitchToTabIndex(tabs, index: action.index, key: action.key);
  }

  test('one window — a single "open tabs" category', () async {
    service.updateWindow(AppWindowId.primary, [_Tab('בראשית'), _Tab('שמות')]);
    await pumpEventQueue();

    final categories = sent.single;
    expect(
      categories.single['title'],
      WindowsJumpListService.singleWindowCategory,
    );
    expect(titlesOf(categories.single), ['בראשית', 'שמות']);
  });

  test(
    'the first send waits for reveal and publishes the latest tabs',
    () async {
      service = WindowsJumpListService(
        isSupported: true,
        waitForReveal: true,
        sender: (categories) async {
          sent.add(categories);
          return true;
        },
      );
      service
        ..updateWindow(AppWindowId.primary, [_Tab('א')])
        ..updateWindow(_view, [_Tab('ב')])
        ..updateWindow(AppWindowId.primary, [_Tab('ג')])
        ..removeWindow(_view);
      await pumpEventQueue();
      expect(sent, isEmpty);

      service.windowRevealed(AppWindowId.primary);
      await pumpEventQueue();
      expect(titlesOf(sent.single.single), ['ג']);
    },
  );

  test('an empty startup still sends the new-window task once', () async {
    service = WindowsJumpListService(
      isSupported: true,
      waitForReveal: true,
      sender: (categories) async {
        sent.add(categories);
        return true;
      },
    );
    service
      ..windowRevealed(AppWindowId.primary)
      ..windowRevealed(AppWindowId.primary);
    await pumpEventQueue();

    expect(sent, [isEmpty]);
  });

  test('a view revealed first omits both unrevealed windows', () async {
    const otherView = AppWindowId('window-view-3');
    service = WindowsJumpListService(
      isSupported: true,
      waitForReveal: true,
      sender: (categories) async {
        sent.add(categories);
        return true;
      },
    );
    service
      ..updateWindow(AppWindowId.primary, [_Tab('א')])
      ..updateWindow(_view, [_Tab('ב')])
      ..updateWindow(otherView, [_Tab('ג')])
      ..setWindowShown(AppWindowId.primary, shown: true)
      ..windowRevealed(_view);
    await pumpEventQueue();
    expect(titlesOf(sent.single.single), ['ב']);

    service.windowRevealed(AppWindowId.primary);
    await pumpEventQueue();
    expect(sent.last.map(titlesOf), [
      ['א'],
      ['ב'],
    ]);

    service.windowRevealed(otherView);
    await pumpEventQueue();
    expect(sent.last.map(titlesOf), [
      ['א'],
      ['ב'],
      ['ג'],
    ]);
  });

  test(
    'a rebuilt view is still revealed, a reused slot must reveal again',
    () async {
      service = WindowsJumpListService(
        isSupported: true,
        waitForReveal: true,
        sender: (categories) async {
          sent.add(categories);
          return true;
        },
      );
      service
        ..updateWindow(_view, [_Tab('א')])
        ..windowRevealed(_view)
        ..removeWindowTabs(_view)
        ..updateWindow(_view, [_Tab('ב')]);
      expect(titlesOf(service.buildCategories().single), ['ב']);

      service
        ..removeWindow(_view)
        ..updateWindow(_view, [_Tab('ג')]);
      expect(service.buildCategories(), isEmpty);
      service.windowRevealed(_view);
      expect(titlesOf(service.buildCategories().single), ['ג']);
    },
  );

  test('each item opens its tab in its window', () {
    final target = _Tab('ג');
    service
      ..updateWindow(AppWindowId.primary, [_Tab('א')])
      ..updateWindow(_view, [_Tab('ב'), target]);

    final items = service.buildCategories()[1]['items'] as List;
    final uri = Uri.parse((items[1] as Map)['uri'] as String);
    final action = ExternalUriRouter.parseUri(uri) as SwitchToTabAction;
    expect(action.index, isNull);
    expect(action.window, _view);
    expect(action.key, target.runtimeId);
  });

  test('several windows — a category per window, main first', () {
    service
      ..updateWindow(_view, [_Tab('ב')])
      ..updateWindow(AppWindowId.primary, [_Tab('א')]);

    final categories = service.buildCategories();
    expect(categories.map((c) => c['title']), ['חלון 1', 'חלון 2']);
    expect(titlesOf(categories[0]), ['א']);
    expect(titlesOf(categories[1]), ['ב']);
  });

  test('hidden and empty windows are left out', () {
    service
      ..updateWindow(AppWindowId.primary, [_Tab('א')])
      ..updateWindow(_view, [_Tab('ב')])
      ..updateWindow(const AppWindowId('window-view-3'), [])
      ..setWindowShown(AppWindowId.primary, shown: false);

    final categories = service.buildCategories();
    expect(
      categories.single['title'],
      WindowsJumpListService.singleWindowCategory,
    );
    expect(titlesOf(categories.single), ['ב']);

    service.setWindowShown(AppWindowId.primary, shown: true);
    expect(service.buildCategories(), hasLength(2));
  });

  test('a closed window is removed', () async {
    service
      ..updateWindow(AppWindowId.primary, [_Tab('א')])
      ..updateWindow(_view, [_Tab('ב')]);
    await pumpEventQueue();
    service.removeWindow(_view);
    await pumpEventQueue();

    expect(titlesOf(sent.last.single), ['א']);
  });

  test('an unchanged list is not sent again', () async {
    final tab = _Tab('א');
    service.updateWindow(AppWindowId.primary, [tab]);
    await pumpEventQueue();
    service.updateWindow(AppWindowId.primary, [tab]);
    await pumpEventQueue();

    expect(sent, hasLength(1));
  });

  test('updates during a send collapse into the latest one', () async {
    final release = Completer<void>();
    service = WindowsJumpListService(
      isSupported: true,
      sender: (categories) async {
        sent.add(categories);
        await release.future;
        return true;
      },
    );

    service.updateWindow(AppWindowId.primary, [_Tab('א')]);
    service.updateWindow(AppWindowId.primary, [_Tab('ב')]);
    service.updateWindow(AppWindowId.primary, [_Tab('ג')]);
    release.complete();
    await pumpEventQueue();

    expect(sent.map((c) => titlesOf(c.single)), [
      ['א'],
      ['ג'],
    ]);
  });

  test('a failed send is retried on the next change', () async {
    var ok = false;
    service = WindowsJumpListService(
      isSupported: true,
      sender: (categories) async {
        sent.add(categories);
        return ok;
      },
    );

    service.updateWindow(AppWindowId.primary, [_Tab('א')]);
    await pumpEventQueue();
    ok = true;
    service.updateWindow(_view, []);
    await pumpEventQueue();

    expect(sent, hasLength(2));
  });

  test('duplicate titles remain distinct after tabs are moved or closed', () {
    final first = _Tab('בראשית');
    final second = _Tab('בראשית');
    service.updateWindow(_view, [first, second]);
    final link = linkAt(1);

    expect(resolve(link, [second, first]), 0);
    expect(resolve(link, [first]), isNull);
    expect(link, isNot(linkAt(0)));
  });

  test('a replacement window in the same slot cannot consume an old link', () {
    service.updateWindow(_view, [_Tab('בראשית')]);
    final link = linkAt(0);
    service.removeWindow(_view);

    final reopened = _Tab('בראשית');
    service.updateWindow(_view, [reopened]);
    expect(resolve(link, [reopened]), isNull);
  });

  test('the removed destination arguments survive reorder and rename', () {
    final first = _Tab('בראשית');
    final second = _Tab('שמות');
    service.updateWindow(_view, [first, second]);
    final removedArguments = linkAt(1);
    second.title = 'שמות א';
    service.updateWindow(_view, [second, first]);
    expect(linkAt(0), removedArguments);
  });

  test('copying a live split tab preserves the link, cloning does not', () {
    final original = CombinedTab(rightTab: _Tab('א'), leftTab: _Tab('ב'));
    service.updateWindow(_view, [original]);
    final link = linkAt(0);
    final swapped = original.copyWith(
      rightTab: original.leftTab,
      leftTab: original.rightTab,
    );
    expect(resolve(link, [swapped]), 0);
    expect(resolve(link, [original.clone()]), isNull);
  });

  test('untitled tabs are skipped', () {
    final tabs = [_Tab(' '), _Tab('ב')];
    service.updateWindow(AppWindowId.primary, tabs);
    service.updateWindow(_view, [_Tab('')]);

    final categories = service.buildCategories();
    final items = categories.single['items'] as List;
    expect(items, hasLength(1));
    expect(resolve(linkAt(0), tabs), 1);
  });

  test('a rebuilt hidden main stays hidden', () {
    service
      ..updateWindow(AppWindowId.primary, [_Tab('א')])
      ..updateWindow(_view, [_Tab('ב')])
      ..setWindowShown(AppWindowId.primary, shown: false)
      ..removeWindowTabs(AppWindowId.primary)
      ..updateWindow(AppWindowId.primary, [_Tab('א')]);

    expect(titlesOf(service.buildCategories().single), ['ב']);
  });

  test('does nothing off Windows', () async {
    service = WindowsJumpListService(
      isSupported: false,
      sender: (categories) async {
        sent.add(categories);
        return true;
      },
    );
    service.updateWindow(AppWindowId.primary, [_Tab('א')]);
    await pumpEventQueue();

    expect(sent, isEmpty);
  });
}

class _Tab extends OpenedTab {
  _Tab(super.title);

  @override
  OpenedTab clone() => _Tab(title);

  @override
  Map<String, dynamic> toJson() => {'type': '_Tab', 'title': title};
}
