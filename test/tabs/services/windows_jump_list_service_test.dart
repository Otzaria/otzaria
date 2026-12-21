import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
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

  test('each item opens its tab in its window', () {
    service
      ..updateWindow(AppWindowId.primary, [_Tab('א')])
      ..updateWindow(_view, [_Tab('ב'), _Tab('ג')]);

    final items = service.buildCategories()[1]['items'] as List;
    final uri = Uri.parse((items[1] as Map)['uri'] as String);
    final action = ExternalUriRouter.parseUri(uri) as SwitchToTabAction;
    expect(action.index, 1);
    expect(action.window, _view);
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
    service.updateWindow(AppWindowId.primary, [_Tab('א')]);
    await pumpEventQueue();
    service.updateWindow(AppWindowId.primary, [_Tab('א')]);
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

  test('the link carries the title key', () {
    service.updateWindow(AppWindowId.primary, [_Tab('א'), _Tab('ב')]);

    final items = service.buildCategories().single['items'] as List;
    final uri = Uri.parse((items[1] as Map)['uri'] as String);
    final action = ExternalUriRouter.parseUri(uri) as SwitchToTabAction;
    expect(action.key, WindowsJumpListService.tabKey('ב'));
    expect(action.key, isNot(WindowsJumpListService.tabKey('א')));
  });

  test('untitled tabs are skipped but keep their position', () {
    service.updateWindow(AppWindowId.primary, [_Tab(' '), _Tab('ב')]);
    service.updateWindow(_view, [_Tab('')]);

    final categories = service.buildCategories();
    final items = categories.single['items'] as List;
    expect(items, hasLength(1));
    final uri = Uri.parse((items.single as Map)['uri'] as String);
    expect((ExternalUriRouter.parseUri(uri) as SwitchToTabAction).index, 1);
  });

  test('a rebuilt hidden main stays hidden', () {
    service
      ..updateWindow(AppWindowId.primary, [_Tab('א')])
      ..updateWindow(_view, [_Tab('ב')])
      ..setWindowShown(AppWindowId.primary, shown: false)
      ..removeWindow(AppWindowId.primary)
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
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'type': '_Tab', 'title': title};
}
