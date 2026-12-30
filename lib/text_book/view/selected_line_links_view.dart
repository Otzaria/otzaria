import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/utils/link_anchor_regions.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/text_display/models/text_display_slot.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/text_book/widgets/text_book_state_builder.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';
import 'package:otzaria/text_book/utils/link_target_report.dart';

// העזרים הטהורים חיים עם הווידג'ט המשותף; מיוצאים מכאן כדי שצרכני
// כרטיסיית הטקסט (וטסטיה) ימשיכו לייבא אותם מנקודה אחת.
export 'package:otzaria/widgets/commentary/links_list_view.dart';

/// קישורים מבוססי-תווים (inline) מוצגים רק בתוך הטקסט, לא ברשימה.
/// `visibleLinks` כבר מסונן מקישורים תלויי-טקסט, ולכן אין כאן בדיקת סוג.
@visibleForTesting
List<Link> referenceLinksOf(TextBookLoaded state) => state.visibleLinks
    .where((link) => link.start == null && link.end == null)
    .toList();

/// מתאם ה-BLoC ל-[LinksListView]: מזין לרשימה המשותפת את קישורי הקטע הנראה,
/// את בחירת סוגי הקישורים ואת מצב התצוגה מתוך [TextBookBloc].
class SelectedLineLinksView extends StatelessWidget {
  final Function(OpenedTab) openBookCallback;
  final double fontSize;

  final SelectionSyncController? selectionSyncController;

  /// false כשהחלונית סגורה אך נשארת בעץ: גלילה בספר לא בונה בה את הרשימה.
  final bool isPaneOpen;

  const SelectedLineLinksView({
    super.key,
    required this.openBookCallback,
    required this.fontSize,
    this.selectionSyncController,
    this.isPaneOpen = true,
  });

  @override
  Widget build(BuildContext context) {
    return TextBookStateBuilder(
      // דילוג על טעינה מוקדמת שאינה משפיעה על הקישורים או על הבחירה.
      buildWhen: (previous, current) {
        if (!isPaneOpen) return false;
        if (previous is! TextBookLoaded || current is! TextBookLoaded) {
          return true;
        }
        return previous.visibleLinks != current.visibleLinks ||
            !identical(previous.links, current.links) ||
            previous.selectedLinkTypes != current.selectedLinkTypes ||
            _sectionSelectionChanged(previous, current) ||
            previous.fontSize != current.fontSize ||
            previous.commentaryDisplayProfile !=
                current.commentaryDisplayProfile ||
            previous.bodyDisplayProfile != current.bodyDisplayProfile ||
            previous.bookNotes != current.bookNotes ||
            _visibleAnchorContentChanged(previous, current) ||
            _copyProfile(previous) != _copyProfile(current);
      },
      builder: (context, built) {
        // בפתיחה ה-builder רץ עם המצב האחרון שעבר את buildWhen, שאולי התיישן.
        final latest = context.read<TextBookBloc>().state;
        final state = latest is TextBookLoaded ? latest : built;
        final links = referenceLinksOf(state);
        final priorities = sectionLinkPriorities(
          links,
          state,
          selection: linkAnchorSelection(
            state.selectedTextSectionIndex,
            state.selectedTextForNote,
            state.selectedTextStart,
          ),
        );
        return LinksListView(
          links: links,
          sectionLinks: priorities.sections,
          preferredLinks: priorities.preferred,
          personalNotesLoader: loadStoredPersonalNotes,
          reportActionForLink: (menuContext, link) =>
              ContextMenuUtils.linkTargetReportAction(
                context: menuContext,
                linkContext: linkTargetReportContextForText(state, link),
                fontSize: fontSize,
              ),
          chipSourceLinks: state.links,
          openBookTitle: state.book.title,
          selectedLinkTypes: state.selectedLinkTypes,
          onSelectedLinkTypesChanged: (types) =>
              context.read<TextBookBloc>().add(UpdateLinkTypeFilter(types)),
          openBookCallback: openBookCallback,
          fontSize: fontSize,
          displayProfile: state.commentaryDisplayProfile,
          copyDisplayProfile: _copyProfile(state),
          showAnchorMarkers: state.bodyDisplayProfile.showAnchorMarkers,
          selectionSyncController: selectionSyncController,
        );
      },
    );
  }

  static bool _sectionSelectionChanged(
    TextBookLoaded previous,
    TextBookLoaded current,
  ) =>
      (previous.selectedTextSectionIndex != current.selectedTextSectionIndex ||
          previous.selectedTextStart != current.selectedTextStart ||
          previous.selectedTextForNote != current.selectedTextForNote) &&
      (hasSectionMarkerAt(
            previous.content,
            previous.selectedTextSectionIndex,
          ) ||
          hasSectionMarkerAt(
            current.content,
            current.selectedTextSectionIndex,
          ));

  static bool _visibleAnchorContentChanged(
    TextBookLoaded previous,
    TextBookLoaded current,
  ) {
    if (previous.contentVersion == current.contentVersion) return false;
    return current.visibleLinks.any((link) {
      if (link.anchorEnd == null && link.anchorSpans.isEmpty) return false;
      final line = link.index1 - 1;
      return line >= 0 &&
          line < current.content.length &&
          (line >= previous.content.length ||
              previous.content[line] != current.content[line]);
    });
  }

  static TextDisplayProfile _copyProfile(TextBookLoaded state) =>
      state.displayProfile(
        target: TextTarget.commentary,
        channel: TextChannel.copy,
      );
}
