import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// בחירת תצוגה רגילה או תצוגת ספר (שני עמודים), בקורא ה-PDF ובצורת הדף.
class BookLayoutMenuButton extends StatelessWidget {
  const BookLayoutMenuButton({
    super.key,
    required this.mode,
    required this.onSelected,
    this.bookViewUnavailable,
    this.reversible = true,
    this.enabled = true,
    this.translate,
  });

  static const tooltip = 'בחר מצב תצוגה';

  final PdfLayoutMode mode;
  final ValueChanged<PdfLayoutMode> onSelected;

  /// הסיבה שתצוגת ספר אינה זמינה כעת, במקום שמה בתפריט; null כשהיא זמינה.
  final String? bookViewUnavailable;

  /// האם להציע היפוך של זוגות העמודים. לא נחוץ כשהמהדורה קובעת את הצד.
  final bool reversible;
  final bool enabled;
  final String Function(String)? translate;

  static IconData iconOf(PdfLayoutMode mode) => mode.isBookView
      ? OtzariaIcons.book_open_medium_lines_24_regular
      : OtzariaIcons.book_24_regular;

  static List<AppMenuEntry<PdfLayoutMode>> entriesFor(
    PdfLayoutMode mode, {
    String? bookViewUnavailable,
    bool reversible = true,
    String Function(String)? translate,
  }) {
    String t(String label) => translate?.call(label) ?? label;
    return [
      AppMenuEntry(
        value: PdfLayoutMode.regularView,
        label: t('תצוגה רגילה'),
        icon: iconOf(PdfLayoutMode.regularView),
      ),
      AppMenuEntry(
        // בחירה חוזרת בתצוגת ספר משמרת את כיוון הזוגות שנבחר.
        value: mode.isBookView ? mode : PdfLayoutMode.bookView,
        label: t(bookViewUnavailable ?? 'תצוגת ספר'),
        icon: iconOf(PdfLayoutMode.bookView),
        enabled: bookViewUnavailable == null,
      ),
      if (reversible && mode.isBookView)
        AppMenuEntry(
          value: mode.hasCoverPage
              ? PdfLayoutMode.bookViewNoCover
              : PdfLayoutMode.bookView,
          label: t(
            mode.hasCoverPage
                ? 'היפוך כיוון: התחלת הספר מימין (ללא עמוד ריק)'
                : 'היפוך כיוון: התחלת הספר משמאל (עם עמוד ריק)',
          ),
          icon: FluentIcons.arrow_swap_24_regular,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => AppPopupMenuButton<PdfLayoutMode>(
    tooltip: translate?.call(tooltip) ?? tooltip,
    iconData: iconOf(mode),
    icon: Icon(iconOf(mode)),
    position: PopupMenuPosition.under,
    enabled: enabled,
    initialValue: mode,
    onSelected: (selected) {
      if (selected != mode) onSelected(selected);
    },
    entries: entriesFor(
      mode,
      bookViewUnavailable: bookViewUnavailable,
      reversible: reversible,
      translate: translate,
    ),
  );
}

/// [BookLayoutMenuButton] כפעולת סרגל; בתפריט "..." הוא תת-תפריט.
ActionButtonData buildBookLayoutAction({
  required PdfLayoutMode mode,
  required ValueChanged<PdfLayoutMode> onSelected,
  required bool compact,
  bool enabled = true,
  bool reversible = true,
  String? bookViewUnavailable,
  String Function(String)? translate,
}) => ActionButtonData(
  widget: BookLayoutMenuButton(
    mode: mode,
    onSelected: onSelected,
    enabled: enabled,
    reversible: reversible,
    bookViewUnavailable: bookViewUnavailable,
    translate: translate,
  ),
  icon: BookLayoutMenuButton.iconOf(mode),
  tooltip:
      translate?.call(BookLayoutMenuButton.tooltip) ??
      BookLayoutMenuButton.tooltip,
  actionId: ToolbarActionId.bookLayout,
  submenuItems: [
    for (final entry in BookLayoutMenuButton.entriesFor(
      mode,
      bookViewUnavailable: bookViewUnavailable,
      reversible: reversible,
      translate: translate,
    ))
      ActionButtonData.simple(
        icon: entry.icon!,
        tooltip: entry.label,
        compact: compact,
        onPressed: enabled && entry.enabled
            ? () {
                if (entry.value != mode) onSelected(entry.value);
              }
            : null,
      ),
  ],
);
