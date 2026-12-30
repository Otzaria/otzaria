import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ui_lint.dart';

/// UIL-041: דריסת ערכת הנושא של רכיב מקומית (`copyWith(filledButtonTheme: …)`,
/// `menuTheme:` ודומיהם) מחוץ ל־lib/theme.
///
/// עטיפה כזו ב־`Theme(...)` משנה את המראה או את אופן הפתיחה של רכיב משותף רק
/// במקום אחד, וכך נוצרים שדות ותפריטים שחורגים מהסטנדרט (למשל רשימת "שם
/// הוי״ה" בהגדרות, שנראתה כשדה מסגרת בעוד כל שאר הרשימות מלאות בגוון).
/// שינוי מראה של רכיב נעשה ברכיב המשותף עצמו או בערכת הנושא. חריגה מוצדקת
/// נכתבת עם `// ui-lint: allow UIL-041 — נימוק`.
class ComponentThemeOverrideRule extends UiLintRule {
  const ComponentThemeOverrideRule();

  static const names = {
    'filledButtonTheme',
    'textButtonTheme',
    'outlinedButtonTheme',
    'elevatedButtonTheme',
    'iconButtonTheme',
    'segmentedButtonTheme',
    'menuTheme',
    'menuButtonTheme',
    'popupMenuTheme',
    'dropdownMenuTheme',
    'inputDecorationTheme',
  };

  @override
  String get id => 'UIL-041';

  @override
  int get stage => 3;

  @override
  String get title => 'דריסת ערכת נושא של כפתור, תפריט או שדה במקום מקומי';

  @override
  String get hint =>
      'לשנות את הרכיב המשותף או את ערכת הנושא, לא לעטוף ב־Theme '
      '(DESIGN_SYSTEM.md §3.3)';

  @override
  void check(UiLintFile file) => file.unit.accept(_Visitor(this, file));
}

class _Visitor extends RecursiveAstVisitor<void> {
  _Visitor(this.rule, this.file);

  final ComponentThemeOverrideRule rule;
  final UiLintFile file;

  @override
  void visitNamedArgument(NamedArgument node) {
    if (ComponentThemeOverrideRule.names.contains(node.name.lexeme)) {
      file.report(rule, node);
    }
    super.visitNamedArgument(node);
  }
}
