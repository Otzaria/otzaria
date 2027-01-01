import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

import 'stub_settings_bloc.dart';

/// [StubSettingsBloc] שהבדיקה שולחת ממנו מצבים.
class EmittingSettingsBloc extends StubSettingsBloc {
  EmittingSettingsBloc([super.initialState]);

  void emitState(SettingsState state) => emit(state);
}

/// מקדם את הזמן בלי pumpAndSettle, שלא נגמר כשסמן של שדה חיפוש מהבהב.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// סופר בניות מחדש של רכיבים שנוצרו מתחת לרכיב ששמו [creator].
int Function() countRebuildsUnder(String creator) {
  var rebuilt = 0;
  debugOnRebuildDirtyWidget = (element, _) {
    if (element.debugGetCreatorChain(400).contains(creator)) rebuilt++;
  };
  addTearDown(() => debugOnRebuildDirtyWidget = null);
  return () => rebuilt;
}

/// שומר בזו אחר זו הגדרות שאף קורא לא מציג (גיבוי, עדכונים, הורדות, אינדקס,
/// כלים, מקורות הספרייה), וכל פעם חוזר למצב ההתחלתי.
Future<void> saveSettingsNoReaderShows(
  WidgetTester tester,
  EmittingSettingsBloc settings,
) async {
  final initial = settings.state;
  final changes = <SettingsState>[
    initial.copyWith(autoBackupFrequency: 'daily'),
    initial.copyWith(backupSections: const {'notes': false}),
    initial.copyWith(updateCheckFrequency: 'never'),
    initial.copyWith(downloadsWifiOnly: !initial.downloadsWifiOnly),
    initial.copyWith(indexPdfBooks: !initial.indexPdfBooks),
    initial.copyWith(builtInToolsOrder: const ['calendar', 'gematria']),
    initial.copyWith(showHebrewBooks: !initial.showHebrewBooks),
  ];
  for (final changed in changes) {
    settings.emitState(changed);
    await tester.pump();
    await tester.pump();
    settings.emitState(initial);
    await tester.pump();
    await tester.pump();
  }
}

/// שומר הגדרה ש[change] משנה, ומחזיר את מספר הבניות שנוספו.
Future<int> saveSetting(
  WidgetTester tester,
  EmittingSettingsBloc settings,
  int Function() rebuilds,
  SettingsState Function(SettingsState state) change,
) async {
  final before = rebuilds();
  settings.emitState(change(settings.state));
  await tester.pump();
  await tester.pump();
  return rebuilds() - before;
}
