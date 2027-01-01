import 'dart:async';

import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/book_common/view/commentator_links_preview.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

/// מציג פתיחת חלונית כשיש בחירה, בלי מפרשים inline או טאב מפרשים פעיל.
bool shouldShowOpenCommentatorsPaneEntry({
  required bool hasSelectedCommentators,
  required bool showCommentaryAsExpansionTiles,
  required bool isCommentatorsTabActive,
}) {
  return hasSelectedCommentators &&
      !showCommentaryAsExpansionTiles &&
      !isCommentatorsTabActive;
}

/// מאפשר בחירה מרובה גם כשהבחירה ריקה, אם טאב המפרשים אינו פעיל.
bool shouldShowSelectCommentatorsEntry({
  required bool hasOpenCommentatorsPaneWithFilterCallback,
  required bool isCommentatorsTabActive,
}) {
  return hasOpenCommentatorsPaneWithFilterCallback && !isCommentatorsTabActive;
}

/// מוסר את הבחירה המלאה; [isAdding] מציין שכדאי לפתוח את חלונית המפרשים.
typedef CommentatorsSelectionChanged = void Function(
  List<String> commentators, {
  required bool isAdding,
});

/// מגשרת בין לחיצות שנקלטו לפני שמיקרו־משימות ה־BLoC רצות.
class CommentatorsMenuSelection {
  CommentatorsMenuSelection(this._live, {this.onSelectionAdjusted});

  final Iterable<String> Function() _live;
  final VoidCallback? onSelectionAdjusted;
  Set<String>? _pending;

  Iterable<String> get current => _pending ?? _live();

  void record(Iterable<String> commentators) {
    if (_pending == null) {
      scheduleMicrotask(() {
        final requested = _pending;
        _pending = null;
        // התפריט נבנה מהבקשה. מרעננים אם ה־BLoC החיל בחירה אחרת.
        if (onSelectionAdjusted case final notify?) {
          Timer.run(() {
            if (!setEquals(requested, _live().toSet())) notify();
          });
        }
      });
    }
    _pending = commentators.toSet();
  }
}

/// בונה תפריט למפרשי הפסקה או העמוד; הקבוצות מסוננות למפרשים הזמינים.
/// [getActiveCommentators] נקרא גם בלחיצה, כדי לשמר בחירה שנטענה אחרי הפתיחה.
/// [onCommentatorPicked] מקבל את המפרש הבודד שנבחר, כדי לגלול אליו בחלונית.
/// [previewLinksByCommentator] — קטעי כל מפרש; ריחוף על שמו מציג אותם בלי
/// לשנות את הבחירה, ולחיצה ממשיכה להוסיף אותו. לחיצה על כותרת קטע בהצצה
/// פותחת את ספר המפרש בקטע דרך [onOpenLink], כמו בתפריט הקישורים (#8054).
/// [displayProfile] ו-
/// [maxFontSize] מעצבים את ההצצה כמו חלונית המפרשים ולא גדולה מהטקסט.
/// [previewNotes] — הערות הפסקה, להצצה בריחוף על "הערות" (#7926), בהגנת
/// [notesProtection] של הספר. [reportActionForLink] — "דווח על יעד הקישור"
/// לכל קטע בהצצה (#8494).
List<AppContextMenuEntry> buildCommentatorsContextMenuChildren({
  required Iterable<String> Function() getActiveCommentators,
  required List<String> availableCommentators,
  required List<CommentatorGroup> commentatorGroups,
  required CommentatorsSelectionChanged onCommentatorsChanged,
  VoidCallback? onOpenPane,
  VoidCallback? onSelectMultiple,
  ValueChanged<String>? onCommentatorPicked,
  BookSortOrder sortOrder = BookSortOrder.catalog,
  Map<String, List<Link>> previewLinksByCommentator = const {},
  ValueChanged<Link>? onOpenLink,
  List<BookNoteWithSource> previewNotes = const [],
  BookProtection notesProtection = BookProtection.none,
  TextDisplayProfile? displayProfile,
  double? maxFontSize,
  bool linksLoading = false,
  String showAllLabel = 'הצג את כל המפרשים על פסקה זו',
  bool keepPaneEntriesWithoutCommentators = false,
  VoidCallback? Function(Link link)? reportActionForLink,
}) {
  final orderedGroups = orderCommentatorGroups(commentatorGroups, sortOrder);
  final activeSet = getActiveCommentators().toSet();
  final availableSet = availableCommentators.toSet();
  final allActive = activeSet.containsAll(availableCommentators);

  AppContextMenuEntry buildItem(String title) {
    final isActive = activeSet.contains(title);
    final previewLinks = previewLinksByCommentator[title];
    void pick() {
      // לחיצה על מפרש פעיל רק פותחת את החלונית; הסרה נעשית בחלונית הסינון.
      final updated = getActiveCommentators().toSet()..add(title);
      onCommentatorsChanged(updated.toList(), isAdding: true);
      onCommentatorPicked?.call(title);
    }

    return AppContextMenuEntry(
      label: title,
      isSelected: isActive,
      keepOpen: true,
      onTap: pick,
      hoverPreviewBuilder: title == kNotesCommentatorTitle
          ? previewNotes.isEmpty
                ? null
                : (context) => CommentatorNotesPreview(
                    notes: previewNotes,
                    protection: notesProtection,
                    displayProfile: displayProfile,
                    maxFontSize: maxFontSize,
                    onOpen: pick,
                  )
          : previewLinks == null || previewLinks.isEmpty
          ? null
          : (context) => CommentatorLinksPreview(
              links: previewLinks,
              reportActionForLink: reportActionForLink,
              displayProfile: displayProfile,
              maxFontSize: maxFontSize,
              onOpen: onOpenLink,
            ),
    );
  }

  List<AppContextMenuEntry> buildGroup(CommentatorGroup group) {
    final commentators = group.commentators
        .where(availableSet.contains)
        .toSet();
    if (commentators.isEmpty) return const <AppContextMenuEntry>[];
    final groupActive = commentators.every(activeSet.contains);
    return [
      AppContextMenuEntry(
        label: 'הצג את כל ${group.title}',
        isSelected: groupActive,
        keepOpen: true,
        onTap: () {
          final updated = getActiveCommentators().toSet();
          final isRemoving = updated.containsAll(commentators);
          if (isRemoving) {
            updated.removeAll(commentators);
          } else {
            updated.addAll(commentators);
          }
          onCommentatorsChanged(updated.toList(), isAdding: !isRemoving);
        },
      ),
      ...commentators.map(buildItem),
    ];
  }

  final paneEntries = <AppContextMenuEntry>[
    if (onOpenPane != null)
      AppContextMenuEntry(
        label: 'פתח את חלונית המפרשים',
        icon: FluentIcons.panel_right_24_regular,
        isHighlighted: true,
        onTap: onOpenPane,
      ),
    if (onSelectMultiple != null)
      AppContextMenuEntry(
        label: 'בחר מפרשים מרובים',
        icon: FluentIcons.filter_24_regular,
        isHighlighted: true,
        onTap: onSelectMultiple,
      ),
  ];

  if (availableCommentators.isEmpty) {
    if (linksLoading) {
      return const [AppContextMenuEntry(label: 'טוען מפרשים…', enabled: false)];
    }
    return keepPaneEntriesWithoutCommentators
        ? paneEntries
        : const <AppContextMenuEntry>[];
  }

  final entries = <AppContextMenuEntry>[
    ...paneEntries,
    if (paneEntries.isNotEmpty) const AppContextMenuEntry.divider(),
    AppContextMenuEntry(
      label: showAllLabel,
      isSelected: allActive,
      keepOpen: true,
      // בחירות מפסקאות או עמודים אחרים נשמרות.
      onTap: () {
        final updated = getActiveCommentators().toSet();
        final isRemoving = updated.containsAll(availableSet);
        if (isRemoving) {
          updated.removeAll(availableSet);
        } else {
          updated.addAll(availableSet);
        }
        onCommentatorsChanged(updated.toList(), isAdding: !isRemoving);
      },
    ),
  ];

  // הקבוצות מגיעות מה-BLoC כשהן כבר ממוינות לפי דורות; מפריד מתווסף רק לפני
  // קבוצה שיש בה מפרשים, כדי שקבוצה ריקה באמצע לא תדביק שתי קבוצות זו לזו.
  for (final group in orderedGroups) {
    final items = buildGroup(group);
    if (items.isEmpty) continue;
    entries.add(const AppContextMenuEntry.divider());
    entries.addAll(items);
  }

  // מפרשים ללא קבוצה מוצגים גם בזמן שהקבוצות עדיין נטענות.
  final grouped = {
    for (final group in orderedGroups) ...group.commentators,
  };
  final ungrouped = availableCommentators.where((c) => !grouped.contains(c));
  if (ungrouped.isNotEmpty) {
    entries.add(const AppContextMenuEntry.divider());
    entries.addAll(ungrouped.map(buildItem));
  }

  return entries;
}

/// מציג פתיחת חלונית קישורים כשיש קישורים והטאב אינו פעיל.
bool shouldShowOpenLinksPaneEntry({
  required bool hasLinks,
  required bool isLinksTabActive,
}) {
  return hasLinks && !isLinksTabActive;
}
