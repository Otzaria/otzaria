import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/settings/tabs/system_settings_tab.dart';

void main() {
  Future<List<String>> itemsFor(
    WidgetTester tester,
    BackupImportCounts added, {
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    late List<String> items;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: language.textDirection,
          child: SettingsTextScope(
            language: language,
            child: Builder(
              builder: (context) {
                items = backupImportSummaryItems(context, added);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    return items;
  }

  testWidgets('marker highlights added by an import are listed', (
    tester,
  ) async {
    final added = BackupImportCounts()
      ..notes = 2
      ..markerHighlights = 5;
    expect(await itemsFor(tester, added), ['2 הערות', '5 סימונים במרקר']);
    expect(
      await itemsFor(tester, added, language: SettingsLanguage.english),
      contains('5 Marker highlights'),
    );
  });

  testWidgets('an import of marker highlights alone is not reported empty', (
    tester,
  ) async {
    final added = BackupImportCounts()..markerHighlights = 1;
    expect(added.total, 1);
    expect(await itemsFor(tester, added), isNotEmpty);
  });
}
