import 'package:flutter/material.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// גבולות בשורות המקור: ההתחלה נכללת, הסיום אינו נכלל; null הוא סוף הספר.
typedef SearchTitleRange = ({int start, int? end, String title});

/// null בביטול; רשומה עם range=null מסירה את ההגבלה במפורש.
Future<({SearchTitleRange? range})?> showSearchTitleRangeDialog(
  BuildContext context, {
  required String bookTitle,
  required List<TocEntry> tableOfContents,
  SearchTitleRange? initialRange,
}) => showDialogUntilTornDown<({SearchTitleRange? range})>(
  context: context,
  builder: settingsDialogBuilder(
    context,
    (_) => SearchTitleRangeDialog(
      bookTitle: bookTitle,
      tableOfContents: tableOfContents,
      initialRange: initialRange,
    ),
  ),
);

class SearchTitleRangeDialog extends StatefulWidget {
  const SearchTitleRangeDialog({
    super.key,
    required this.bookTitle,
    required this.tableOfContents,
    this.initialRange,
  });

  final String bookTitle;
  final List<TocEntry> tableOfContents;
  final SearchTitleRange? initialRange;

  @override
  State<SearchTitleRangeDialog> createState() => _SearchTitleRangeDialogState();
}

class _SearchTitleRangeDialogState extends State<SearchTitleRangeDialog> {
  // ערך תפריט נפרד מ-null, שבו AppDropdownField מסמן ביטול בחירה.
  static const _bookEnd = -1;
  late int _start = widget.initialRange?.start ?? 0;
  late int _end = widget.initialRange?.end ?? _bookEnd;
  late final _headings = <int, String>{
    for (final entry in flattenToc(widget.tableOfContents))
      if (entry.index > 0 && entry.text.trim().isNotEmpty)
        entry.index: entry.fullText,
  };
  final _labelCounts = <String, int>{};

  @override
  void initState() {
    super.initState();
    for (final title in _headings.values) {
      _labelCounts.update(title, (count) => count + 1, ifAbsent: () => 1);
    }
  }

  bool get _valid => _end == _bookEnd || _end > _start;

  String _label(int index) {
    if (index == 0) return context.settingsText('תחילת הספר');
    if (index == _bookEnd) return context.settingsText('סוף הספר');
    final heading = _headings[index]!;
    // הנתיב מבחין בין כותרות מקוננות; שורה מבחינה בין שמות זהים באותו נתיב.
    return _labelCounts[heading]! > 1
        ? context.settingsText(
            '{title} (שורה {line})',
            args: {'title': heading, 'line': index + 1},
          )
        : heading;
  }

  void _apply() {
    if (!_valid) return;
    final range = _start == 0 && _end == _bookEnd
        ? null
        : (
            start: _start,
            end: _end == _bookEnd ? null : _end,
            title: context.settingsText(
              '{start} עד {end}',
              args: {'start': _label(_start), 'end': _label(_end)},
            ),
          );
    Navigator.of(context).pop((range: range));
  }

  @override
  Widget build(BuildContext context) {
    final indices = _headings.keys.toList()..sort();
    return AppDialogFrame(
      title: context.settingsText('טווח כותרות לחיפוש'),
      subtitle: widget.bookTitle,
      subtitleMaxLines: 1,
      icon: OtzariaIcons.text_bullet_list_24_regular,
      size: AppDialogSize.medium,
      scrollable: true,
      onConfirm: _valid ? _apply : null,
      actions: [
        ActionButton.ghost(
          text: context.settingsText('כל הספר'),
          onPressed: () => Navigator.of(context).pop((range: null)),
        ),
        ActionButton.neutral(
          text: context.settingsText('ביטול'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        ActionButton.recommended(
          text: context.settingsText('החל טווח'),
          onPressed: _valid ? _apply : null,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.settingsText(
              'החיפוש מתחיל בכותרת הראשונה ומסתיים לפני כותרת הסיום.',
            ),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppTokens.spaceLG),
          AppDropdownField<int>(
            key: const ValueKey('search-range-start'),
            value: _start,
            enableSearch: true,
            decoration: InputDecoration(
              labelText: context.settingsText('מכותרת (כולל)'),
              hintText: context.settingsText('חיפוש כותרת'),
            ),
            entries: [
              for (final index in [0, ...indices])
                AppMenuEntry(value: index, label: _label(index)),
            ],
            onSelected: (value) => setState(() => _start = value!),
          ),
          const SizedBox(height: AppTokens.spaceLG),
          AppDropdownField<int>(
            key: const ValueKey('search-range-end'),
            value: _end,
            enableSearch: true,
            decoration: InputDecoration(
              labelText: context.settingsText('עד כותרת (לא כולל)'),
              hintText: context.settingsText('חיפוש כותרת'),
            ),
            entries: [
              for (final index in [...indices, _bookEnd])
                AppMenuEntry(value: index, label: _label(index)),
            ],
            onSelected: (value) => setState(() => _end = value!),
          ),
          if (!_valid) ...[
            const SizedBox(height: AppTokens.spaceSM),
            Text(
              context.settingsText(
                'כותרת הסיום חייבת להיות אחרי כותרת ההתחלה.',
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
