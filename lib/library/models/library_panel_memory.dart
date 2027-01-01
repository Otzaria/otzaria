import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_tree_rows.dart';

/// מצב עץ הספרייה בין פתיחות של החלונית, לפי חלון ולחיי ההפעלה.
class LibraryPanelMemory {
  LibraryPanelMemory._();

  static final _perWindow = Expando<LibraryPanelMemory>();

  static LibraryPanelMemory forWindow(AppWindowKeys keys) =>
      _perWindow[keys] ??= LibraryPanelMemory._();

  final Set<String> expandedPaths = {};

  /// תיקיות שנלחץ בהן "הצג עוד".
  final Set<String> fullPaths = {};

  /// השורה שבראש העץ, והמיקום שלה ביחס לגובה הרשימה.
  int topRow = 0;
  double topRowAlignment = 0;

  /// פיקסלים שנוספים ל-[topRowAlignment], לשורה שעומדת מתחת לכותרות דבוקות.
  double topRowOffset = 0;

  void toggle(Category category) {
    final path = category.path;
    if (!expandedPaths.remove(path)) expandedPaths.add(path);
  }

  /// פותח את [category] ואת כל התיקיות שמעליה.
  void reveal(Category category) => expandedPaths.addAll([
    for (final ancestor in libraryCategoryChain(category)) ancestor.path,
  ]);

  void reset() {
    expandedPaths.clear();
    fullPaths.clear();
    topRow = 0;
    topRowAlignment = 0;
    topRowOffset = 0;
  }
}
