import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_when_condition.dart';

/// פריט שתוסף רושם בשורת הפקדים או בתפריט ההקשר.
abstract interface class PluginRegistryItem {
  String get id;
  PluginWhenCondition? get when;
  List<PluginRegistryItem> get children;
  Map<String, dynamic> toJson();

  /// על אילו ספרים הפריט מוצג. על פריט עליון בלבד.
  PluginBookFilter get bookFilter;
}
