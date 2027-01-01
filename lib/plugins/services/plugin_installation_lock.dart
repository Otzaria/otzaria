import 'package:otzaria/reports/report_operation_lock.dart';

/// תור אחד לכל תוסף, משותף לכל החלונות, להתקנה, שדרוג, הסרה, שחזור מגיבוי
/// וטעינת תוסף פיתוח. בלעדיו הסרה הייתה יכולה לבדוק התקנה אחת ולמחוק את זו
/// שהחליפה אותה בינתיים.
abstract final class PluginInstallationLock {
  static final run = ReportOperationLock().run;
}
