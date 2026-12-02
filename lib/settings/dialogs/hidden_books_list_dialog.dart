import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/settings/dialogs/list_dialog_frame.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';

/// חלון הספרים והקטגוריות המוסתרים, עם ביטול הסתרה (issue #1448).
///
/// הרשימה בחלון נפרד ולא בגוף מסך ההגדרות: מספר ההסתרות אינו חסום, ורשימה
/// פנימית הייתה מאריכה את המסך בלי גבול.
///
/// מחזיר את הבחירה המעודכנת, או `null` כשלא השתנה דבר.
Future<HiddenLibrarySelection?> showHiddenBooksListDialog({
  required BuildContext context,
  required HiddenLibrarySelection hidden,
  required Map<String, String> titles,
  bool searchOnly = false,
}) {
  return showDialog<HiddenLibrarySelection>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => _HiddenBooksListDialog(
        hidden: hidden,
        titles: titles,
        searchOnly: searchOnly,
      ),
    ),
  );
}

class _HiddenBooksListDialog extends StatefulWidget {
  final HiddenLibrarySelection hidden;
  final bool searchOnly;

  /// מפתח ספר → כותרת. ספר שאינו בספרייה יוצג לפי המפתח הגולמי, כדי שאפשר
  /// יהיה להסיר גם הסתרה של ספר שנעלם.
  final Map<String, String> titles;

  const _HiddenBooksListDialog({
    required this.hidden,
    required this.titles,
    required this.searchOnly,
  });

  @override
  State<_HiddenBooksListDialog> createState() => _HiddenBooksListDialogState();
}

class _HiddenBooksListDialogState extends State<_HiddenBooksListDialog> {
  late Set<String> _bookKeys = {...widget.hidden.bookKeys};
  late Set<String> _categoryPaths = {...widget.hidden.categoryPaths};

  bool get _changed =>
      _bookKeys.length != widget.hidden.bookKeys.length ||
      _categoryPaths.length != widget.hidden.categoryPaths.length;

  HiddenLibrarySelection get _selection => HiddenLibrarySelection(
    bookKeys: _bookKeys,
    categoryPaths: _categoryPaths,
  );

  Future<void> _clearAll() async {
    final confirmed = await showWarningDialog(
      context: context,
      title: widget.searchOnly
          ? context.settingsText('לבטל את כל ההחרגות מחיפוש?')
          : context.settingsText('לבטל את כל ההסתרות?'),
      content: widget.searchOnly
          ? context.settingsText(
              'הספרים יחזרו לחיפוש לאחר עדכון האינדקס. ספרים שהוסתרו גם בנפרד יישארו מחוץ לחיפוש.',
            )
          : context.settingsText(
              'כל הספרים והקטגוריות המוסתרים יחזרו להיראות בממשק.',
            ),
      confirmText: context.settingsText('בטל הכול'),
    );
    if (confirmed != true) return;
    setState(() {
      _bookKeys = {};
      _categoryPaths = {};
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final entries = [
      for (final path in _categoryPaths.toList()..sort())
        (
          label: path,
          icon: FluentIcons.folder_24_regular,
          remove: () => setState(() => _categoryPaths.remove(path)),
        ),
      for (final key in _bookKeys.toList()..sort())
        (
          label: widget.titles[key] ?? key,
          icon: OtzariaIcons.book_24_regular,
          remove: () => setState(() => _bookKeys.remove(key)),
        ),
    ];

    Widget row(({String label, IconData icon, VoidCallback remove}) entry) =>
        ListTile(
          shape: Border(bottom: listDialogRowDivider(context)),
          leading: Icon(entry.icon, size: 20, color: cs.primary),
          // השם גלוי: רמז צף רק כשהוא נחתך.
          title: OverflowTooltipText(
            text: entry.label,
            style: TextStyle(
              fontSize: AppTokens.fontMD + 1,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
          // ברוחב טלפון הכפתור עם הטקסט היה מצמצם את שם הספר לכמה אותיות.
          trailing: WindowClass.of(context).isCompact
              ? IconButton(
                  tooltip: widget.searchOnly
                      ? context.settingsText('בטל החרגה מחיפוש')
                      : context.settingsText('בטל הסתרה'),
                  icon: const Icon(FluentIcons.eye_24_regular),
                  onPressed: entry.remove,
                )
              : ActionButton.ghost(
                  text: widget.searchOnly
                      ? context.settingsText('בטל החרגה מחיפוש')
                      : context.settingsText('בטל הסתרה'),
                  onPressed: entry.remove,
                ),
        );

    return AppDialogFrame(
      icon: FluentIcons.eye_off_24_regular,
      title: widget.searchOnly
          ? context.settingsText('בחירות החרגה מחיפוש')
          : context.settingsText('בחירות הסתרה ישירות'),
      trailing: ListDialogCounter('${entries.length}'),
      size: AppDialogSize.large,
      padding: AppTokens.dialogPadding.copyWith(top: 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: AppTokens.spaceSM),
          Text(
            widget.searchOnly
                ? context.settingsText(
                    'הרשימה מציגה בחירות ישירות. להסרת החרגה בירושה, בטלו את החרגת קטגוריית האב.',
                  )
                : context.settingsText(
                    'הרשימה מציגה בחירות ישירות. להסרת הסתרה בירושה, בטלו את הסתרת קטגוריית האב.',
                  ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppTokens.spaceMD),
          Flexible(
            child: entries.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: OtzariaEmptyState(
                      isCompact: true,
                      icon: FluentIcons.eye_24_regular,
                      title: widget.searchOnly
                          ? context.settingsText('אין בחירות החרגה מחיפוש')
                          : context.settingsText('אין בחירות הסתרה'),
                    ),
                  )
                : AppCard(
                    child: ListView.builder(
                      shrinkWrap: true,
                      // גובה שורה קבוע: קפיצת פס הגלילה לא בונה את כל השורות בדרך
                      prototypeItem: row(
                        (
                          label: '',
                          icon: FluentIcons.folder_24_regular,
                          remove: () {},
                        ),
                      ),
                      itemCount: entries.length,
                      itemBuilder: (_, i) => row(entries[i]),
                    ),
                  ),
          ),
          const SizedBox(height: AppTokens.spaceMD),
          Row(
            children: [
              // עוטף בשורה שנייה ברוחב טלפון במקום לגלוש.
              Expanded(
                child: Wrap(
                  spacing: AppTokens.spaceSM,
                  runSpacing: AppTokens.spaceSM,
                  children: [
                    ActionButton.recommended(
                      text: context.settingsText('שמור'),
                      onPressed: () => Navigator.of(
                        context,
                      ).pop(_changed ? _selection : null),
                    ),
                    if (entries.isNotEmpty)
                      ActionButton.warning(
                        text: context.settingsText('בטל הכול'),
                        onPressed: _clearAll,
                      ),
                  ],
                ),
              ),
              ActionButton.neutral(
                text: context.settingsText('סגור'),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
