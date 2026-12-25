import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/settings/dialogs/list_dialog_frame.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/utils/calendar_days.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/lists/list_search_match.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

enum NotesExportMode {
  all,
  byBook,
  byDateRange,
  manual,
}

class NotesExportSelection {
  final List<PersonalNote> notes;
  final String description;

  const NotesExportSelection({required this.notes, required this.description});
}

class PersonalNotesExportDialog extends StatefulWidget {
  final List<PersonalNote> allNotes;

  /// כותרת הדיאלוג — מאפשר להבחין בין מסלול הגיבוי לייצוא הטקסט.
  final String title;

  /// טקסט כפתור האישור.
  final String confirmText;

  const PersonalNotesExportDialog({
    super.key,
    required this.allNotes,
    this.title = 'ייצוא הערות',
    this.confirmText = 'ייצא',
  });

  @override
  State<PersonalNotesExportDialog> createState() =>
      _PersonalNotesExportDialogState();
}

/// שורה ברשימת הבחירה: ספר (לפי ספר) או הערה (בחירה ידנית).
class _Row {
  _Row(
    this.id,
    this.title,
    this.subtitle, {
    required this.bookTitle,
    this.content = '',
  });

  final String id;
  final String title;
  final String subtitle;
  final String bookTitle;
  final String content;

  // נבנים רק כשמחפשים.
  late final key = ListSearchKey(title, bookTitle: bookTitle);
  late final contentLower = content.toLowerCase();
}

class _PersonalNotesExportDialogState extends State<PersonalNotesExportDialog> {
  NotesExportMode _mode = NotesExportMode.all;
  final Set<String> _selectedBooks = {};
  DateTimeRange? _dateRange;
  List<PersonalNote> _dateRangeNotes = const [];
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _manualSelection = {};

  /// נבנות פעם אחת: כותרות, ספירות ומפתחות חיפוש אינם משתנים בזמן הדיאלוג.
  late final List<_Row> _bookRows = () {
    final counts = <String, int>{};
    for (final note in widget.allNotes) {
      counts[note.bookId] = (counts[note.bookId] ?? 0) + 1;
    }
    return [
      for (final MapEntry(key: bookId, value: count) in counts.entries)
        _Row(
          bookId,
          personalNotesBookDisplayTitle(bookId),
          count == 1 ? 'הערה אחת' : '$count הערות',
          bookTitle: personalNotesBookDisplayTitle(bookId),
        ),
    ]..sort((a, b) => a.title.compareTo(b.title));
  }();

  late final List<_Row> _noteRows = [
    for (final note in widget.allNotes) _noteRow(note),
  ];

  String? _shownQuery;
  List<_Row> _shown = const [];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  static _Row _noteRow(PersonalNote note) {
    final bookTitle = personalNotesBookDisplayTitle(note.bookId);
    final location = note.displayTitle?.trim();
    final title = location == null || location.isEmpty || location == bookTitle
        ? bookTitle
        : '$bookTitle — $location';
    return _Row(
      note.id,
      title,
      note.contentPlain,
      bookTitle: bookTitle,
      content: note.contentPlain,
    );
  }

  List<_Row> get _rows =>
      _mode == NotesExportMode.byBook ? _bookRows : _noteRows;

  Set<String> get _selected =>
      _mode == NotesExportMode.byBook ? _selectedBooks : _manualSelection;

  /// מסונן מחדש רק כשהשאילתה משתנה, לא בכל סימון.
  List<_Row> _shownRows() {
    final raw = _searchController.text.trim();
    final cacheKey = '${_mode.name}\u0000$raw';
    if (cacheKey == _shownQuery) return _shown;
    _shownQuery = cacheKey;
    if (raw.isEmpty) return _shown = _rows;
    final query = ListSearchQuery(raw);
    return _shown = [
      for (final row in _rows)
        if (listSearchRank(query, row.key) != null ||
            row.contentLower.contains(query.rawLower))
          row,
    ];
  }

  bool get _canSubmit => switch (_mode) {
    NotesExportMode.all => widget.allNotes.isNotEmpty,
    NotesExportMode.byBook => _selectedBooks.isNotEmpty,
    NotesExportMode.byDateRange => _dateRangeNotes.isNotEmpty,
    NotesExportMode.manual => _manualSelection.isNotEmpty,
  };

  void _submit() {
    final selection = _buildSelection();
    Navigator.of(context).pop(selection);
  }

  NotesExportSelection _buildSelection() {
    final notes = widget.allNotes;
    switch (_mode) {
      case NotesExportMode.all:
        return NotesExportSelection(notes: notes, description: 'כל ההערות');
      case NotesExportMode.byBook:
        final titles = [
          for (final row in _bookRows)
            if (_selectedBooks.contains(row.id)) row.title,
        ];
        return NotesExportSelection(
          notes: notes
              .where((note) => _selectedBooks.contains(note.bookId))
              .toList(),
          description: switch (titles.length) {
            1 => 'הערות לספר ${titles.single}',
            <= 5 => 'הערות לספרים: ${titles.join(', ')}',
            final count => 'הערות ל-$count ספרים',
          },
        );
      case NotesExportMode.byDateRange:
        return NotesExportSelection(
          notes: _dateRangeNotes,
          description:
              'הערות בתאריכים ${_dateRange!.start.toIso8601String()} - ${_dateRange!.end.toIso8601String()}',
        );
      case NotesExportMode.manual:
        final result = notes
            .where((note) => _manualSelection.contains(note.id))
            .toList();
        return NotesExportSelection(
          notes: result,
          description: 'בחירה ידנית (${result.length})',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppDialogFrame(
      title: widget.title,
      icon: OtzariaIcons.note_export_24_regular,
      size: AppDialogSize.medium,
      actions: [
        ActionButton.neutral(
          onPressed: () => Navigator.of(context).pop(),
          text: 'ביטול',
        ),
        ActionButton.recommended(
          onPressed: _canSubmit ? _submit : null,
          text: widget.confirmText,
        ),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppSegmentedControl<NotesExportMode>(
              options: [
                for (final mode in NotesExportMode.values)
                  SegmentOption(value: mode, label: _labelForMode(mode)),
              ],
              currentValue: _mode,
              expandToFillWidth: true,
              onChanged: (mode) => setState(() {
                _mode = mode;
                _searchController.clear();
              }),
            ),
            const SizedBox(height: AppTokens.spaceMD),
            if (_mode == NotesExportMode.byDateRange)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _dateRange == null
                      ? 'בחר טווח תאריכים'
                      : '${_dateRange!.start.toString().split(' ').first} - ${_dateRange!.end.toString().split(' ').first}',
                ),
                trailing: const Icon(OtzariaIcons.calendar_24_regular),
                onTap: () async {
                  final picked = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now().add(const Duration(days: 365)),
                  );
                  if (picked == null || !mounted) return;
                  final start = DateUtils.dateOnly(picked.start);
                  final endExclusive = addCalendarDays(picked.end, 1);
                  final selectedNotes = widget.allNotes
                      .where(
                        (note) =>
                            !note.updatedAt.isBefore(start) &&
                            note.updatedAt.isBefore(endExclusive),
                      )
                      .toList();
                  setState(() {
                    _dateRange = picked;
                    _dateRangeNotes = selectedNotes;
                  });
                },
              ),
            if (_mode == NotesExportMode.byBook ||
                _mode == NotesExportMode.manual)
              ..._buildCheckList(context),
          ],
        ),
      ),
    );
  }

  /// רשימה עם חיפוש ותיבות סימון — משותפת ל"לפי ספר" ול"בחירה ידנית".
  List<Widget> _buildCheckList(BuildContext context) {
    final shown = _shownRows();
    final selected = _selected;
    final filtered = _searchController.text.trim().isNotEmpty;
    final allShownSelected =
        selected.length >= shown.length &&
        (!filtered || shown.every((row) => selected.contains(row.id)));
    return [
      RtlTextField(
        controller: _searchController,
        decoration: InputDecoration(
          labelText: _mode == NotesExportMode.byBook
              ? 'חיפוש ספרים'
              : 'חיפוש הערות',
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: AppTokens.spaceSM),
      Wrap(
        spacing: AppTokens.spaceSM,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('${selected.length} נבחרו'),
          ActionButton.ghost(
            icon: FluentIcons.checkbox_checked_24_regular,
            text: filtered ? 'בחר את המוצגים' : 'בחר הכל',
            onPressed: allShownSelected
                ? null
                : () => setState(
                    () => selected.addAll(shown.map((row) => row.id)),
                  ),
          ),
          ActionButton.ghost(
            icon: FluentIcons.arrow_reset_24_regular,
            text: 'נקה הכל',
            onPressed: selected.isEmpty ? null : () => setState(selected.clear),
          ),
        ],
      ),
      const SizedBox(height: AppTokens.spaceSM),
      SizedBox(
        height: 240,
        child: AppCard(
          child: ListView.builder(
            itemCount: shown.length,
            itemBuilder: (context, index) {
              final row = shown[index];
              return CheckboxListTile(
                shape: Border(bottom: listDialogRowDivider(context)),
                value: selected.contains(row.id),
                title: Text(row.title),
                subtitle: Text(
                  row.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onChanged: (value) => setState(
                  () => value == true
                      ? selected.add(row.id)
                      : selected.remove(row.id),
                ),
              );
            },
          ),
        ),
      ),
    ];
  }

  String _labelForMode(NotesExportMode mode) {
    switch (mode) {
      case NotesExportMode.all:
        return 'הכל';
      case NotesExportMode.byBook:
        return 'לפי ספר';
      case NotesExportMode.byDateRange:
        return 'טווח זמן';
      case NotesExportMode.manual:
        return 'בחירה ידנית';
    }
  }
}
