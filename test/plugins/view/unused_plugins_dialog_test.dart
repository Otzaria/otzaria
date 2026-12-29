import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/plugins/services/unused_plugins_notifier.dart';
import 'package:otzaria/plugins/view/unused_plugins_dialog.dart';
import 'package:otzaria/plugins/view/widgets/plugin_trust_dot.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';

import '../../test_helpers/plugin_usage_harness.dart';

void main() {
  final two = [
    usagePlugin('a', name: 'מחשבון תאריכים'),
    usagePlugin('b', name: 'Notes Sync'),
  ];
  late List<List<String>> removals;
  late bool confirm;
  late PluginUsageTracker original;

  setUp(() {
    original = PluginUsageTracker.instance;
    PluginUsageTracker.instance = PluginUsageHarness().tracker;
    removals = [];
    confirm = true;
  });
  tearDown(() => PluginUsageTracker.instance = original);

  Future<List<UnusedPluginsChoice?>> open(
    WidgetTester tester,
    List<InstalledPlugin> plugins, {
    SettingsLanguage language = SettingsLanguage.source,
    Set<String> verified = const {},
  }) async {
    final results = <UnusedPluginsChoice?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsTextScope(
          language: language,
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                await showUnusedPluginsDialog(
                  context,
                  plugins,
                  trustMarkOf: (plugin) => verified.contains(plugin.pluginId)
                      ? PluginTrustMark.verified
                      : PluginTrustMark.none,
                  onRemove: (plugins) async {
                    removals.add([for (final p in plugins) p.pluginId]);
                    return confirm;
                  },
                ),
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

  Finder box(String name) => find.ancestor(
    of: find.text(name),
    matching: find.byType(CheckboxListTile),
  );

  testWidgets('הנוסח המלא, השמות וארבע הפעולות', (tester) async {
    await open(tester, two, verified: {'a'});
    for (final text in [
      'תוספים והרחבות שאינם בשימוש',
      'שמנו לב שהתוספים וההרחבות הבאים לא היו בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.',
      'מחשבון תאריכים',
      'Notes Sync',
      'התקנת תוספים והרחבות רבים שאינם נחוצים עלולה להכביד על המחשב, להשפיע על ביצועי התוכנה ולפגוע בנוחות ובחוויית השימוש.',
      'מומלץ להסיר את מה שאינכם משתמשים בו ולהשאיר רק את מה שנחוץ לכם.',
      'הסר את כולם',
      'פתח בניהול התוספים',
      'הזכר לי מאוחר יותר',
      'אל תציג שוב עבור אלו',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(
      Directionality.of(tester.element(find.text('מחשבון תאריכים'))),
      TextDirection.rtl,
    );
    expect(
      tester
          .widgetList<PluginTrustDot>(find.byType(PluginTrustDot))
          .map((dot) => dot.mark),
      [PluginTrustMark.verified, PluginTrustMark.none],
    );
  });

  testWidgets('הנוסח לפי הסוג והמספר, בעברית ובאנגלית', (tester) async {
    for (final (plugins, verified, title, english) in [
      (two, <String>{}, 'הרחבות שאינן בשימוש', 'Unused extensions'),
      (two, {'a', 'b'}, 'תוספים שאינם בשימוש', 'Unused plugins'),
      (
        two,
        {'b'},
        'תוספים והרחבות שאינם בשימוש',
        'Unused plugins and extensions',
      ),
      (two.sublist(1), <String>{}, 'הרחבה שאינה בשימוש', 'Unused extension'),
      (two.sublist(1), {'b'}, 'תוסף שאינו בשימוש', 'Unused plugin'),
    ]) {
      await open(tester, plugins, verified: verified);
      expect(find.text(title), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await open(
        tester,
        plugins,
        verified: verified,
        language: SettingsLanguage.english,
      );
      expect(find.text(english), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text(english))),
        TextDirection.ltr,
      );
      final hebrew = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(UnusedPluginsDialog),
              matching: find.byType(Text),
            ),
          )
          .where((text) => RegExp('[א-ת]').hasMatch(text.data ?? ''))
          .map((text) => text.data);
      expect(
        hebrew,
        plugins.length == 2 ? ['מחשבון תאריכים'] : isEmpty,
        reason: 'רק שם התוסף עצמו בעברית',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('כל כפתור מחזיר את הבחירה שלו', (tester) async {
    for (final (label, choice) in [
      ('הסר את כולם', UnusedPluginsChoice.removed),
      ('פתח בניהול התוספים', UnusedPluginsChoice.manage),
      ('הזכר לי מאוחר יותר', UnusedPluginsChoice.later),
      ('אל תציג שוב עבור אלו', UnusedPluginsChoice.never),
    ]) {
      final results = await open(tester, two);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(results, [choice], reason: label);
      expect(find.byType(UnusedPluginsDialog), findsNothing);
    }
    expect(removals, [
      ['a', 'b'],
    ]);
  });

  testWidgets('הורדת סימון מוציאה מההסרה, ובלי סימון הכפתור כבוי', (
    tester,
  ) async {
    await open(tester, two);
    await tester.tap(box('Notes Sync'));
    await tester.pumpAndSettle();
    expect(find.text('הסר מסומנים (1)'), findsOneWidget);

    await tester.tap(box('מחשבון תאריכים'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('הסר מסומנים (0)'));
    await tester.pumpAndSettle();
    expect(removals, isEmpty);

    await tester.tap(box('מחשבון תאריכים'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('הסר מסומנים (1)'));
    await tester.pumpAndSettle();
    expect(removals, [
      ['a'],
    ]);
  });

  testWidgets('ביטול האישור משאיר את ההודעה עם הסימונים', (tester) async {
    confirm = false;
    final results = await open(tester, two);
    await tester.tap(box('Notes Sync'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('הסר מסומנים (1)'));
    await tester.pumpAndSettle();
    expect(results, isEmpty);
    expect(find.text('הסר מסומנים (1)'), findsOneWidget);
  });

  testWidgets('פריט אחד: בלי תיבת סימון, וכפתור "הסר"', (tester) async {
    final results = await open(tester, two.take(1).toList());
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('אל תציג שוב עבור פריט זה'), findsOneWidget);
    await tester.tap(find.text('הסר'));
    await tester.pumpAndSettle();
    expect(results, [UnusedPluginsChoice.removed]);
    expect(removals, [
      ['a'],
    ]);
  });

  testWidgets('מקלדת: Escape ו-Enter דוחים ואינם מסירים', (tester) async {
    var results = await open(tester, two);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(results, [null]);

    results = await open(tester, two);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(results, [UnusedPluginsChoice.later]);
    expect(removals, isEmpty);
  });

  testWidgets('נגישות: גודל מטרה, תוויות וניגודיות', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, two, verified: {'a'});
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
  });
}
