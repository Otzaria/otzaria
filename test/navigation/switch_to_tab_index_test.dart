import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/tabs/models/tab.dart';

void main() {
  final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];

  test('without a key — the position alone', () {
    expect(resolveSwitchToTabIndex(tabs, index: 1), 1);
    expect(resolveSwitchToTabIndex(tabs, index: 3), isNull);
  });

  test('a matching key keeps the position', () {
    expect(
      resolveSwitchToTabIndex(tabs, index: null, key: tabs[2].runtimeId),
      2,
    );
  });

  test('tabs moved since the list was built — found by key (#7933)', () {
    expect(resolveSwitchToTabIndex(tabs, index: 0, key: tabs[2].runtimeId), 2);
    expect(resolveSwitchToTabIndex(tabs, index: 9, key: tabs[1].runtimeId), 1);
  });

  test('a tab that is gone opens nothing', () {
    expect(
      resolveSwitchToTabIndex(tabs, index: 0, key: _Tab('ד').runtimeId),
      isNull,
    );
  });
}

class _Tab extends OpenedTab {
  _Tab(super.title);

  @override
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'type': '_Tab', 'title': title};
}
