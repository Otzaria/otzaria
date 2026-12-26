import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/plugins/services/plugin_store_link_parser.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';

import '../../test_helpers/plugin_usage_harness.dart';

void main() {
  late PluginUsageHarness h;
  setUp(() => h = PluginUsageHarness());

  group('ספירת ימי שימוש', () {
    test('הרחבה בלי שימוש הופכת מועמדת אחרי 30 ימי שימוש ולא לפני', () {
      h.useAppFor(30);
      expect(h.unused, isEmpty, reason: '29 ימים מלאים והיום הנוכחי');
      h.useAppFor(1);
      expect(h.unused, ['ext']);
      expect(h.due, ['ext']);
    });

    test('כמה הפעלות ביום אחד נספרות כיום אחד', () {
      for (var day = 0; day < 15; day++) {
        h.nextDay();
        for (var launch = 0; launch < 5; launch++) {
          h.restartApp();
          h.sync();
        }
      }
      expect(h.idleDaysOf('ext'), 14);
      expect(h.unused, isEmpty);
    });

    test('ימים שבהם אוצריא לא נפתחה אינם נספרים', () {
      h.useAppFor(10);
      h.now = h.now.add(const Duration(days: 200));
      h.useAppFor(10);
      expect(h.idleDaysOf('ext'), 19);
      expect(h.unused, isEmpty);
    });

    test('אוצריא שנשארה פתוחה סופרת כל יום פעם אחת', () {
      h.sync();
      for (var day = 0; day < 5; day++) {
        h.now = h.now.add(const Duration(days: 1));
        h.tracker
          ..noteAppActive()
          ..noteAppActive();
      }
      expect(h.idleDaysOf('ext'), 5);
    });

    test('שימוש מאפס את הספירה ונשמר כתאריך השימוש האחרון', () {
      h.useAppFor(29);
      h.tracker.recordUse('ext');
      final usedOn = h.now;
      h.useAppFor(30);
      expect(h.unused, isEmpty);
      expect(
        h.tracker.lastUsedOf('ext'),
        DateTime(usedOn.year, usedOn.month, usedOn.day),
      );
      h.useAppFor(1);
      expect(h.unused, ['ext']);
    });

    test('שימוש מחודש מוריד הרחבה שכבר סומנה', () {
      h.useAppFor(40);
      expect(h.unused, ['ext']);
      h.tracker.recordUse('ext');
      expect(h.unused, isEmpty);
      expect(h.due, isEmpty);
    });

    test('יום עם שימוש אינו נספר כיום בלי שימוש', () {
      h.sync();
      h.tracker.recordUse('ext');
      h.nextDay();
      h.sync();
      expect(h.idleDaysOf('ext'), 0);
      h.nextDay();
      h.sync();
      expect(h.idleDaysOf('ext'), 1);
    });

    test('חזרה ביום אחד (אזור זמן) אינה סופרת יום פעמיים', () {
      h.useAppFor(5);
      final before = h.idleDaysOf('ext');
      h.now = h.now.subtract(const Duration(days: 1));
      h.sync();
      h.now = h.now.add(const Duration(days: 1));
      h.sync();
      expect(h.idleDaysOf('ext'), before);
    });

    test('שעון שתוקן אחורה ממשיך לספור מהתאריך החדש', () {
      h.useAppFor(5);
      final before = h.idleDaysOf('ext');
      h.now = h.now.subtract(const Duration(days: 400));
      h.sync();
      expect(h.idleDaysOf('ext'), before);
      h.useAppFor(3);
      expect(h.idleDaysOf('ext'), before + 3);
    });
  });

  group('הרחבה שלא הייתה זמינה', () {
    test('ימים שבהם הייתה מושבתת אינם נספרים והיא אינה מסומנת', () {
      h.useAppFor(20);
      h.plugins = [usagePlugin('ext', enabled: false)];
      h.useAppFor(40);
      expect(h.idleDaysOf('ext'), lessThanOrEqualTo(20));
      expect(h.unused, isEmpty);
      expect(h.due, isEmpty);
    });

    test('יום שבו הושבתה לחלק מהזמן אינו נספר', () {
      h.useAppFor(3);
      final before = h.idleDaysOf('ext');
      h.plugins = [usagePlugin('ext', enabled: false)];
      h.sync();
      h.plugins = [usagePlugin('ext')];
      h.sync();
      h.nextDay();
      h.sync();
      expect(h.idleDaysOf('ext'), before);
    });

    test('הפעלה מחדש פותחת תקופה חדשה ושומרת את השימוש האחרון', () {
      h.sync();
      h.tracker.recordUse('ext');
      h.useAppFor(40);
      expect(h.unused, ['ext']);
      h.tracker.restart('ext');
      expect(h.unused, isEmpty);
      expect(h.tracker.lastUsedOf('ext'), isNotNull);
    });

    test('הרחבה שחסומה במצב מנותק אינה נספרת בו', () {
      h.plugins = [
        usagePlugin(
          'ext',
          permissions: ['network.access'],
          networkAccess: true,
        ),
      ];
      expect(h.plugins.single.blockedInOfflineMode, isTrue);
      h.offline = true;
      h.useAppFor(40);
      expect(h.idleDaysOf('ext'), 0);
      expect(h.unused, isEmpty);
    });

    test('פתיחת דף של הרחבה מושבתת אינה שימוש', () {
      h.plugins = [usagePlugin('ext', enabled: false)];
      h.sync();
      h.tracker.recordUse('ext');
      expect(h.tracker.lastUsedOf('ext'), isNull);
    });
  });

  group('סיווג', () {
    test('תוסף פיתוח וכלי מובנה אינם נרשמים כלל', () {
      h.plugins = [
        usagePlugin('ext'),
        usagePlugin('dev', sourceType: 'development'),
        usagePlugin('localhost', sourceType: 'localhost_dev'),
      ];
      h.sync();
      for (final id in ['dev', 'localhost', 'gematria']) {
        h.tracker.recordUse(id);
        expect(h.tracker.lastUsedOf(id), isNull, reason: id);
      }
      h.useAppFor(60);
      expect(h.unused, ['ext']);
      expect(h.stored['plugins'], hasLength(1));
    });

    test('חברי קבוצה נספרים כל אחד לחוד', () {
      final group = PluginGroup(
        id: 'mixed',
        name: 'כתיבה',
        pluginIds: ['idle', 'used'],
      );
      h.plugins = [for (final id in group.pluginIds) usagePlugin(id)];
      h.useAppFor(30);
      h.tracker.recordUse('used');
      h.useAppFor(1);
      expect(h.due, ['idle']);
      expect(h.unused, ['idle']);
    });

    test('הרחבה שהוסרה והותקנה שוב מתחילה מחדש, גם אם הושתקה', () {
      h.useAppFor(40);
      h.tracker.mute(['ext']);
      final installed = h.plugins;
      h.plugins = [];
      h.sync();
      expect(h.stored['plugins'], isEmpty);
      h.plugins = installed;
      h.useAppFor(31);
      expect(h.due, ['ext']);
    });
  });

  group('הרחבות שאי אפשר לקבוע שאינן בשימוש', () {
    test('הרשאת רקע פעילה בלי תרומות מוצהרות', () {
      expect(
        isPluginUseMeasurable(usagePlugin('ext', runOnStartup: true)),
        isFalse,
      );
      expect(isPluginUseMeasurable(usagePlugin('ext')), isTrue);
    });

    test('תוכן שמוצג מעצמו: לוח שנה, התראות וספרים בספרייה', () {
      for (final permission in [
        'published_data.write',
        'notifications.system',
        'library.books.provide',
      ]) {
        final plugin = usagePlugin('ext', permissions: [permission]);
        expect(isPluginUseMeasurable(plugin), isFalse, reason: permission);
      }
    });

    test('אינן מסומנות ואינן בהודעה גם אחרי תקופה ארוכה', () {
      h.plugins = [usagePlugin('ext', runOnStartup: true)];
      h.useAppFor(90);
      expect(h.unused, isEmpty);
      expect(h.due, isEmpty);
    });

    test('החנות נחשבת נדרשת: קישורי התקנה נפתחים בה', () {
      h.plugins = [usagePlugin(PluginStoreLinkParser.storePluginId)];
      h.useAppFor(60);
      expect(h.unused, isEmpty);
    });

    test('בעל כפתור לשונית חדשה (+) נחשב נדרש', () {
      final registry = PluginNewTabPageRegistry.instance..register('ext');
      addTearDown(() => registry.remove('ext'));
      h.useAppFor(60);
      expect(h.unused, isEmpty);
      registry.remove('ext');
      expect(h.unused, ['ext']);
    });
  });

  group('דף מוצג', () {
    test('מעבר קצר בין כרטיסיות אינו שימוש; צפייה היא שימוש', () {
      h.sync();
      h.tracker.updateShownPages({'ext'});
      h.now = h.now.add(const Duration(seconds: 3));
      h.tracker.updateShownPages(const {});
      expect(h.tracker.lastUsedOf('ext'), isNull);

      h.tracker.updateShownPages({'ext'});
      h.now = h.now.add(PluginUsageTracker.viewDwell);
      h.tracker.updateShownPages(const {});
      expect(h.tracker.lastUsedOf('ext'), isNotNull);
    });

    test('דף שמוצג כל הזמן נספר בכל יום שימוש', () {
      h.sync();
      h.tracker.updateShownPages({'ext'});
      for (var day = 0; day < 40; day++) {
        h.now = h.now.add(const Duration(days: 1));
        h.sync();
      }
      expect(h.idleDaysOf('ext'), 0);
      expect(h.unused, isEmpty);
    });
  });

  group('שימוש לפני סנכרון המלאי', () {
    test('שימוש בתוסף שעוד לא סונכרן נזקף בסנכרון הראשון', () {
      final h = PluginUsageHarness();
      h.tracker.recordUse('ext');
      h.tracker.recordUse('builtin.calendar');
      h.sync();
      expect(h.tracker.lastUsedOf('ext'), DateTime(2026, 3));
      expect((h.stored['plugins'] as Map).keys, ['ext']);
      h.nextDay();
      h.sync();
      expect(h.idleDaysOf('ext'), 0);
    });

    test('שימוש אחרי הפעלה מחדש ולפני סנכרון מאפס את הספירה', () {
      final h = PluginUsageHarness()..useAppFor(31);
      h.restartApp();
      h.tracker.recordUse('ext');
      h.sync();
      expect(h.unused, isEmpty);
    });

    test('התקנה מחדש באותו מזהה מתחילה מחדש גם בלי סנכרון ביניהן', () {
      final h = PluginUsageHarness()..useAppFor(31);
      expect(h.unused, ['ext']);
      h.plugins = [usagePlugin('ext', installedAt: DateTime(2026, 4))];
      h.sync();
      expect(h.idleDaysOf('ext'), 0);
    });
  });

  group('בדיקה חוזרת לפני הסרה', () {
    test('שימוש או השבתה מאז ההצגה מבטלים את הזכאות', () {
      final h = PluginUsageHarness(
        plugins: [usagePlugin('a'), usagePlugin('b')],
      )..useAppFor(31);
      final [a, b] = h.plugins;
      expect(h.tracker.isStillUnused(a), isTrue);
      h.tracker.recordUse('a');
      expect(h.tracker.isStillUnused(a), isFalse);
      h.tracker.updateShownPages({'b'});
      expect(h.tracker.isStillUnused(b), isTrue);
      h.now = h.now.add(PluginUsageTracker.viewDwell);
      expect(h.tracker.isStillUnused(b), isFalse);
    });
  });

  group('מועד ההודעה', () {
    test('אחרי הצגה, ההודעה הבאה רק אחרי 30 ימי שימוש נוספים', () {
      h.useAppFor(31);
      h.tracker.noticeShown();
      expect(h.due, isEmpty);
      h.restartApp();
      h.useAppFor(29);
      expect(h.due, isEmpty);
      expect(h.unused, ['ext'], reason: 'הסימון בניהול אינו תלוי בהודעה');
      h.useAppFor(1);
      expect(h.due, ['ext']);
    });

    test('השתקה חלה על ההרחבות שהוצגו בלבד', () {
      h.useAppFor(31);
      h.tracker
        ..noticeShown()
        ..mute(['ext']);
      h.plugins = [...h.plugins, usagePlugin('other')];
      h.useAppFor(40);
      expect(h.unused, ['ext', 'other']);
      expect(h.due, ['other']);
      // ההשתקה נשארת גם אחרי שימוש, עדכון גרסה והפעלה מחדש.
      h.tracker.recordUse('ext');
      h.plugins = [usagePlugin('ext', version: '2.0.0'), usagePlugin('other')];
      h.restartApp();
      h.useAppFor(40);
      expect(h.due, ['other']);
    });
  });

  group('שמירה', () {
    test('הספירה והשימוש האחרון נשמרים אחרי הפעלה מחדש ועדכון גרסה', () {
      h.sync();
      h.tracker.recordUse('ext');
      final used = h.tracker.lastUsedOf('ext');
      h.useAppFor(20);
      h.restartApp();
      h.plugins = [usagePlugin('ext', version: '2.0.0')];
      expect(h.tracker.lastUsedOf('ext'), used);
      h.useAppFor(11);
      expect(h.unused, ['ext']);
    });

    test('ימים שבהם אוצריא נסגרה ונפתחה מצטברים', () {
      for (var day = 0; day < 31; day++) {
        h
          ..restartApp()
          ..nextDay()
          ..sync();
      }
      expect(h.unused, ['ext']);
    });

    test('נתונים פגומים או מגרסה אחרת נקראים כריקים', () {
      for (final raw in [
        'x',
        '[]',
        '{"v":9,"days":99}',
        '{"v":1,"day":"x","days":"3","plugins":{"ext":5}}',
      ]) {
        h
          ..raw = raw
          ..restartApp()
          ..sync();
        expect(h.idleDaysOf('ext'), 0, reason: raw);
        expect(h.unused, isEmpty, reason: raw);
      }
    });

    test('הגדרות שעדיין לא נטענו: אין שמירה, והנתונים נטענים אחר כך', () {
      h.useAppFor(31);
      h
        ..ready = false
        ..restartApp();
      final before = h.raw;
      h.tracker.recordUse('ext');
      h.sync();
      expect(h.raw, before);
      h
        ..ready = true
        ..sync();
      expect(h.unused, ['ext']);
    });

    test('סנכרון בלי שינוי אינו כותב שוב', () {
      h.sync();
      final writes = h.writes;
      h
        ..sync()
        ..sync();
      h.tracker.recordUse('ext');
      h.tracker.recordUse('ext');
      expect(h.writes, writes + 1);
    });

    test('נשמרים רק ימים ומזהים, בלי שעות ובלי שמות', () {
      h.sync();
      h.tracker.recordUse('ext');
      expect(jsonDecode(h.raw!), {
        'v': 1,
        'day': '2026-03-01',
        'days': 1,
        'nextNotice': 0,
        'plugins': {
          'ext': {'idle': 0, 'used': '2026-03-01', 'available': true},
        },
      });
    });
  });

  test('שינוי מודיע למאזינים אחרי ה-build ולא בתוכו', () async {
    h.sync();
    var notified = 0;
    final sub = h.tracker.changes.listen((_) => notified++);
    addTearDown(sub.cancel);
    h.tracker.recordUse('ext');
    expect(notified, 0);
    await pumpEventQueue();
    expect(notified, greaterThan(0));
  });

  test('InstalledPlugin מכל סוג הרחבה נשאר בסדר שהתקבל', () {
    h.plugins = [usagePlugin('b'), usagePlugin('a')];
    h.useAppFor(31);
    expect(h.due, ['b', 'a']);
    expect(h.plugins, isA<List<InstalledPlugin>>());
  });
}
