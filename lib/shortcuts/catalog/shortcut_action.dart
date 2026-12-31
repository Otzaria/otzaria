import 'package:flutter/widgets.dart';

/// פעולה בנויה שאפשר לתת לה קיצור. השם וברירת המחדל שלה ב-`ShortcutValidator`.
class ShortcutAction {
  const ShortcutAction(
    this.key,
    this.icon, {
    this.iconScale = 1,
    this.subtitle,
    this.keywords = const [],
  });

  /// מפתח ההגדרה, כמו ב-`ShortcutValidator.shortcutKeys`.
  final String key;
  final IconData icon;

  /// אייקוני החיפוש של Fluent מציירים עדשה קטנה מזו של אוצריא, ולכן מוגדלים.
  final double iconScale;
  final String? subtitle;

  /// מילים שמחפשים ואינן בשם הפעולה.
  final List<String> keywords;
}

/// מה קורה כשהמשתמש נותן לפעולה צירוף של קיצור קבוע.
enum FixedShortcutRule {
  /// שמור לקיצור הקבוע.
  blocked,

  /// הקיצור של המשתמש קודם לקבוע, ולכן מותר לתפוס את הצירוף.
  yields,

  /// הקיצור הקבוע קודם, אבל רק במסך אחד.
  localOnly,
}

/// קיצור שמטופל ישירות בקוד ואינו ניתן לשינוי.
class FixedShortcut {
  const FixedShortcut({
    required this.id,
    required this.label,
    required this.icon,
    required this.keysLabel,
    required this.combos,
    this.rule = FixedShortcutRule.blocked,
    this.note,
    this.keywords = const [],
  });

  /// המזהה בניווט ובחיפוש, עם הקידומת `fixed:`.
  final String id;

  final String label;
  final IconData icon;

  /// Ctrl נשאר פיזי גם ב-Mac, ולכן התווית קבועה ולא עוברת עיצוב לפי מערכת.
  final String keysLabel;

  /// הצירופים התפוסים, בצורה של `ShortcutHelper.normalizeShortcut`.
  final Set<String> combos;

  final FixedShortcutRule rule;

  /// מתי הוא פועל, כשזה לא מובן מהשם.
  final String? note;
  final List<String> keywords;
}

/// קבוצת שורות בתוך נושא, עם כותרת משנה או בלעדיה.
class ShortcutSection {
  const ShortcutSection({
    this.title,
    this.actions = const [],
    this.fixed = const [],
  });

  final String? title;
  final List<ShortcutAction> actions;
  final List<FixedShortcut> fixed;
}

/// נושא נפתח במסך הקיצורים.
class ShortcutTopic {
  const ShortcutTopic({
    required this.id,
    required this.title,
    required this.hint,
    required this.icon,
    required this.sections,
  });

  final String id;
  final String title;
  final String hint;
  final IconData icon;
  final List<ShortcutSection> sections;

  Iterable<ShortcutAction> get actions =>
      sections.expand((section) => section.actions);

  Iterable<FixedShortcut> get fixed =>
      sections.expand((section) => section.fixed);
}
