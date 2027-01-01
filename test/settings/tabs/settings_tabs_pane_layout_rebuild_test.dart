// מסך ההגדרות נשאר חי ברקע אחרי הביקור הראשון (KeepAlivePage). גרירה של
// חלונית במסך הקריאה שומרת את הרוחב ב-SettingsBloc בסוף הגרירה; אף לשונית
// הגדרות אינה מציגה רוחבי חלוניות, ולכן שינוי כזה לא בונה אותה מחדש.
import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets show debugOnRebuildDirtyWidget;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/settings/tabs/design_settings_tab.dart';
import 'package:otzaria/settings/tabs/text_settings_tab.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  Future<SettingsBloc> pumpTab(WidgetTester tester, Widget tab) async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = SettingsRepository();
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
      ensureFontLoaded: (_) async {},
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: SettingsTextScope(
            language: SettingsLanguage.hebrew,
            child: Scaffold(
              body: BlocProvider<SettingsBloc>.value(value: bloc, child: tab),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return bloc;
  }

  Future<int> rebuiltAfter(
    WidgetTester tester,
    SettingsBloc bloc,
    SettingsEvent event,
  ) async {
    var rebuilt = 0;
    final previous = widgets.debugOnRebuildDirtyWidget;
    // הרכיב של ה-BlocProvider עצמו לא נספר: הוא רק מודיע לתלויים בו.
    widgets.debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is! InheritedWidget) rebuilt++;
    };
    try {
      bloc.add(event);
      await tester.pumpAndSettle();
    } finally {
      widgets.debugOnRebuildDirtyWidget = previous;
    }
    return rebuilt;
  }

  const paneLayoutEvents = <SettingsEvent>[
    UpdateSidebarWidth(420),
    UpdateCommentaryPaneWidth(510),
    UpdateFacetFilteringWidth(260),
    UpdateReadingTabsColumnWidth(230),
    UpdateReadingTabsColumnCollapsed(true),
  ];

  for (final (name, tab) in [
    ('עיצוב', const DesignSettingsTab()),
    ('טקסט', const TextSettingsTab()),
  ]) {
    testWidgets('לשונית $name: רוחב חלונית שנשמר לא בונה אותה מחדש', (
      tester,
    ) async {
      final bloc = await pumpTab(tester, tab);
      for (final event in paneLayoutEvents) {
        expect(
          await rebuiltAfter(tester, bloc, event),
          0,
          reason: '$event',
        );
      }
      // הגדרה שהלשונית כן מציגה עדיין מרעננת אותה.
      expect(
        await rebuiltAfter(tester, bloc, const UpdateDarkMode(true)),
        greaterThan(0),
      );
    });
  }
}
