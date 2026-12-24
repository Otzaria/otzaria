import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/unused_extensions_notifier.dart';
import 'package:otzaria/plugins/view/unused_extensions_dialog.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';

import '../../test_helpers/plugin_usage_harness.dart';

void main() {
  final two = [
    usagePlugin('a', name: 'מחשבון תאריכים'),
    usagePlugin('b', name: 'Notes Sync'),
  ];

  Future<List<UnusedExtensionsChoice?>> open(
    WidgetTester tester,
    List<InstalledPlugin> plugins, {
    SettingsLanguage language = SettingsLanguage.source,
  }) async {
    final results = <UnusedExtensionsChoice?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsTextScope(
          language: language,
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                await showUnusedExtensionsDialog(context, plugins),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return results;
  }

  testWidgets('הנוסח המלא, שמות ההרחבות ושלוש הפעולות', (tester) async {
    await open(tester, two);
    for (final text in [
      'הרחבות שאינן בשימוש',
      'שמנו לב שההרחבות הבאות לא היו בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.',
      'מחשבון תאריכים',
      'Notes Sync',
      'התקנת הרחבות רבות שאינן נחוצות עלולה להכביד על המחשב, להשפיע על ביצועי התוכנה ולפגוע בנוחות ובחוויית השימוש.',
      'מומלץ להסיר הרחבות שאינכם משתמשים בהן ולהשאיר רק את ההרחבות הנחוצות לכם.',
      'ניהול הרחבות',
      'הזכר לי מאוחר יותר',
      'אל תציג שוב עבור הרחבות אלו',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(
      Directionality.of(tester.element(find.text('מחשבון תאריכים'))),
      TextDirection.rtl,
    );
  });

  testWidgets('הרחבה אחת: לשון יחיד', (tester) async {
    await open(tester, two.take(1).toList());
    expect(find.text('הרחבה שאינה בשימוש'), findsOneWidget);
    expect(find.text('אל תציג שוב עבור הרחבה זו'), findsOneWidget);
    expect(find.textContaining('ההרחבה הבאה לא הייתה'), findsOneWidget);
    expect(find.text('הרחבות שאינן בשימוש'), findsNothing);
  });

  testWidgets('באנגלית: תרגום מלא וכיוון LTR, ביחיד וברבים', (tester) async {
    await open(tester, two, language: SettingsLanguage.english);
    for (final text in [
      'Unused extensions',
      'Manage extensions',
      'Remind me later',
      "Don't show again for these extensions",
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(
      Directionality.of(tester.element(find.text('Unused extensions'))),
      TextDirection.ltr,
    );
    final hebrew = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(UnusedExtensionsDialog),
            matching: find.byType(Text),
          ),
        )
        .where((text) => RegExp('[א-ת]').hasMatch(text.data ?? ''))
        .map((text) => text.data);
    expect(hebrew, ['מחשבון תאריכים'], reason: 'רק שם ההרחבה עצמה בעברית');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await open(
      tester,
      two.take(1).toList(),
      language: SettingsLanguage.english,
    );
    expect(find.text('Unused extension'), findsOneWidget);
    expect(find.text("Don't show again for this extension"), findsOneWidget);
  });

  testWidgets('כל כפתור מחזיר את הבחירה שלו', (tester) async {
    for (final (label, choice) in [
      ('ניהול הרחבות', UnusedExtensionsChoice.manage),
      ('הזכר לי מאוחר יותר', UnusedExtensionsChoice.later),
      ('אל תציג שוב עבור הרחבות אלו', UnusedExtensionsChoice.never),
    ]) {
      final results = await open(tester, two);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(results, [choice], reason: label);
      expect(find.byType(UnusedExtensionsDialog), findsNothing);
    }
  });

  testWidgets('מקלדת: Escape דוחה, ו-Enter פותח את הניהול', (tester) async {
    var results = await open(tester, two);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(results, [null]);

    results = await open(tester, two);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(results, [UnusedExtensionsChoice.manage]);
  });

  testWidgets('נגישות: גודל מטרה, תוויות וניגודיות', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, two);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
  });
}
