import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/measurement_converter/measurement_data.dart';

/// ברירות המחדל האישיות של מדות ושיעורים: הקטגוריה שבפתיחה והשיטה לכל קטגוריה.
abstract final class MeasurementSettings {
  static const String defaultCategoryKey = 'key-measurements-default-category';

  static const Map<String, String> _opinionKeys = {
    'אורך': 'key-measurements-default-opinion-length',
    'שטח': 'key-measurements-default-opinion-area',
    'נפח': 'key-measurements-default-opinion-volume',
    'משקל': 'key-measurements-default-opinion-weight',
    'זמן': 'key-measurements-default-opinion-time',
  };

  static final List<String> categories = List.unmodifiable(_opinionKeys.keys);

  /// השיטות של כל קטגוריה, לפי סדר הנתונים.
  static final Map<String, List<String>> opinions = {
    'אורך': modernLengthFactors.keys.toList(),
    'שטח': modernAreaFactors.keys.toList(),
    'נפח': modernVolumeFactors.keys.toList(),
    'משקל': modernWeightFactors.keys.toList(),
    'זמן': modernTimeFactors.keys.toList(),
  };

  static String opinionKey(String category) => _opinionKeys[category]!;

  static String get defaultCategory =>
      _savedOrFirst(defaultCategoryKey, categories);

  static Future<void> setDefaultCategory(String category) =>
      Settings.setValue<String>(defaultCategoryKey, category);

  static String defaultOpinion(String category) =>
      _savedOrFirst(opinionKey(category), opinions[category]!);

  static Future<void> setDefaultOpinion(String category, String opinion) =>
      Settings.setValue<String>(opinionKey(category), opinion);

  /// ערך שמור שאינו קיים עוד בנתוני הכלי מוחלף בברירת המחדל המקורית.
  static String _savedOrFirst(String key, List<String> options) {
    final saved = Settings.getValue<String>(key);
    return options.contains(saved) ? saved! : options.first;
  }
}
