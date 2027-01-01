import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_recording.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/stored_shortcuts.dart';

/// פעולה בלי ברירת מחדל, ופעולה עם Ctrl+H.
const _commentators = 'key-shortcut-open-commentators-tab';
const _history = 'key-shortcut-open-history';

/// אירוע מקש אות בפריסה עברית כפי ש-Flutter מדווח ב-Windows: `physicalKey`
/// תקין ו-`logicalKey` הוא התו העברי.
KeyDownEvent _hebrewLetter(PhysicalKeyboardKey physicalKey, int hebrewKeyId) =>
    KeyDownEvent(
      physicalKey: physicalKey,
      logicalKey: LogicalKeyboardKey(hebrewKeyId),
      timeStamp: Duration.zero,
    );

KeyDownEvent _down(LogicalKeyboardKey key, PhysicalKeyboardKey physical) =>
    KeyDownEvent(
      physicalKey: physical,
      logicalKey: key,
      timeStamp: Duration.zero,
    );

final _ctrl = _down(
  LogicalKeyboardKey.controlLeft,
  PhysicalKeyboardKey.controlLeft,
);
final _shift = _down(
  LogicalKeyboardKey.shiftLeft,
  PhysicalKeyboardKey.shiftLeft,
);
final _altLeft = _down(LogicalKeyboardKey.altLeft, PhysicalKeyboardKey.altLeft);
final _arrowUp = _down(LogicalKeyboardKey.arrowUp, PhysicalKeyboardKey.arrowUp);

class _WindowController extends Fake implements AppWindowController {}

class _WindowGeometry extends Fake implements AppWindowGeometry {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // הטסטים שולחים Control פיזי; ב-macOS `ctrl` מתורגם ל-Meta ולכן הפלטפורמה
  // מקובעת כדי שהערך הקנוני יהיה זהה בכל סביבת ריצה.
  setUp(() async {
    ShortcutHelper.isMacForTesting = false;
    ShortcutHelper.isWindowsForTesting = false;
    FocusRepository().resetForTesting();
    await Settings.init(cacheProvider: MemorySettingsCache());
    DynamicShortcutRegistry.instance.loadFromJson('[]');
  });
  tearDown(() {
    ShortcutHelper.isMacForTesting = null;
    ShortcutHelper.isWindowsForTesting = null;
    FocusRepository().resetForTesting();
  });

  /// מתחיל הקלטה בתוך שורה, ומחזיר את ה-Future של הבחירה.
  Future<Future<ShortcutChoice?>> openRecorder(
    WidgetTester tester, {
    String settingKey = _commentators,
    String current = '',
    String? candidate,
    SettingsLanguage language = SettingsLanguage.hebrew,
    Future<bool> Function(ShortcutChoice choice)? onChosen,
    ValueChanged<bool>? onClosed,
    AppWindowKeys? window,
  }) async {
    final done = Completer<ShortcutChoice?>();
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        builder: (_, child) => AppWindowScope(
          controller: _WindowController(),
          geometry: _WindowGeometry(),
          keys: window,
          child: Directionality(
            textDirection: language.textDirection,
            child: SettingsTextScope(language: language, child: child!),
          ),
        ),
        home: _Host(
          settingKey: settingKey,
          current: current,
          candidate: candidate,
          onDone: done.complete,
          onChosen: onChosen,
          onClosed: onClosed,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return done.future;
  }

  /// מזריק אירועים גולמיים למצב החומרה ול-Focus של ההקלטה — הדרך היחידה
  /// לדמות logicalKey לא-לטיני, שסימולטור המקלדת של Flutter אינו מכיר.
  Future<void> sendRaw(WidgetTester tester, List<KeyDownEvent> events) async {
    final keyboard = HardwareKeyboard.instance;
    final area = tester
        .widgetList<Focus>(
          find.descendant(
            of: find.byType(ShortcutRecorder),
            matching: find.byType(Focus),
          ),
        )
        .firstWhere((focus) => focus.onKeyEvent != null);
    for (final event in events) {
      keyboard.handleKeyEvent(event);
      area.onKeyEvent!(area.focusNode!, event);
    }
    for (final event in events.reversed) {
      keyboard.handleKeyEvent(
        KeyUpEvent(
          physicalKey: event.physicalKey,
          logicalKey: event.logicalKey,
          timeStamp: Duration.zero,
        ),
      );
    }
    await tester.pumpAndSettle();
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    List<LogicalKeyboardKey> modifiers = const [],
  ]) async {
    for (final modifier in modifiers) {
      await tester.sendKeyDownEvent(modifier);
    }
    await tester.sendKeyEvent(key);
    for (final modifier in modifiers.reversed) {
      await tester.sendKeyUpEvent(modifier);
    }
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
  }

  Future<String> chosen(Future<ShortcutChoice?> result) async =>
      ((await result)! as ShortcutChosen).combo;

  void expectOpen() => expect(find.byType(ShortcutRecorder), findsOneWidget);
  void expectClosed() => expect(find.byType(ShortcutRecorder), findsNothing);

  /// מה שכתוב בתיבה, בלי ההבדל בין סוגי הרווחים.
  String boxText(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: find.byType(FittedBox),
          matching: find.byType(Text),
        ),
      )
      .data!
      .replaceAll('\u00A0', ' ');

  String bannerText(WidgetTester tester) =>
      tester.widget<AppInfoBanner>(find.byType(AppInfoBanner)).message;

  group('הקלטה בפריסת מקלדת עברית', () {
    testWidgets('Ctrl+Shift+J בפריסה עברית נשמר כ-ctrl+shift+j', (
      tester,
    ) async {
      final event = _hebrewLetter(PhysicalKeyboardKey.keyJ, 0x2000000d7);
      final result = await openRecorder(tester);
      await sendRaw(tester, [_ctrl, _shift, event]);

      final shortcut = await chosen(result);
      expect(shortcut, 'ctrl+shift+j');
      expect(
        ShortcutHelper.matchesShortcut(
          event,
          shortcut,
          isControlPressed: true,
          isShiftPressed: true,
        ),
        isTrue,
      );
    });

    testWidgets('התצוגה מציגה את האות הלטינית ולא את התו העברי', (
      tester,
    ) async {
      await openRecorder(tester);
      // Ctrl+K תפוס, ולכן ההקלטה נשארת פתוחה ומציג את הצירוף.
      await sendRaw(tester, [
        _ctrl,
        _hebrewLetter(PhysicalKeyboardKey.keyK, 0x2000000dc),
      ]);
      expect(find.text(shortcutLabel('ctrl+k')), findsOneWidget);
      expect(find.textContaining('ל +'), findsNothing);
    });

    testWidgets('Alt + אות עברית נשמר כ-alt+<אות לטינית>', (tester) async {
      final result = await openRecorder(tester);
      await sendRaw(tester, [
        _altLeft,
        _hebrewLetter(PhysicalKeyboardKey.keyQ, 0x2000000e9),
      ]);
      expect(await chosen(result), 'alt+q');
    });

    testWidgets('AltGraph מובחן נשמר כ-alt', (tester) async {
      final result = await openRecorder(tester);
      await sendRaw(tester, [
        _down(LogicalKeyboardKey.altGraph, PhysicalKeyboardKey.altRight),
        _hebrewLetter(PhysicalKeyboardKey.keyQ, 0x2000000e9),
      ]);
      expect(await chosen(result), 'alt+q');
    });

    testWidgets('AltGr של Windows אינו שומר Control סינתטי', (tester) async {
      ShortcutHelper.isWindowsForTesting = true;
      final result = await openRecorder(tester);
      await sendRaw(tester, [
        _ctrl,
        _down(LogicalKeyboardKey.altRight, PhysicalKeyboardKey.altRight),
        _hebrewLetter(PhysicalKeyboardKey.keyQ, 0x2000000e9),
      ]);
      expect(await chosen(result), 'alt+q');
    });

    testWidgets('Ctrl+Alt שמאלי נשמר במפורש כ-ctrl+alt', (tester) async {
      ShortcutHelper.isWindowsForTesting = true;
      final result = await openRecorder(tester);
      await sendRaw(tester, [_ctrl, _altLeft, _arrowUp]);
      expect(await chosen(result), 'ctrl+alt+arrowup');
    });
  });

  group('הקלטה בפריסה לטינית', () {
    testWidgets('צירוף פנוי נבחר מיד, בלי כפתור', (tester) async {
      final result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.keyJ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expectClosed();
      expect(await chosen(result), 'ctrl+j');
    });

    testWidgets('F8, Ctrl+נקודה ומקש numpad', (tester) async {
      var result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.f8);
      expect(await chosen(result), 'f8');

      result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.period, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(await chosen(result), 'ctrl+period');

      result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.numpadMultiply, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(await chosen(result), 'ctrl+numpadmultiply');
    });

    testWidgets('מקשי הצירוף מוצגים בזמן אמת, ונעלמים כשמשחררים אותם', (
      tester,
    ) async {
      await openRecorder(tester);
      expect(boxText(tester), 'הקש קיצור');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(boxText(tester), startsWith('CTRL + SHIFT + '));

      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(boxText(tester), startsWith('CTRL + '));
      expect(boxText(tester), isNot(contains('SHIFT')));

      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(boxText(tester), 'הקש קיצור');
    });

    testWidgets('מקש שמוחזק אינו נספר', (tester) async {
      await openRecorder(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expectOpen();
      expect(boxText(tester), startsWith('CTRL + '));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });
  });

  group('עזרה והצעות', () {
    testWidgets('לפעולה בלי קיצור: איך מקישים, ושלושה צירופים לבחירה בעכבר', (
      tester,
    ) async {
      final result = await openRecorder(tester);
      expect(find.text('החזק Ctrl, ובלי לעזוב הקש אות'), findsOneWidget);
      final offered = tester
          .widgetList<ActionButton>(find.byType(ActionButton))
          .map((button) => button.text)
          .where((text) => text.startsWith('\u2066CTRL'))
          .toList();
      expect(offered, hasLength(3));
      await tapVisible(tester, find.text(offered.first));
      await tester.pumpAndSettle();
      expect(suggestedShortcut(await chosen(result)), offered.first);
    });

    testWidgets('ברירת המחדל אינה מוצעת שוב, ו-Tab עובר לפי הסדר שעל המסך', (
      tester,
    ) async {
      await openRecorder(tester, settingKey: _history);
      expect(find.textContaining('ברירת המחדל ('), findsOneWidget);
      expect(find.text(suggestedShortcut('ctrl+h')), findsNothing);

      final visited = <double>[];
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final button = FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<ActionButton>();
        if (button == null || !button.text.startsWith('\u2066')) continue;
        visited.add(tester.getCenter(find.text(button.text)).dx);
      }
      expect(visited, hasLength(3));
      expect(
        visited,
        [...visited]..sort((a, b) => b.compareTo(a)),
        reason: 'מימין לשמאל, כמו שקוראים',
      );
    });

    testWidgets('לפעולה עם קיצור אין הצעות בפתיחה, והעזרה נשארת', (
      tester,
    ) async {
      await openRecorder(tester, settingKey: _history, current: 'ctrl+h');
      expect(find.text('צירופים פנויים:'), findsNothing);
      expect(find.text('החזק Ctrl, ובלי לעזוב הקש אות'), findsOneWidget);
    });

    testWidgets('במק העזרה מדברת על ⌘', (tester) async {
      ShortcutHelper.isMacForTesting = true;
      await openRecorder(tester);
      expect(find.text('החזק ⌘, ובלי לעזוב הקש אות'), findsOneWidget);
    });

    testWidgets('צירוף אינו נשבר באמצע משפט', (tester) async {
      await openRecorder(tester, candidate: 'ctrl+shift+f');
      expect(bannerText(tester), contains(isolatedShortcut('ctrl+shift+f')));
      expect(isolatedShortcut('ctrl+shift+f'), isNot(contains(' ')));
    });
  });

  group('צירוף תפוס', () {
    testWidgets('מציג מי משתמש בו, ו"העבר לכאן" מחזיר ממי לקחת', (
      tester,
    ) async {
      final result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.keyK, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expectOpen();
      expect(bannerText(tester), contains('"החלף שולחן עבודה"'));
      expect(bannerText(tester), contains('לא יישאר קיצור'));

      await tester.tap(find.text('העבר לכאן'));
      await tester.pumpAndSettle();
      final choice = (await result)! as ShortcutChosen;
      expect(choice.combo, 'ctrl+k');
      expect(choice.takenFrom, ['key-shortcut-switch-workspace']);
    });

    testWidgets('הבאנר הוא live region', (tester) async {
      final semantics = tester.ensureSemantics();
      await openRecorder(tester, candidate: 'ctrl+k');
      expect(
        tester.getSemantics(find.byType(AppInfoBanner)),
        isSemantics(isLiveRegion: true),
      );
      semantics.dispose();
    });

    testWidgets('הצעה פנויה נבחרת בלחיצה, ואפשר גם להקיש צירוף אחר', (
      tester,
    ) async {
      var result = await openRecorder(tester, candidate: 'ctrl+k');
      await tapVisible(tester, find.text(suggestedShortcut('alt+k')));
      await tester.pumpAndSettle();
      expect(await chosen(result), 'alt+k');

      result = await openRecorder(tester, candidate: 'ctrl+k');
      await press(tester, LogicalKeyboardKey.keyJ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(await chosen(result), 'ctrl+j');
    });

    testWidgets('Enter מאשר את ההעברה, אבל לא Enter שמוחזק מהפתיחה', (
      tester,
    ) async {
      final result = await openRecorder(tester, candidate: 'ctrl+k');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(await chosen(result), 'ctrl+k');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);

      await openRecorder(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.keyK, [
        LogicalKeyboardKey.controlLeft,
      ]);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expectOpen();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    });

    testWidgets('קיצור קבוע: שגיאה בלי העברה', (tester) async {
      await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.tab, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expectOpen();
      expect(
        tester.widget<AppInfoBanner>(find.byType(AppInfoBanner)).tone,
        AppInfoBannerTone.error,
      );
      expect(bannerText(tester), contains('"הכרטיסייה הבאה"'));
      expect(find.text('העבר לכאן'), findsNothing);
      expect(find.text('שמור בכל זאת'), findsNothing);
    });

    testWidgets('Ctrl+ספרה: אפשר לשמור אחרי אישור', (tester) async {
      final result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.digit3, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expectOpen();
      expect(bannerText(tester), contains('"מעבר לכרטיסייה לפי מיקומה"'));
      await tester.tap(find.text('שמור בכל זאת'));
      await tester.pumpAndSettle();
      expect(await chosen(result), 'ctrl+3');
    });
  });

  group('צירוף מסוכן', () {
    const typing =
        'החזק Ctrl, ובלי לעזוב הקש אות. '
        'מקש לבד לא פועל בזמן הקלדה, וקל להקיש אותו בטעות.';

    testWidgets('מקש בודד נשמר רק אחרי "שמור בכל זאת"', (tester) async {
      final result = await openRecorder(tester);
      await sendRaw(tester, [
        _hebrewLetter(PhysicalKeyboardKey.keyT, 0x2000000d0),
      ]);
      expectOpen();
      expect(bannerText(tester), typing);
      await tester.tap(find.text('שמור בכל זאת'));
      await tester.pumpAndSettle();
      expect(await chosen(result), 't');
    });

    testWidgets('רווח אחרי אות שהוקשה מתוך הרגל אינו מאשר אותה', (
      tester,
    ) async {
      await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.keyT);
      await press(tester, LogicalKeyboardKey.space);
      expectOpen();
      expect(find.text('SPACE'), findsOneWidget);
    });

    testWidgets('האזהרה על הקלדה אינה מוצגת ל-F-key, ומוצגת ל-Shift+אות', (
      tester,
    ) async {
      await openRecorder(tester);
      // F3 תפוס, ולכן ההקלטה נשארת פתוחה — בלי האזהרה.
      await press(tester, LogicalKeyboardKey.f3);
      expect(bannerText(tester), isNot(contains(typing)));
      await press(tester, LogicalKeyboardKey.keyT, [
        LogicalKeyboardKey.shiftLeft,
      ]);
      expect(bannerText(tester), typing);
    });

    testWidgets('Ctrl+C דורש אישור', (tester) async {
      final result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.keyC, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expectOpen();
      expect(bannerText(tester), contains('לעריכת טקסט'));
      await tester.tap(find.text('שמור בכל זאת'));
      await tester.pumpAndSettle();
      expect(await chosen(result), 'ctrl+c');
    });

    testWidgets('ברירת המחדל של הפעולה נבחרת בלי אזהרה', (tester) async {
      final result = await openRecorder(
        tester,
        settingKey: ShortcutValidator.nextSegmentReaderKey,
        current: 'ctrl+j',
      );
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(await chosen(result), 'arrowleft');
    });

    testWidgets('האזהרה מוצגת בשפת ההגדרות', (tester) async {
      await openRecorder(tester, language: SettingsLanguage.english);
      await press(tester, LogicalKeyboardKey.keyT);
      expect(
        bannerText(tester),
        'Hold Ctrl, and while holding it press a letter. '
        'A key on its own does not work while typing, '
        'and is easy to press by mistake.',
      );
    });
  });

  group('כפתורים ומקלדת', () {
    testWidgets('קורא מסך שומע לאיזו פעולה מקליטים', (tester) async {
      final semantics = tester.ensureSemantics();
      await openRecorder(tester, settingKey: _history, current: 'ctrl+j');
      expect(
        find.semantics.byLabel(RegExp('הצירוף החדש ל"שם הפעולה"')),
        findsOne,
      );
      semantics.dispose();
    });

    testWidgets('מעבר פוקוס אל מחוץ לשורה מבטל', (tester) async {
      final result = await openRecorder(tester, candidate: 'ctrl+k');
      await tester.showKeyboard(find.byType(TextField));
      await tester.pumpAndSettle();
      expectClosed();
      expect(await result, isNull);
    });

    testWidgets('חלון שאיבד את הפוקוס וחזר ממשיך להקליט', (tester) async {
      final result = await openRecorder(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!;
      FocusManager.instance.rootScope.requestScopeFocus();
      await tester.pumpAndSettle();
      expectOpen();
      expect(boxText(tester), 'הקש קיצור');
      focused.requestFocus();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.keyJ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(await chosen(result), 'ctrl+j');
    });

    testWidgets('פוקוס שיצא מהתוכנה וחזר לחלון אחר סוגר את ההקלטה', (
      tester,
    ) async {
      final result = await openRecorder(tester);
      FocusManager.instance.rootScope.requestScopeFocus();
      await tester.pumpAndSettle();
      expectOpen();
      await tester.showKeyboard(find.byType(TextField));
      await tester.pumpAndSettle();
      expectClosed();
      expect(ShortcutRecording.isActive, isFalse);
      expect(await result, isNull);
    });

    testWidgets('בחלון שאינו פעיל אינו מבקש פוקוס, ובפעיל כן', (tester) async {
      final other = AppWindowKeys(id: const AppWindowId('other'));
      addTearDown(AppWindowKeys.resetForTest);
      for (final isActive in [false, true]) {
        final window = AppWindowKeys(id: const AppWindowId('recorder'));
        AppWindowKeys.activate(isActive ? window : other);
        await openRecorder(tester, window: window);
        expect(
          FocusManager.instance.primaryFocus!.debugLabel,
          isActive ? 'shortcut_recorder_box' : isNot(contains('recorder')),
        );
      }
    });

    testWidgets('שחזור פוקוס (שינוי גודל חלון) חוזר לכפתור האישור', (
      tester,
    ) async {
      await openRecorder(tester, candidate: 'ctrl+k');
      String? focused() => FocusManager.instance.primaryFocus!.debugLabel;
      expect(focused(), 'shortcut_recorder_confirm');
      FocusManager.instance.rootScope.requestScopeFocus();
      await tester.pump();
      FocusRepository().restoreNowForTesting();
      await tester.pumpAndSettle();
      expect(focused(), 'shortcut_recorder_confirm');
    });

    group('עד שהשמירה מסתיימת', () {
      testWidgets('נשאר פתוח עם הצירוף, ולא מקליט עוד', (tester) async {
        final saving = Completer<bool>();
        final choices = <ShortcutChoice>[];
        final result = await openRecorder(
          tester,
          onChosen: (choice) {
            choices.add(choice);
            return saving.future;
          },
        );
        await press(tester, LogicalKeyboardKey.keyJ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        expectOpen();
        expect(boxText(tester), 'CTRL + J');
        await press(tester, LogicalKeyboardKey.keyQ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        expect(choices, hasLength(1));

        saving.complete(true);
        await tester.pumpAndSettle();
        expectClosed();
        expect(await chosen(result), 'ctrl+j');
      });

      testWidgets('הצירוף נתפס בינתיים: שואל עליו באותו מקום', (tester) async {
        var saves = 0;
        final result = await openRecorder(
          tester,
          onChosen: (_) async {
            if (saves++ > 0) return true;
            await storeShortcut(_history, 'ctrl+j');
            return false;
          },
        );
        await press(tester, LogicalKeyboardKey.keyJ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        expectOpen();
        expect(bannerText(tester), contains('היסטוריה'));
        await tester.tap(find.text('העבר לכאן'));
        await tester.pumpAndSettle();
        final choice = (await result)! as ShortcutChosen;
        expect(choice.takenFrom, [_history]);
      });

      testWidgets('מי שעבר בינתיים למקום אחר נשאר שם, בשמירה ובדחייה', (
        tester,
      ) async {
        for (final saved in [true, false]) {
          final saving = Completer<bool>();
          bool? focusReturned;
          await openRecorder(
            tester,
            onChosen: (_) => saving.future,
            onClosed: (returns) => focusReturned = returns,
          );
          await press(tester, LogicalKeyboardKey.keyJ, [
            LogicalKeyboardKey.controlLeft,
          ]);
          await tester.showKeyboard(find.byType(TextField));
          await tester.pumpAndSettle();
          expectClosed();
          final elsewhere = FocusManager.instance.primaryFocus;

          saving.complete(saved);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(focusReturned, isFalse);
          expect(FocusManager.instance.primaryFocus, elsewhere);
        }
      });

      testWidgets('התוכנה ברקע: שמירה שהצליחה אינה מבקשת פוקוס', (
        tester,
      ) async {
        final saving = Completer<bool>();
        bool? focusReturned;
        await openRecorder(
          tester,
          onChosen: (_) => saving.future,
          onClosed: (returns) => focusReturned = returns,
        );
        await press(tester, LogicalKeyboardKey.keyJ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        FocusManager.instance.rootScope.requestScopeFocus();
        await tester.pumpAndSettle();
        expectOpen();
        saving.complete(true);
        await tester.pumpAndSettle();
        expectClosed();
        expect(focusReturned, isFalse);
      });

      testWidgets('התוכנה ברקע: השאלה מוצגת בלי לבקש פוקוס', (tester) async {
        final saving = Completer<bool>();
        await openRecorder(tester, onChosen: (_) => saving.future);
        await press(tester, LogicalKeyboardKey.keyJ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        FocusManager.instance.rootScope.requestScopeFocus();
        await tester.pumpAndSettle();
        await storeShortcut(_history, 'ctrl+j');
        saving.complete(false);
        await tester.pumpAndSettle();
        expect(bannerText(tester), contains('היסטוריה'));
        expect(
          FocusManager.instance.primaryFocus,
          FocusManager.instance.rootScope,
        );
      });
    });

    testWidgets('"ללא קיצור" ו"ברירת המחדל" רק כשהם רלוונטיים', (
      tester,
    ) async {
      final clear = find.text('ללא קיצור');
      final reset = find.textContaining('ברירת המחדל (');

      await openRecorder(tester);
      expect(clear, findsNothing);
      expect(reset, findsNothing);

      await openRecorder(tester, settingKey: _history, current: 'ctrl+h');
      expect(clear, findsOneWidget);
      expect(reset, findsNothing);

      await openRecorder(tester, settingKey: _history, current: 'ctrl+j');
      expect(clear, findsOneWidget);
      expect(reset, findsOneWidget);

      final result = await openRecorder(tester, settingKey: _history);
      expect(clear, findsNothing);
      await tapVisible(tester, reset);
      await tester.pumpAndSettle();
      expect(await chosen(result), 'ctrl+h');
    });

    testWidgets('"ללא קיצור" מחזיר הסרה', (tester) async {
      final result = await openRecorder(
        tester,
        settingKey: _history,
        current: 'ctrl+h',
      );
      await tapVisible(tester, find.text('ללא קיצור'));
      await tester.pumpAndSettle();
      expect(await result, isA<ShortcutCleared>());
    });

    testWidgets('ברירת מחדל תפוסה עוברת דרך שאלת ההתנגשות', (tester) async {
      await Settings.setValue<String>(
        'key-shortcut-switch-workspace',
        'ctrl+h',
      );
      await openRecorder(tester, settingKey: _history, current: 'ctrl+j');
      await tapVisible(tester, find.textContaining('ברירת המחדל ('));
      await tester.pumpAndSettle();
      expectOpen();
      expect(find.text('העבר לכאן'), findsOneWidget);
    });

    testWidgets('Esc, ביטול ולחיצה בחוץ אינם מחזירים כלום', (tester) async {
      var result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.escape);
      expectClosed();
      expect(await result, isNull);

      result = await openRecorder(tester, candidate: 'ctrl+k');
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(await result, isNull);

      result = await openRecorder(tester);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(await result, isNull);
    });

    testWidgets('Esc סוגר בפעם הראשונה גם כשהעכבר נח על הצעה', (tester) async {
      final result = await openRecorder(tester, candidate: 'ctrl+k');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await tester.ensureVisible(find.text(suggestedShortcut('alt+k')));
      await tester.pumpAndSettle();
      await mouse.moveTo(
        tester.getCenter(find.text(suggestedShortcut('alt+k'))),
      );
      await tester.pump(const Duration(seconds: 2));
      await press(tester, LogicalKeyboardKey.escape);
      expectClosed();
      expect(await result, isNull);
    });

    testWidgets('Tab ו-Enter מגיעים לכפתורים, ו-Enter על התיבה לא עושה כלום', (
      tester,
    ) async {
      final result = await openRecorder(
        tester,
        settingKey: _history,
        current: 'ctrl+h',
      );
      await press(tester, LogicalKeyboardKey.enter);
      expectOpen();
      expect(find.byType(AppInfoBanner), findsNothing);

      // סדר הקריאה: התיבה, "ללא קיצור", "ביטול".
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      expect(await result, isA<ShortcutCleared>());
    });

    testWidgets('גם כשהפוקוס על כפתור, צירוף שמוקש נקלט', (tester) async {
      final result = await openRecorder(tester);
      await press(tester, LogicalKeyboardKey.tab);
      expect(
        FocusManager.instance.primaryFocus!.debugLabel,
        isNot('shortcut_recorder_box'),
      );
      await press(tester, LogicalKeyboardKey.keyJ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(await chosen(result), 'ctrl+j');
    });

    testWidgets('אותו צירוף שכבר מוגדר סוגר בלי שאלה', (tester) async {
      final result = await openRecorder(
        tester,
        settingKey: _history,
        current: 'f11',
      );
      await press(tester, LogicalKeyboardKey.f11);
      expect(await chosen(result), 'f11');
    });

    testWidgets('מסמן שמקליטים כל עוד ההקלטה פתוחה', (tester) async {
      expect(ShortcutRecording.isActive, isFalse);
      await openRecorder(tester);
      expect(ShortcutRecording.isActive, isTrue);
      await press(tester, LogicalKeyboardKey.escape);
      expect(ShortcutRecording.isActive, isFalse);
    });

    testWidgets('מי שמאזין להקלטה מעל העץ (תפריט המק) אינו נבנה באמצע בנייה', (
      tester,
    ) async {
      final seen = <bool>[];
      await tester.pumpWidget(
        ValueListenableBuilder<bool>(
          valueListenable: ShortcutRecording.listenable,
          builder: (context, recording, child) {
            seen.add(recording);
            return child!;
          },
          child: MaterialApp(
            home: _Host(
              settingKey: _commentators,
              current: '',
              candidate: null,
              onDone: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(ShortcutRecording.isActive, isTrue);
      expect(seen.last, isTrue);
      await press(tester, LogicalKeyboardKey.escape);
      expect(tester.takeException(), isNull);
      expect(seen.last, isFalse);
    });

    testWidgets('הכפתורים הם רכיבי הקטלוג', (tester) async {
      await openRecorder(tester, candidate: 'ctrl+k');
      expect(find.widgetWithText(ActionButton, 'ביטול'), findsOneWidget);
      expect(find.widgetWithText(ActionButton, 'העבר לכאן'), findsOneWidget);
    });
  });
}

/// שורה שמקליטה, ונעלמת כשההקלטה מסתיימת. מעליה שדה, כיעד לפוקוס אחר.
class _Host extends StatefulWidget {
  const _Host({
    required this.settingKey,
    required this.current,
    required this.candidate,
    required this.onDone,
    this.onChosen,
    this.onClosed,
  });

  final String settingKey;
  final String current;
  final String? candidate;
  final ValueChanged<ShortcutChoice?> onDone;
  final Future<bool> Function(ShortcutChoice choice)? onChosen;
  final ValueChanged<bool>? onClosed;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool _isRecording = true;

  ShortcutChoice? _chosen;

  Future<bool> _choose(ShortcutChoice choice) async {
    final saved = await (widget.onChosen?.call(choice) ?? Future.value(true));
    if (saved) _chosen = choice;
    return saved;
  }

  void _close({required bool focusReturns}) {
    setState(() => _isRecording = false);
    widget.onClosed?.call(focusReturns);
    widget.onDone(_chosen);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        const Padding(
          padding: EdgeInsets.all(AppTokens.spaceLG),
          child: TextField(),
        ),
        if (_isRecording)
          ShortcutRecorder(
            settingKey: widget.settingKey,
            actionName: 'שם הפעולה',
            currentShortcut: widget.current,
            candidate: widget.candidate,
            onChosen: _choose,
            onDone: () => _close(focusReturns: true),
            onLeave: () => _close(focusReturns: false),
            builder: (_, keyBox, details) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [keyBox, details],
            ),
          ),
      ],
    ),
  );
}
