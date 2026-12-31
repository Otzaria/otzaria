import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/shortcuts/key_map.dart';

typedef _PressedModifiers = ({
  bool control,
  bool shift,
  bool alt,
  bool altGr,
  bool effectiveAlt,
  bool meta,
});

/// פונקציות עזר לטיפול בקיצורי מקשים.
///
/// מסתמך על [KeyMap] כמקור-האמת היחיד למיפוי שמות מקשים ← [LogicalKeyboardKey].
/// לכל הוספה/שינוי של מקש יש לעדכן רק את [KeyMap].
///
/// **התאמה ל-macOS:** הקיצורים נשמרים בפורמט קנוני (`ctrl+X`) על כל
/// הפלטפורמות, אבל ב-Mac ה-token `ctrl` מתורגם ל-Command (Meta) הן בבדיקה
/// (`matchesShortcut`) והן בתצוגה (`formatShortcutForDisplay`), בהתאם
/// למוסכמת מקלדת Mac. כך ההגדרות נשארות עקביות בין מערכות הפעלה.
class ShortcutHelper {
  ShortcutHelper._();

  /// בודק אם הפוקוס הנוכחי נמצא על שדה טקסט או עורך Quill.
  static bool get isEditingText {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    if (context is StatefulElement && context.state is TextInputClient) {
      return true;
    }
    var found = false;
    context.visitAncestorElements((element) {
      found = element is StatefulElement && element.state is TextInputClient;
      return !found;
    });
    return found;
  }

  /// משאיר תווים ומקשי עריכה לשדה. [preserveModifiedText] כולל תווים
  /// מ-AltGr או Option ומקשי עריכה שמטופלים ב-Cocoa.
  static bool shouldIgnoreWhileEditing(
    KeyEvent event, {
    bool preserveModifiedText = false,
  }) => _shouldIgnoreWhileEditing(
    event,
    _resolveModifiers(),
    preserveModifiedText: preserveModifiedText,
  );

  static bool _shouldIgnoreWhileEditing(
    KeyEvent event,
    _PressedModifiers modifiers, {
    bool preserveModifiedText = false,
  }) {
    final isUnmodified =
        !modifiers.control && !modifiers.effectiveAlt && !modifiers.meta;
    final isModifiedText =
        event.character != null &&
        !modifiers.meta &&
        (modifiers.altGr ||
            preserveModifiedText &&
                modifiers.effectiveAlt &&
                (_altTypesText || _treatRightAltAsAltGr && modifiers.control));
    return (isModifiedText ||
            (preserveModifiedText &&
                _isMacControlEditingEvent(event, modifiers)) ||
            (isUnmodified && !_isEditingException(event.logicalKey))) &&
        isEditingText;
  }

  /// Option ב-Mac ו-Alt באנדרואיד מקלידים. ב-Windows וב-Linux האירוע של Alt+אות
  /// נושא תו, אבל השדה לא מקליד אותו. Ctrl+Alt השמאליים ב-Windows הם AltGr.
  static bool get _altTypesText =>
      _treatCtrlAsMeta || (!kIsWeb && Platform.isAndroid);

  static bool _isEditingException(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.escape ||
      (key.keyId >= LogicalKeyboardKey.f1.keyId &&
          key.keyId <= LogicalKeyboardKey.f12.keyId);

  // Cocoa מממש Ctrl+D/H רק אחרי שה-framework מחזיר ignored.
  static bool _isMacControlEditingEvent(
    KeyEvent event,
    _PressedModifiers modifiers,
  ) =>
      usesMacModifiers &&
      modifiers.control &&
      !modifiers.meta &&
      !modifiers.alt &&
      !modifiers.shift &&
      (event.logicalKey == LogicalKeyboardKey.keyD ||
          event.logicalKey == LogicalKeyboardKey.keyH);

  // ─── modifiers ────────────────────────────────────────────────────────────────
  static const _modifiers = {'ctrl', 'control', 'shift', 'alt', 'meta'};

  /// האם מערכת ההפעלה נוהגת במקלדת בסגנון Mac: macOS, וגם iOS/iPadOS —
  /// באייפד עם מקלדת חיצונית Cmd הוא המקש הרגיל לקיצורים.
  /// [operatingSystem] הוא `Platform.operatingSystem`.
  @visibleForTesting
  static bool isMacLikeOperatingSystem(String operatingSystem) =>
      operatingSystem == 'macos' || operatingSystem == 'ios';

  /// האם הפלטפורמה הנוכחית היא macOS או iOS — מחושב פעם אחת לבדיקות מהירות.
  /// ב-Web מחזיר false (אין `Platform.operatingSystem`).
  static bool get _isMac =>
      !kIsWeb && isMacLikeOperatingSystem(Platform.operatingSystem);

  /// במקלדת Mac המוסכמה היא Command, לכן ה-token הקנוני `ctrl` בקיצור
  /// נבדק/מוצג כ-Meta. שאר הפלטפורמות משתמשות ב-Control כרגיל.
  ///
  /// `null` = השתמש בערך המחושב מהפלטפורמה — macOS או iOS (ברירת המחדל בייצור).
  /// `true` / `false` = override בבדיקות יחידה כדי לבדוק שני המסלולים בלי
  /// תלות בפלטפורמת הריצה.
  @visibleForTesting
  static bool? isMacForTesting;

  /// override לבדיקת דיווח AltGr הייחודי ל-Windows.
  @visibleForTesting
  static bool? isWindowsForTesting;

  /// override לבדיקת התווית של מקש meta: `SUPER` בלינוקס, `WIN` בשאר.
  @visibleForTesting
  static bool? isLinuxForTesting;

  static bool get _isLinux =>
      isLinuxForTesting ?? (!kIsWeb && Platform.isLinux);

  static bool get _treatCtrlAsMeta => isMacForTesting ?? _isMac;

  /// האם ה-token הקנוני `ctrl` מתנהג כ-Command — כלומר הקיצורים
  /// נפתרים לפי מוסכמת מקלדת Mac.
  static bool get usesMacModifiers => _treatCtrlAsMeta;

  /// האם לחוץ Ctrl או (במקלדת בסגנון Mac) Cmd — בדיוק אחד מהם, לא שניהם.
  /// לקיצורים שנשארו גם עם Ctrl פיזי: Ctrl+1..9 וגלגלת עכבר. מחוץ ל-Mac מקש
  /// meta הוא Win/Super, ולכן אינו נחשב; Shift ו-Alt נבדקים אצל הקורא.
  static bool get isCtrlOrMacCmdOnly {
    final keyboard = HardwareKeyboard.instance;
    return _treatCtrlAsMeta
        ? keyboard.isControlPressed != keyboard.isMetaPressed
        : keyboard.isControlPressed && !keyboard.isMetaPressed;
  }

  /// [isCtrlOrMacCmdOnly] בלי Shift ובלי Alt או AltGr.
  static bool get isCtrlOrMacCmdAlone =>
      isCtrlOrMacCmdOnly &&
      !isAltModifierPressed &&
      !HardwareKeyboard.instance.isShiftPressed;

  static bool get _treatRightAltAsAltGr =>
      isWindowsForTesting ?? (!kIsWeb && Platform.isWindows);

  static _PressedModifiers _resolveModifiers({
    HardwareKeyboard? keyboard,
    bool? isControlPressed,
    bool? isShiftPressed,
    bool? isAltPressed,
    bool? isAltGrPressed,
    bool? isMetaPressed,
  }) {
    final kb = keyboard ?? HardwareKeyboard.instance;
    final control = isControlPressed ?? kb.isControlPressed;
    final shift = isShiftPressed ?? kb.isShiftPressed;
    final alt = isAltPressed ?? kb.isAltPressed;
    final altGr = isAltGrPressed ?? _isAltGrPressed(kb);
    final meta = isMetaPressed ?? kb.isMetaPressed;
    return (
      control: control,
      shift: shift,
      alt: alt,
      altGr: altGr,
      effectiveAlt: alt || altGr,
      meta: meta,
    );
  }

  /// האם לחוץ Alt רגיל או AltGr, גם כשהמערכת מדווחת עליו כ-AltGraph.
  static bool get isAltModifierPressed {
    final keyboard = HardwareKeyboard.instance;
    return keyboard.isAltPressed || _isAltGrPressed(keyboard);
  }

  /// האם אין אף מקש צירוף לחוץ: Ctrl, Shift, Alt, AltGr או Meta. מקש חשוף
  /// שייך לרכיב הממוקד; מקש עם צירוף נשאר לעריכת טקסט ולקיצורי המשתמש.
  static bool get hasNoModifiers {
    final pressed = _resolveModifiers();
    return !pressed.control &&
        !pressed.shift &&
        !pressed.effectiveAlt &&
        !pressed.meta;
  }

  /// האם תו שמוקש עכשיו הוא הקלדה ולא קיצור: בלי Ctrl, Alt או Meta, למעט
  /// AltGr שמפיק תו בעצמו (וב-Windows מדווח כ-Ctrl+Alt).
  static bool get isTypingInput {
    final pressed = _resolveModifiers();
    return !pressed.meta && (pressed.altGr || !pressed.control && !pressed.alt);
  }

  /// האם Ctrl (או Cmd ב-Mac) לחוץ כ-modifier נקי — ללא Alt/AltGr.
  /// AltGr בפריסה לא-לטינית מדווח כ-Ctrl+Alt, ובלעדי השלילה קיצורי Ctrl
  /// קבועים היו נתפסים בהקלדת תווים מיוחדים.
  static bool get isPlainCtrlOrCmdPressed {
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed || _isAltGrPressed(keyboard)) return false;
    return keyboard.isControlPressed ||
        (_treatCtrlAsMeta && keyboard.isMetaPressed);
  }

  static bool _isAltGrPressed(HardwareKeyboard keyboard) =>
      keyboard.isLogicalKeyPressed(LogicalKeyboardKey.altGraph) ||
      (_treatRightAltAsAltGr &&
          keyboard.isPhysicalKeyPressed(PhysicalKeyboardKey.altRight));

  /// בודק אם האירוע [event] תואם להגדרת הקיצור [shortcutSetting].
  ///
  /// [shortcutSetting] הוא מחרוזת כגון `'ctrl+shift+f'`, `'f11'`, `'ctrl+comma'`.
  /// [includeRepeats] מתאים גם החזקת מקש; מצב החומרה ניתן להזרקה בבדיקות.
  static bool matchesShortcut(
    KeyEvent event,
    String shortcutSetting, {
    bool? isControlPressed,
    bool? isShiftPressed,
    bool? isAltPressed,
    bool? isAltGrPressed,
    bool? isMetaPressed,
    bool includeRepeats = false,
  }) {
    if (event is! KeyDownEvent &&
        !(includeRepeats && event is KeyRepeatEvent)) {
      return false;
    }
    final normalized = normalizeShortcut(shortcutSetting);
    if (normalized == null || normalized.isEmpty) return false;
    final parts = normalized.split('+');
    final hasCtrlToken = parts.contains('ctrl') || parts.contains('control');
    final hasMetaToken = parts.contains('meta');
    final requiresShift = parts.contains('shift');
    final requiresAlt = parts.contains('alt');
    final mainKey = parts.where((p) => !_modifiers.contains(p)).firstOrNull;
    if (mainKey == null) return false;

    // ב-Mac גם `ctrl` וגם `meta` בקיצור שמור משויכים לפעולת Command. מצב
    // מקש Control הפיזי לא נבדק כלל — מאחד את הסמנטיקה ומונע אי-עקביות
    // בקיצור `ctrl+meta+X` (שאם נבדק כפשוטו היה נשבר).
    final requiresCtrl = _treatCtrlAsMeta ? null : hasCtrlToken;
    final requiresMeta = _treatCtrlAsMeta
        ? (hasMetaToken || hasCtrlToken)
        : hasMetaToken;

    // בדיקת modifiers
    final modifiers = _resolveModifiers(
      isControlPressed: isControlPressed,
      isShiftPressed: isShiftPressed,
      isAltPressed: isAltPressed,
      isAltGrPressed: isAltGrPressed,
      isMetaPressed: isMetaPressed,
    );

    // AltGr עשוי להוסיף Control סינתטי; מדכאים אותו תמיד כדי שהאירוע לא
    // יתאים בו-זמנית גם ל-alt וגם ל-ctrl+alt.
    final effectiveControlPressed = modifiers.altGr ? false : modifiers.control;

    if (requiresCtrl != null && requiresCtrl != effectiveControlPressed) {
      return false;
    }
    // '+' בשורה הראשית נשלח כ-Shift+Equal; קיצור שמור של + או = מקבל אותו.
    final isShiftedPrimaryPlus =
        modifiers.shift &&
        event.physicalKey == PhysicalKeyboardKey.equal &&
        (mainKey == 'equal' || mainKey == 'plus');
    if (requiresShift != modifiers.shift && !isShiftedPrimaryPlus) {
      return false;
    }
    if (requiresAlt != modifiers.effectiveAlt) return false;
    if (requiresMeta != modifiers.meta) return false;

    return _matchesMainKey(event, mainKey) &&
        !_shouldIgnoreWhileEditing(event, modifiers);
  }

  static bool _matchesMainKey(KeyEvent event, String mainKey) {
    // אות יחידה (a–z) — בודקים לפי physicalKey כדי לתמוך
    // בפריסות מקלדת לא-לטיניות (כגון עברית) שבהן logicalKey שונה.
    if (mainKey.length == 1 &&
        mainKey.codeUnitAt(0) >= 97 &&
        mainKey.codeUnitAt(0) <= 122) {
      final letterOffset = mainKey.codeUnitAt(0) - 97;
      return event.physicalKey ==
          PhysicalKeyboardKey(
            PhysicalKeyboardKey.keyA.usbHidUsage + letterOffset,
          );
    }

    // חיפוש ב-KeyMap (ספרות, מקשים מיוחדים, חצים, F-keys וכו׳)
    final expectedKey = KeyMap.keyFor(mainKey);
    if (expectedKey == null) return false;
    if (event.logicalKey == expectedKey) return true;
    if (KeyMap.equivalentKeysFor(mainKey).contains(event.logicalKey)) {
      return true;
    }

    // פריסה לא-לטינית מדווחת על מקשי הסימנים והספרות תו מקומי (ב-macOS
    // בפריסה עברית מקש הפסיק הוא 'ת'), שאינו ניתן להשוואה לשם המקש — כמו
    // באותיות, המיקום הפיזי מכריע (issue #1411). תו שהוא בעצמו מקש מוכר
    // (פריסה לטינית שמזיזה סימנים) נשאר מזוהה לפי התו בלבד.
    return isLayoutSpecificKey(event.logicalKey) &&
        event.physicalKey == KeyMap.physicalKeyFor(mainKey);
  }

  /// כמו [matchesShortcut] כולל החזקה, כש-`ctrl` הוא כמו [isPlainCtrlOrCmdPressed]:
  /// ב-Mac גם Control, ובשאר המערכות מקש Windows לצד Ctrl אינו נספר.
  static bool matchesReaderShortcut(KeyEvent event, String shortcut) {
    final keyboard = HardwareKeyboard.instance;
    final control = keyboard.isControlPressed;
    final meta = keyboard.isMetaPressed;
    return matchesShortcut(
      event,
      shortcut,
      includeRepeats: true,
      isMetaPressed: _treatCtrlAsMeta
          ? control || meta
          : meta && !(control && !shortcut.contains('meta')),
    );
  }

  /// האם [key] הוא תו לא-מוכר ש-macOS או Linux מדווחים עבור מקש סימן: אות
  /// מקומית, וב-Linux גם התו של Shift. רק אז המיקום הפיזי מזהה את הקיצור.
  static bool isLayoutSpecificKey(LogicalKeyboardKey key) {
    if (!_treatCtrlAsMeta && !_isLinux) return false;
    final id = key.keyId;
    if (id >= 0x61 && id <= 0x7a) return false; // a–z
    return KeyMap.labelFor(key) == null;
  }

  /// האם [shortcut] ניתן לזיהוי בפועל — כלומר המקש הראשי שבו מוכר ל-
  /// [matchesShortcut]. קיצור ריק תקין (פעולה ללא קיצור).
  ///
  /// קיצור שהוקלט בפריסה לא-לטינית לפני שההקלטה נורמלה נשמר עם התו המקומי
  /// (`ctrl+shift+כ`) ולכן לעולם אינו נתפס — כזה מוחזר כאן כלא-מוכר.
  static bool isRecognized(String shortcut) =>
      normalizeShortcut(shortcut) != null;

  /// מנרמל קיצור או מחזיר null כשהתחביר אינו חד־משמעי.
  /// [mapMetaToCtrl] כבוי בקיצורים פיזיים, שבהם Control ו־Meta נפרדים גם ב־Mac.
  static String? normalizeShortcut(String shortcut, {bool? mapMetaToCtrl}) {
    final canonicalizeMeta = mapMetaToCtrl ?? _treatCtrlAsMeta;
    final value = _plusKeyToToken(shortcut.trim());
    if (value.isEmpty) return '';

    final parts = value.toLowerCase().split('+');
    if (parts.any((part) => part.isEmpty)) return null;

    final ctrlLikeCount = parts
        .where((part) => part == 'ctrl' || part == 'control')
        .length;
    final metaCount = parts.where((part) => part == 'meta').length;
    if (ctrlLikeCount > 1 || metaCount > 1) return null;

    String? mainKey;
    final modifiers = <String>{};
    for (final part in parts) {
      final modifier = part == 'control' || (canonicalizeMeta && part == 'meta')
          ? 'ctrl'
          : part;
      if (_modifiers.contains(part)) {
        if (!modifiers.add(modifier) &&
            !(canonicalizeMeta &&
                modifier == 'ctrl' &&
                ctrlLikeCount == 1 &&
                metaCount == 1)) {
          return null;
        }
      } else if (mainKey == null) {
        mainKey = part;
      } else {
        return null;
      }
    }
    if (mainKey == null || !_isKnownMainKey(mainKey)) return null;

    return [
      for (final modifier in const ['ctrl', 'shift', 'alt', 'meta'])
        if (modifiers.contains(modifier)) modifier,
      mainKey,
    ].join('+');
  }

  /// ממיר מקש '+' שנכתב כתו גולמי ל-token `plus`, כדי שלא יתנגש במפריד
  /// של פורמט הקיצורים (`ctrl++` → `ctrl+plus`).
  static String _plusKeyToToken(String value) {
    if (value == '+') return 'plus';
    if (value.endsWith('++')) {
      return '${value.substring(0, value.length - 2)}+plus';
    }
    return value;
  }

  /// ההקשות ש-[matchesShortcut] מקבל עבור [shortcut], גם מלוח הספרות. הקשה
  /// שמשותפת לשני קיצורים מפעילה את שניהם.
  static Set<String> keystrokesOf(String shortcut) {
    final normalized = normalizeShortcut(shortcut);
    if (normalized == null || normalized.isEmpty) return const {};
    final parts = normalized.split('+');
    final main = parts.removeLast();
    final modifiers = parts.toSet();
    String stroke(Set<String> modifiers, Object key) => [
      for (final modifier in const ['ctrl', 'shift', 'alt', 'meta'])
        if (modifiers.contains(modifier)) modifier,
      key,
    ].join('+');

    final key = KeyMap.keyFor(main);
    if (key == null) return {stroke(modifiers, main)};
    return {
      for (final accepted in [key, ...KeyMap.equivalentKeysFor(main)])
        stroke(modifiers, accepted.keyId),
      if (main == 'equal' || main == 'plus')
        for (final accepted in [
          LogicalKeyboardKey.equal,
          LogicalKeyboardKey.add,
        ])
          stroke({...modifiers, 'shift'}, accepted.keyId),
    };
  }

  static bool _isKnownMainKey(String mainKey) {
    if (mainKey.length == 1 &&
        mainKey.codeUnitAt(0) >= 97 &&
        mainKey.codeUnitAt(0) <= 122) {
      return true;
    }
    return KeyMap.keyFor(mainKey) != null;
  }

  /// מחזיר את המקש הלוגי שיש לשמור עבור [event].
  ///
  /// בפריסה לא-לטינית `logicalKey` של מקש אות הוא התו המקומי (למשל `'כ'`),
  /// שאינו ניתן להשוואה ב-[matchesShortcut] — לכן מקשי אות מתורגמים למקש
  /// הלטיני לפי מיקומם הפיזי, בסימטריה מלאה לבדיקת ה-physicalKey שם.
  static LogicalKeyboardKey logicalKeyToStore(KeyEvent event) {
    final letterOffset =
        event.physicalKey.usbHidUsage - PhysicalKeyboardKey.keyA.usbHidUsage;
    if (letterOffset >= 0 && letterOffset <= 25) {
      return LogicalKeyboardKey(LogicalKeyboardKey.keyA.keyId + letterOffset);
    }
    // מקש סימן/ספרה שהפריסה המקומית מדווחת עליו תו לא-מוכר (למשל 'ת' על מקש
    // הפסיק ב-macOS בעברית) נשמר לפי מיקומו הפיזי — כפי ש-[matchesShortcut]
    // מזהה אותו (issue #1411).
    if (isLayoutSpecificKey(event.logicalKey)) {
      final byPosition = KeyMap.keyForPhysical(event.physicalKey);
      if (byPosition != null) return byPosition;
    }
    return event.logicalKey;
  }

  static final _modifierKeys = {
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.shift,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.alt,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.altGraph,
    LogicalKeyboardKey.meta,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  static bool isModifierKey(LogicalKeyboardKey key) =>
      _modifierKeys.contains(key);

  /// מקשי הצירוף שמוחזקים עכשיו.
  static Set<LogicalKeyboardKey> get pressedModifiers =>
      HardwareKeyboard.instance.logicalKeysPressed.where(isModifierKey).toSet();

  /// הצירוף של [event] עם מקשי הצירוף שמוחזקים, מנורמל. מקש שאינו מוכר מוחזר
  /// כמו שהוא, ו-[isRecognized] דוחה אותו.
  static String shortcutFromEvent(KeyEvent event) {
    final raw = formatKeysToShortcut({
      ...pressedModifiers,
      logicalKeyToStore(event),
    });
    return normalizeShortcut(raw) ?? raw;
  }

  /// ממיר קבוצה של [LogicalKeyboardKey] למחרוזת קיצור (כגון `'ctrl+shift+f'`).
  ///
  /// ב-Mac, לחיצה על מקש Command נשמרת כ-`ctrl` בפורמט הקנוני, כך שאותו
  /// קיצור עובד בכל הפלטפורמות. אם המשתמש לוחץ במפורש גם על Control וגם
  /// על Command (תרחיש נדיר), שני ה-tokens נשמרים בנפרד (`ctrl+meta+X`).
  static String formatKeysToShortcut(Set<LogicalKeyboardKey> keys) {
    if (keys.isEmpty) return '';

    final List<String> parts = [];
    bool hasCtrl = false;
    bool hasShift = false;
    bool hasAlt = false;
    bool hasMeta = false;
    String? mainKey;
    final hasAltGr =
        keys.contains(LogicalKeyboardKey.altGraph) ||
        (_treatRightAltAsAltGr && keys.contains(LogicalKeyboardKey.altRight));

    for (final key in keys) {
      if (key == LogicalKeyboardKey.control ||
          key == LogicalKeyboardKey.controlLeft ||
          key == LogicalKeyboardKey.controlRight) {
        hasCtrl = true;
      } else if (key == LogicalKeyboardKey.shift ||
          key == LogicalKeyboardKey.shiftLeft ||
          key == LogicalKeyboardKey.shiftRight) {
        hasShift = true;
      } else if (key == LogicalKeyboardKey.alt ||
          key == LogicalKeyboardKey.altLeft ||
          key == LogicalKeyboardKey.altRight ||
          key == LogicalKeyboardKey.altGraph) {
        hasAlt = true;
      } else if (key == LogicalKeyboardKey.meta ||
          key == LogicalKeyboardKey.metaLeft ||
          key == LogicalKeyboardKey.metaRight) {
        hasMeta = true;
      } else {
        mainKey = getKeyLabel(key);
      }
    }

    if (hasAltGr) hasCtrl = false;

    // ב-Mac גם Cmd וגם Control מתורגמים לאותו token קנוני `ctrl`. זה שומר
    // על תאימות בין-פלטפורמות (אותו `ctrl+f` עובד בכל מערכת) ומונע יצירת
    // `ctrl+meta+X` משעמם — שתי הצורות נחשבות שוות-ערך ב-Mac.
    if (_treatCtrlAsMeta && (hasMeta || hasCtrl)) {
      hasCtrl = true;
      hasMeta = false;
    }

    if (hasCtrl) parts.add('ctrl');
    if (hasShift) parts.add('shift');
    if (hasAlt) parts.add('alt');
    if (hasMeta) parts.add('meta');
    if (mainKey != null) parts.add(mainKey);

    return parts.join('+');
  }

  /// מחזיר את שם המחרוזת של [key] לצורכי שמירה/ניתוח.
  ///
  /// עבור אותיות מחזיר תו בודד (e.g. `'f'`).
  /// עבור שאר המקשים מסתמך על [KeyMap.labelFor].
  static String getKeyLabel(LogicalKeyboardKey key) {
    // אותיות (a–z / A–Z)
    final label = key.keyLabel;
    if (label.length == 1 && label.toLowerCase() != label.toUpperCase()) {
      return label.toLowerCase();
    }

    // חיפוש ב-KeyMap
    return KeyMap.labelFor(key) ?? label.toLowerCase();
  }

  /// מעצב את [shortcut] לתצוגה ידידותית (`'ctrl+f'` → `'CTRL + F'`).
  ///
  /// ב-macOS גם `ctrl` וגם `meta` מוצגים כ-`⌘` — שניהם משויכים לפעולת
  /// Command בפועל (ראה [matchesShortcut] ו-[activatorFromShortcut]), ולכן
  /// המוצג חייב להיות עקבי עם ההתנהגות. `alt` מוצג כ-`⌥`, `shift` כ-`⇧`.
  /// בשאר הפלטפורמות נשמרת התצוגה הקלאסית `CTRL + X`.
  static String formatShortcutForDisplay(String shortcut) {
    final String formatted;
    if (_treatCtrlAsMeta) {
      formatted = shortcut
          .replaceAll('ctrl+', '⌘ + ')
          .replaceAll('control+', '⌘ + ')
          .replaceAll('meta+', '⌘ + ')
          .replaceAll('shift+', '⇧ + ')
          .replaceAll('alt+', '⌥ + ')
          .toUpperCase();
    } else {
      formatted = shortcut
          .replaceAll('ctrl+', 'CTRL + ')
          .replaceAll('shift+', 'SHIFT + ')
          .replaceAll('alt+', 'ALT + ')
          .replaceAll('meta+', _isLinux ? 'SUPER + ' : 'WIN + ')
          .toUpperCase();
    }
    final pretty = _prettifyKeyTokens(formatted);
    // קיצור שמסתיים בסימן פיסוק (למשל `CTRL + ,`) מוצג בהקשר עברי כשהסימן
    // בקצה השני; סימן כיוון שמאלי בסוף מחזיר אותו למקומו.
    return _endsWithLetterOrDigit.hasMatch(pretty) ? pretty : '$pretty\u200E';
  }

  // סטטי: ה-VM אינו שומר RegExp, ו-\p{} נבדק מול טבלאות ICU בכל קומפילציה.
  static final _endsWithLetterOrDigit = RegExp(r'[\p{L}\p{N}]$', unicode: true);
  static final _numpadDigit = RegExp(r'NUMPAD(\d)');
  static final _trailingSlash = RegExp(r'\bSLASH$');

  /// ממיר שמות מקשי ניווט מילוליים (אחרי uppercase) לסמלים/תוויות קריאות,
  /// כדי שקיצור כמו `alt+arrowup` יוצג כ-`ALT + ↑` ולא `ALT + ARROWUP`.
  static String _prettifyKeyTokens(String display) => display
      .replaceAll('ARROWUP', '↑')
      .replaceAll('ARROWDOWN', '↓')
      .replaceAll('ARROWLEFT', '←')
      .replaceAll('ARROWRIGHT', '→')
      .replaceAll('PAGEUP', 'Page Up')
      .replaceAll('PAGEDOWN', 'Page Down')
      .replaceAll('NUMPADADD', 'Numpad +')
      .replaceAll('NUMPADSUBTRACT', 'Numpad -')
      .replaceAll('NUMPADMULTIPLY', 'Numpad *')
      .replaceAll('NUMPADDIVIDE', 'Numpad /')
      .replaceAll('NUMPADDECIMAL', 'Numpad .')
      .replaceAll('NUMPADENTER', 'Numpad Enter')
      .replaceAllMapped(
        _numpadDigit,
        (match) => 'Numpad ${match[1]}',
      )
      .replaceAll('PLUS', '+')
      .replaceAll('MINUS', '-')
      .replaceAll('EQUAL', '=')
      .replaceAll('COMMA', ',')
      .replaceAll(_trailingSlash, '/')
      .replaceAll('ENTER', 'Enter');

  /// כל המפעילים שיש לרשום עבור [shortcut]: הצירוף עצמו, המקשים המקבילים
  /// (לוח הספרות), ו-'+' של השורה הראשית — בסימטריה ל-[matchesShortcut].
  static List<ShortcutActivator> activatorsFromShortcut(
    String shortcut, {
    bool mapCtrlToMeta = true,
  }) {
    final primary = activatorFromShortcut(
      shortcut,
      mapCtrlToMeta: mapCtrlToMeta,
    );
    if (primary == null) return const [];

    final parts = normalizeShortcut(shortcut)!.split('+');
    final mainKey = parts.where((p) => !_modifiers.contains(p)).firstOrNull;
    if (mainKey == null) return [primary];

    final modifiers = parts.where(_modifiers.contains);
    // '+' בשורה הראשית מוקש כ-Shift+Equal.
    final acceptsShift =
        (mainKey == 'equal' || mainKey == 'plus') &&
        !modifiers.contains('shift');
    return [
      primary,
      for (final equivalent in KeyMap.equivalentKeysFor(mainKey))
        ?activatorFromShortcut(
          [...modifiers, ?KeyMap.labelFor(equivalent)].join('+'),
          mapCtrlToMeta: mapCtrlToMeta,
        ),
      if (acceptsShift)
        for (final key in const ['equal', 'plus'])
          ?activatorFromShortcut(
            [...modifiers, 'shift', key].join('+'),
            mapCtrlToMeta: mapCtrlToMeta,
          ),
    ];
  }

  /// ממיר מחרוזת קיצור (כגון `'ctrl+f'`) ל-[ShortcutActivator].
  ///
  /// מחזיר מפעיל קיצור עם modifiers מתאימים.
  /// אם המחרוזת אינה ניתנת לניתוח, מחזיר `null`.
  ///
  /// ב-Mac ה-token `ctrl` ממופה ל-`meta: true` כדי שמתפעלי קיצור (Flutter
  /// `Shortcuts` widget) יזהו לחיצת Command, אלא אם [mapCtrlToMeta] הוא false.
  static ShortcutActivator? activatorFromShortcut(
    String shortcut, {
    bool mapCtrlToMeta = true,
  }) {
    final normalized = normalizeShortcut(shortcut);
    if (normalized == null || normalized.isEmpty) return null;
    final parts = normalized.split('+');
    final hasCtrlToken = parts.contains('ctrl') || parts.contains('control');
    final hasMetaToken = parts.contains('meta');
    final hasShift = parts.contains('shift');
    final hasAlt = parts.contains('alt');

    final bool useControl;
    final bool useMeta;
    final treatCtrlAsMeta = mapCtrlToMeta && _treatCtrlAsMeta;
    if (treatCtrlAsMeta) {
      useControl = false;
      useMeta = hasCtrlToken || hasMetaToken;
    } else {
      useControl = hasCtrlToken;
      useMeta = hasMetaToken;
    }

    final mainKeyName = parts.where((p) => !_modifiers.contains(p)).firstOrNull;
    if (mainKeyName == null) return null;

    LogicalKeyboardKey? logicalKey;
    PhysicalKeyboardKey? physicalTrigger;
    if (mainKeyName.length == 1) {
      final code = mainKeyName.codeUnitAt(0);
      if (code >= 97 && code <= 122) {
        final offset = code - 97;
        logicalKey = LogicalKeyboardKey(0x00000061 + offset);
        physicalTrigger = PhysicalKeyboardKey(
          PhysicalKeyboardKey.keyA.usbHidUsage + offset,
        );
      }
    }
    logicalKey ??= KeyMap.keyFor(mainKeyName);
    if (logicalKey == null) return null;

    final ShortcutActivator activator = hasAlt
        ? _AltAwareShortcutActivator(
            logicalKey,
            physicalTrigger: physicalTrigger,
            control: useControl,
            shift: hasShift,
            meta: useMeta,
          )
        : SingleActivator(
            logicalKey,
            control: useControl,
            shift: hasShift,
            meta: useMeta,
          );
    return _EditingAwareShortcutActivator(activator);
  }

  /// האם [shortcut] הוא קיצור ללא `ctrl`/`alt`/`meta` ואינו `escape`/`f1`-`f12`
  /// (ולכן אינו פועל בזמן שהפוקוס בשדה עריכת טקסט).
  static bool isBlockedWhileEditing(String shortcut) {
    final normalized = normalizeShortcut(shortcut);
    if (normalized == null || normalized.isEmpty) return false;
    final parts = normalized.split('+');
    if (parts.contains('ctrl') ||
        parts.contains('control') ||
        parts.contains('alt') ||
        parts.contains('meta')) {
      return false;
    }
    final mainKey = parts.where((p) => !_modifiers.contains(p)).firstOrNull;
    if (mainKey == null) return false;
    final key = KeyMap.keyFor(mainKey);
    return key == null || !_isEditingException(key);
  }
}

class _EditingAwareShortcutActivator extends ShortcutActivator {
  const _EditingAwareShortcutActivator(this._inner);

  final ShortcutActivator _inner;

  @override
  Iterable<LogicalKeyboardKey>? get triggers => _inner.triggers;

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      _inner.accepts(event, state) &&
      !ShortcutHelper._shouldIgnoreWhileEditing(
        event,
        ShortcutHelper._resolveModifiers(keyboard: state),
      );

  @override
  String debugDescribeKeys() => _inner.debugDescribeKeys();

  @override
  bool operator ==(Object other) =>
      other is _EditingAwareShortcutActivator && other._inner == _inner;

  @override
  int get hashCode => _inner.hashCode;
}

class _AltAwareShortcutActivator extends ShortcutActivator {
  const _AltAwareShortcutActivator(
    this.trigger, {
    required this.physicalTrigger,
    required this.control,
    required this.shift,
    required this.meta,
  });

  final LogicalKeyboardKey trigger;
  final PhysicalKeyboardKey? physicalTrigger;
  final bool control;
  final bool shift;
  final bool meta;

  @override
  Iterable<LogicalKeyboardKey>? get triggers =>
      physicalTrigger != null ? null : [trigger];

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;

    final altGrPressed = ShortcutHelper._isAltGrPressed(state);
    final effectiveControlPressed = altGrPressed
        ? false
        : state.isControlPressed;
    if (control != effectiveControlPressed ||
        shift != state.isShiftPressed ||
        !(state.isAltPressed || altGrPressed) ||
        meta != state.isMetaPressed) {
      return false;
    }

    return physicalTrigger != null
        ? event.physicalKey == physicalTrigger
        : event.logicalKey == trigger;
  }

  @override
  String debugDescribeKeys() {
    final modifiers = <String>[
      if (control) 'ctrl',
      if (shift) 'shift',
      'alt',
      if (meta) 'meta',
    ];
    return [...modifiers, ShortcutHelper.getKeyLabel(trigger)].join('+');
  }

  @override
  bool operator ==(Object other) =>
      other is _AltAwareShortcutActivator &&
      other.trigger == trigger &&
      other.physicalTrigger == physicalTrigger &&
      other.control == control &&
      other.shift == shift &&
      other.meta == meta;

  @override
  int get hashCode => Object.hash(
    trigger,
    physicalTrigger,
    control,
    shift,
    meta,
  );
}
