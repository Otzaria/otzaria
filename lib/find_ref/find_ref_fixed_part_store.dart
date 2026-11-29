import 'package:otzaria/settings/engine/app_settings_store.dart';

/// החלק הקבוע נשמר בנפרד מהמקור המשתנה ומהיסטוריית האיתורים.
class FindRefFixedPartStore {
  FindRefFixedPartStore._();

  static const textKey = 'key-find-ref-fixed-part';
  static const enabledKey = 'key-find-ref-fixed-part-enabled';

  static String get text =>
      Settings.getValue<String>(textKey, defaultValue: '') ?? '';
  static bool get enabled =>
      Settings.getValue<bool>(enabledKey, defaultValue: false) ?? false;

  static Future<void> saveText(String value) =>
      Settings.setValue(textKey, value);
  static Future<void> saveEnabled(bool value) =>
      Settings.setValue(enabledKey, value);
}
