import 'package:flutter/material.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/bookmarks/utils/bookmark_location.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/lists/compact_row_edit.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// הספרים הפתוחים במיקומם הנוכחי, והשם המוצע לסימנייה המרוכזת שלהם.
typedef GroupBookmarkDraft = ({List<Bookmark> entries, String suggestedName});

/// אוסף את מיקומי כל כרטיסיות הקריאה. null — אין ספרים פתוחים.
Future<GroupBookmarkDraft?> collectOpenBooks(TabsState tabsState) async {
  final entries = <Bookmark>[];
  final seenKeys = <String>{};
  Bookmark? activeEntry;
  for (final tab in tabsState.tabs) {
    for (final pane in leafPanes(tab)) {
      final bookmark = await bookmarkFromReadingTab(
        pane,
        useStoredPositionFallback: true,
      );
      if (bookmark == null) continue;
      // שני טאבים של אותו ספר באותו מיקום = רשומה אחת בקבוצה.
      final key =
          '${bookIdentity(bookmark.book)}|${bookmark.index}'
          '|${bookmark.targetKind.name}';
      if (!seenKeys.add(key)) continue;
      entries.add(bookmark);
      if (identical(tab, tabsState.currentTab)) {
        activeEntry ??= bookmark;
      }
    }
  }
  if (entries.isEmpty) return null;
  return (entries: entries, suggestedName: (activeEntry ?? entries.first).ref);
}

/// סימנייה מרוכזת חדשה בתחתית חלונית הסימניות: שם, ובחירת הספרים שיישמרו.
class GroupBookmarkForm extends StatefulWidget {
  const GroupBookmarkForm({
    super.key,
    required this.draft,
    required this.onSave,
    required this.onCancel,
  });

  final GroupBookmarkDraft draft;
  final void Function(String name, List<Bookmark> selected) onSave;
  final VoidCallback onCancel;

  @override
  State<GroupBookmarkForm> createState() => _GroupBookmarkFormState();
}

class _GroupBookmarkFormState extends State<GroupBookmarkForm> {
  final _name = CompactRowEdit();
  late final _selected = List.filled(widget.draft.entries.length, true);

  @override
  void initState() {
    super.initState();
    _name.start(widget.draft, widget.draft.suggestedName);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save(String name) => widget.onSave(
    name.isEmpty ? widget.draft.suggestedName : name,
    [
      for (final (i, entry) in widget.draft.entries.indexed)
        if (_selected[i]) entry,
    ],
  );

  @override
  Widget build(BuildContext context) {
    final entries = widget.draft.entries;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CompactRowEditor(
          edit: _name,
          label: 'שם הסימניה',
          onSubmit: _save,
          onCancel: widget.onCancel,
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 132),
          child: ListView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: entries.length,
            itemBuilder: (context, i) => CheckboxListTile(
              value: _selected[i],
              onChanged: (value) =>
                  setState(() => _selected[i] = value ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              visualDensity: VisualDensity.compact,
              secondary: entries[i].book is PdfBook
                  ? const Icon(OtzariaIcons.book_pdf_24_regular)
                  : null,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceSM,
              ),
              title: Text(
                entries[i].book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                bookmarkLocationSubtitle(entries[i]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
