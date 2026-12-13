import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/resolving_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';

/// מדיניות לפתיחת ספר ביוזמת המשתמש; מיקוד ושחזור היסטוריה נשארים מפורשים.
TabsEvent bookOpeningEvent(OpenOrFocusTab request) {
  if (!request.matchHistorySlot &&
      _isReadingTab(request.tab) &&
      Settings.getValue<bool>(
            SettingsRepository.keyOpenBooksInNewTab,
            defaultValue: false,
          ) ==
          true) {
    final tab = request.tab..historySlot = OpenedTab.newHistorySlot();
    if (tab is ResolvingTab) {
      tab.fallbackTab.historySlot = tab.historySlot;
    }
    return AddTab(
      tab,
      insertAdjacent: request.insertAdjacent,
      inBackground: request.inBackground,
    );
  }
  return request;
}

bool _isReadingTab(OpenedTab tab) => switch (tab) {
  TextBookTab() || PdfBookTab() => true,
  ResolvingTab(:final fallbackTab) => _isReadingTab(fallbackTab),
  _ => false,
};
