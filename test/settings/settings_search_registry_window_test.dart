import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/view/settings_screen.dart';

void main() {
  test('בקשת ניווט מגיעה רק לחלון שלה', () {
    SettingsSearchRegistry inWindow(String id) =>
        SettingsSearchRegistry.forWindow(AppWindowKeys(id: AppWindowId(id)));
    final first = inWindow('a');
    final second = inWindow('b');
    final notified = <String>[];
    first.addListener(() => notified.add('a'));
    second.addListener(() => notified.add('b'));

    second.navigateToEntry(
      const SettingsSearchEntry(
        id: 'x',
        tab: SettingsTab.system,
        title: 'x',
        subtitle: '',
        cardId: 'system.backup',
      ),
    );

    expect(notified, ['b']);
    expect(first.pendingRequest, isNull);
    expect(second.pendingRequest?.entryId, 'x');
  });

  test('כל פנייה לאותו חלון מקבלת אותו רישום', () {
    final keys = AppWindowKeys(id: const AppWindowId('a'));
    expect(
      SettingsSearchRegistry.forWindow(keys),
      same(SettingsSearchRegistry.forWindow(keys)),
    );
  });
}
