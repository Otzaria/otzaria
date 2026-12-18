import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/plugins/services/plugin_tab_info.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';

import '../test_helpers/memory_cache_provider.dart';

void main() {
  ToolTab plugin() => ToolTab(toolId: 'com.example.plugin', title: 'שני טורים');

  group('tabTooltipOf', () {
    test('בלי טולטיפ מותאם — הכותרת המוצגת', () {
      final tab = plugin();
      expect(tabTooltipOf(tab), 'שני טורים');
      tab.applyPluginTabInfo(PluginTabInfoUpdate.parse({'title': 'בראשית א'}));
      expect(tabTooltipOf(tab), 'בראשית א');
    });

    test('טולטיפ שהתוסף קבע מחליף את הכותרת', () {
      final tab = plugin()
        ..applyPluginTabInfo(
          PluginTabInfoUpdate.parse({
            'title': 'בראשית א',
            'tooltip': 'בראשית, פרק א\nשני טורים',
          }),
        );
      expect(tabTooltipOf(tab), 'בראשית, פרק א\nשני טורים');
    });

    test(
      'פיצול שומר כותרת רגילה בלי override ומשלב טולטיפים לפי סדר החלוניות',
      () {
        final first = plugin();
        final second = plugin()..title = 'כלי נוסף';
        final tab = CombinedTab(rightTab: first, leftTab: second);
        expect(tabTooltipOf(tab), tab.title);
        first.applyPluginTabInfo(
          PluginTabInfoUpdate.parse({
            'title': 'בראשית א',
            'tooltip': 'בראשית, פרק א',
          }),
        );
        expect(tabTooltipOf(tab), 'בראשית, פרק א\nכלי נוסף');
        second.applyPluginTabInfo(
          PluginTabInfoUpdate.parse({'tooltip': 'פרטים\nנוספים'}),
        );
        expect(tabTooltipOf(tab), 'בראשית, פרק א\nפרטים\nנוספים');
        first.applyPluginTabInfo(PluginTabInfoUpdate.parse({'tooltip': null}));
        second.applyPluginTabInfo(PluginTabInfoUpdate.parse({'tooltip': null}));
        expect(tabTooltipOf(tab), 'משולב: בראשית א | כלי נוסף');
      },
    );

    test('כלי מובנה לעולם לא מקבל טולטיפ מותאם', () {
      expect(
        tabTooltipOf(ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה')),
        'לוח שנה',
      );
    });
  });

  testWidgets('LiveTabTitleBuilder מוסר לבונה את הכותרת והטולטיפ המותאמים', (
    tester,
  ) async {
    final tab = plugin()
      ..applyPluginTabInfo(
        PluginTabInfoUpdate.parse({'title': 'בראשית א', 'tooltip': 'פרטים'}),
      );
    late String shownTitle;
    late String shownTooltip;

    await tester.pumpWidget(
      MaterialApp(
        home: LiveTabTitleBuilder(
          tab: tab,
          builder: (context, displayTitle, tooltipMessage, titleLocation) {
            shownTitle = displayTitle;
            shownTooltip = tooltipMessage;
            return const SizedBox();
          },
        ),
      ),
    );

    expect(shownTitle, 'בראשית א');
    expect(shownTooltip, 'פרטים');
  });

  group('LiveTabTitleBuilder בכרטיסיית ספר (#6447)', () {
    setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

    Future<(String, String, String?)> build(
      WidgetTester tester,
      String bookTitle,
      String location, {
      bool optional = false,
    }) async {
      final tab = TextBookTab(
        book: TextBook(title: bookTitle),
        index: 0,
      )..currentTitle.value = location;
      late (String, String, String?) shown;
      await tester.pumpWidget(
        MaterialApp(
          home: LiveTabTitleBuilder(
            tab: tab,
            builder: (context, displayTitle, tooltipMessage, titleLocation) {
              shown = (displayTitle, tooltipMessage, titleLocation);
              return Directionality(
                textDirection: TextDirection.rtl,
                child: Center(
                  child: SizedBox(
                    width: 180,
                    child: DefaultTextStyle(
                      style: const TextStyle(fontSize: 10),
                      child: Builder(
                        builder: (context) => buildFadedTabTitle(
                          context,
                          displayTitle,
                          location: titleLocation,
                          bookTitle: optional ? bookTitle : null,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      tab.dispose();
      return shown;
    }

    testWidgets('מיקום שמתחיל בשם הספר אינו מכפיל אותו', (tester) async {
      final shown = await build(
        tester,
        'שו״ת הרשב״א חלק א',
        'שו״ת הרשב״א חלק א, סימן תקמח',
      );
      expect(shown.$1, 'שו״ת הרשב״א חלק א, סימן תקמח');
      expect(shown.$2, 'שו״ת הרשב״א חלק א, סימן תקמח');
      expect(shown.$3, 'סימן תקמח');
    });

    testWidgets('מיקום בלי שם הספר מקבל אותו בראשו', (tester) async {
      final shown = await build(tester, 'עירובין', 'דף כו:');
      expect(shown.$1, 'עירובין, דף כו:');
      expect(shown.$2, 'עירובין, דף כו:');
      expect(shown.$3, 'דף כו:');
    });

    for (final (bookTitle, tocHeading) in const [
      ('שו״ת הרשב״א חלק א', 'שו"ת הרשב"א חלק א'),
      ('שו״ת הרשב״א, חלק א', 'שו"ת הרשב"א, חלק א'),
    ]) {
      testWidgets(
        'גרשיים שונים אינם מסתירים את המיקום בכרטיסייה צרה ($bookTitle)',
        (tester) async {
          final reference = '$tocHeading, סימן תקמח';
          final shown = await build(tester, bookTitle, reference);
          expect(shown.$1, reference);
          expect(shown.$2, reference);
          expect(shown.$3, 'סימן תקמח');
          expect(find.text(', סימן תקמח'), findsOneWidget);

          expect(
            await build(tester, bookTitle, reference, optional: true),
            shown,
          );
          expect(find.text(bookTitle), findsOneWidget);
          expect(find.textContaining('סימן תקמח'), findsNothing);
        },
      );
    }
  });
}
