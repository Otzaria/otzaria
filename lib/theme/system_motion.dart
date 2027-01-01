import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// "אפקטי הנפשה" ו"משך הצגת הודעות" שהמשתמש בחר ב-Windows (הגדרות > נגישות
/// > אפקטים חזותיים). המנוע של Flutter מעביר מ-Windows רק ניגודיות גבוהה,
/// ולכן ה-runner קורא אותם (SystemParametersInfo) ומודיע על כל שינוי
/// (WM_SETTINGCHANGE). בשאר המערכות אין כאן כלום.
class SystemMotion {
  SystemMotion._();

  static const MethodChannel _channel = MethodChannel('otzaria/system_motion');

  /// משך הצגת ההודעות של Windows כשהמשתמש לא שינה אותו.
  static const Duration windowsDefaultMessageDuration = Duration(seconds: 5);

  /// Windows מבקש בלי אנימציות.
  static final ValueNotifier<bool> animationsOff = ValueNotifier(false);
  static Duration _messageDuration = windowsDefaultMessageDuration;

  /// קריאה ראשונה מה-runner והאזנה לשינויים. לא חוסם את העלייה.
  static Future<void> init({bool? isWindows}) async {
    if (!(isWindows ?? (!kIsWeb && Platform.isWindows))) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _apply(call.arguments);
    });
    try {
      _apply(await _channel.invokeMethod<Object?>('read'));
    } on MissingPluginException {
      // runner ישן או בדיקה: נשארים בברירת המחדל.
    } on PlatformException {
      // כנ"ל.
    }
  }

  static void _apply(Object? values) {
    if (values is! Map) return;
    final animations = values['animations'];
    if (animations is bool) animationsOff.value = !animations;
    final ms = values['messageDurationMs'];
    if (ms is int && ms > 0) _messageDuration = Duration(milliseconds: ms);
  }

  /// [own], או משך ההודעות של Windows כשהמשתמש האריך אותו מעבר לברירת
  /// המחדל והוא ארוך יותר. בברירת המחדל לא משתנה דבר.
  static Duration? messageDuration(Duration? own) {
    if (own == null || _messageDuration <= windowsDefaultMessageDuration) {
      return own;
    }
    return own < _messageDuration ? _messageDuration : own;
  }

  @visibleForTesting
  static void debugReset() {
    _channel.setMethodCallHandler(null);
    animationsOff.value = false;
    _messageDuration = windowsDefaultMessageDuration;
  }
}

/// מוסיף ל-[MediaQueryData.disableAnimations] את בקשת Windows, כדי שגם
/// הווידג'טים של Flutter עצמו וגם [AppMotion.reduced] יראו אותה, בשינוי חי.
class SystemMotionScope extends StatelessWidget {
  const SystemMotionScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: SystemMotion.animationsOff,
    child: child,
    builder: (context, off, child) {
      final data = MediaQuery.of(context);
      return MediaQuery(
        data: off ? data.copyWith(disableAnimations: true) : data,
        child: child!,
      );
    },
  );
}
