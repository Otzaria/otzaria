import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/services/windows_jump_list_service.dart';

void main() {
  final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
  String key(String title) => WindowsJumpListService.tabKey(title);

  test('without a key — the position alone', () {
    expect(resolveSwitchToTabIndex(tabs, index: 1), 1);
    expect(resolveSwitchToTabIndex(tabs, index: 3), isNull);
  });

  test('a matching key keeps the position', () {
    expect(resolveSwitchToTabIndex(tabs, index: 2, key: key('ג')), 2);
  });

  test('tabs moved since the list was built — found by key (#7933)', () {
    expect(resolveSwitchToTabIndex(tabs, index: 0, key: key('ג')), 2);
    expect(resolveSwitchToTabIndex(tabs, index: 9, key: key('ב')), 1);
  });

  test('a tab that is gone opens nothing', () {
    expect(resolveSwitchToTabIndex(tabs, index: 0, key: key('ד')), isNull);
  });
}

class _Tab extends OpenedTab {
  _Tab(super.title);

  @override
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'type': '_Tab', 'title': title};
}
