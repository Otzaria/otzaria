import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/view/split_pane_view.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

/// פתיחה עצמאית של יעד בתוכן העניינים, בלי להזיז את מקום הקריאה המקורי.
List<AppContextMenuEntry> buildTocOpenMenuEntries(
  BuildContext context, {
  required Book book,
  required int index,
}) {
  final coordinator = bookOpenCoordinatorOf(context);
  final tabs = coordinator.tabsBloc;
  final source =
      context.findAncestorWidgetOfExactType<SplitPaneView>()?.root ??
      tabs.state.currentTab;

  OpenedTab buildTarget() =>
      coordinator.buildTab(book, index, '', explicitIndex: true)
        // גם עותק בחלון אחר צריך רשומת היסטוריה נפרדת מהמקור.
        ..historySlot = OpenedTab.newHistorySlot();

  return [
    AppContextMenuEntry(
      label: context.settingsText('פתח בכרטיסייה חדשה'),
      icon: FluentIcons.tab_add_24_regular,
      onTap: () => tabs.add(
        AddTab(buildTarget(), insertAfter: source, inBackground: true),
      ),
    ),
    if (RunnerWindowChannel.canOpenWindows)
      AppContextMenuEntry(
        label: context.settingsText('פתח בחלון חדש'),
        icon: FluentIcons.window_new_24_regular,
        // קוראים את ה-context לפני ההמתנה; התפריט יכול להיסגר בינתיים.
        onTap: () => _openTargetWindow(buildTarget()),
      ),
  ];
}

Future<void> _openTargetWindow(OpenedTab tab) async {
  final opener = WindowOpener.current;
  try {
    if (!await opener.canOpenAnotherWindow()) {
      await opener.reportOpenWindowFailure();
      return;
    }
    if (!await opener.openWindow(tab: tab)) {
      await opener.reportOpenWindowFailure();
    }
  } finally {
    // WindowOpener יוצר עותק עצמאי, ולכן הטאב הזמני נשאר בבעלותנו.
    tab.dispose();
  }
}
