import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_export.dart';
import 'package:otzaria/marker/view/marker_navigation.dart';
import 'package:otzaria/marker/view/widgets/marker_color_dot.dart';
import 'package:otzaria/marker/view/widgets/marker_dialogs.dart';
import 'package:otzaria/marker/view/widgets/marker_marked_text.dart';
import 'package:otzaria/marker/view/widgets/marker_note_view.dart';
import 'package:otzaria/marker/view/widgets/marker_range_editor.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

enum _TileAction {
  open,
  note,
  deleteNote,
  range,
  tags,
  favorite,
  copy,
  delete,
}

/// שורה ברשימת המרקר. לחיצה פותחת את הספר במקום הסימון; Enter עושה אותו
/// דבר מהמקלדת.
class MarkerTile extends StatelessWidget {
  final MarkerHighlight mark;
  final MarkerPalette palette;
  final bool selecting;
  final bool selected;
  final bool focused;
  final ValueChanged<String> onToggleSelected;

  const MarkerTile({
    super.key,
    required this.mark,
    required this.palette,
    required this.selecting,
    required this.selected,
    required this.focused,
    required this.onToggleSelected,
  });

  @override
  Widget build(BuildContext context) {
    final color = palette.colorById(mark.colorId);
    final swatch = Color(color?.argb ?? MarkerColor.argbOf(mark.colorHex));
    final place = [mark.bookTitle, ?mark.ref].where((s) => s.isNotEmpty);
    final needsRepair = mark.status.needsRepair;
    return GestureDetector(
      onLongPress: () => onToggleSelected(mark.id),
      child: AppCard(
        margin: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceSM,
          vertical: AppTokens.spaceXS,
        ),
        padding: AppTokens.cardPadding,
        selected: selected,
        active: focused,
        onTap: selecting
            ? () => onToggleSelected(mark.id)
            : () => openMarkInBook(context, mark),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // פס בצבע הסימון לכל גובה התוכן.
              Container(
                width: AppTokens.spaceXS,
                decoration: BoxDecoration(
                  color: swatch,
                  borderRadius: AppTokens.borderRadiusAll,
                ),
              ),
              const SizedBox(width: AppTokens.spaceSM),
              if (selecting)
                Align(
                  alignment: AlignmentDirectional.topCenter,
                  child: Checkbox(
                    value: selected,
                    semanticLabel: 'בחירת הסימון',
                    onChanged: (_) => onToggleSelected(mark.id),
                  ),
                ),
              Expanded(child: _content(context, color, needsRepair, place)),
              // בבחירה מרובה הכרטיס כולו בוחר; הכפתורים רק היו מצרים אותו.
              if (!selecting) ...[
                const SizedBox(width: AppTokens.spaceSM),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIconButton(
                      size: AppIconButtonSize.small,
                      tooltip: mark.favorite
                          ? 'הסרה מהמועדפים'
                          : 'הוספה למועדפים',
                      isSelected: mark.favorite,
                      onPressed: () => MarkerActions.instance.setFavorite([
                        mark.id,
                      ], !mark.favorite),
                      icon: const Icon(FluentIcons.star_24_regular),
                      selectedIcon: const Icon(FluentIcons.star_24_filled),
                    ),
                    AppPopupMenuButton<Object>(
                      tooltip: 'פעולות',
                      iconData: FluentIcons.more_vertical_24_regular,
                      onSelected: (value) => _onSelected(context, value),
                      entries: _menuEntries(),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    MarkerColor? color,
    bool needsRepair,
    Iterable<String> place,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (needsRepair) ...[
              Tooltip(
                message: mark.status == MarkerAnchorStatus.failed
                    ? 'הטקסט המסומן לא נמצא בספר. פתח את הספר וסמן אותו מחדש.'
                    : 'מקום הסימון אינו ודאי. פתח את הספר כדי לבדוק אותו.',
                child: Icon(
                  FluentIcons.warning_24_regular,
                  size: AppTokens.iconSM,
                  color: cs.error,
                  semanticLabel: 'דורש תיקון',
                ),
              ),
              const SizedBox(width: AppTokens.spaceXS),
            ],
            Expanded(
              child: Text(
                place.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: cs.primary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceXS),
        MarkerMarkedText(
          mark,
          maxLines: 3,
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.4),
        ),
        if (mark.hasNote)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: AppTokens.spaceSM),
            padding: const EdgeInsets.symmetric(
              horizontal: AppTokens.spaceSMD,
              vertical: AppTokens.spaceSM,
            ),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: AppTokens.borderRadiusAll,
            ),
            constraints: const BoxConstraints(maxHeight: _notePreviewHeight),
            // בלי גבול גובה העורך מתכווץ לתוכן; הכרטיס חותך הערה ארוכה.
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: IgnorePointer(
                child: MarkerNoteView(
                  mark: mark,
                  maxChars: 400,
                  textStyle: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: AppTokens.spaceSM),
        Wrap(
          spacing: AppTokens.spaceSM,
          runSpacing: AppTokens.spaceXS,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (color != null)
              MetaChip(
                label: color.label,
                icon: FluentIcons.color_24_regular,
                size: MetaChipSize.small,
              ),
            MetaChip(
              label: markerDateLabel(mark.createdAt),
              icon: OtzariaIcons.calendar_24_regular,
              size: MetaChipSize.small,
            ),
            if (mark.pdf)
              const MetaChip(
                label: 'PDF',
                icon: OtzariaIcons.document_pdf_24_regular,
                size: MetaChipSize.small,
              ),
            for (final tag in mark.tags)
              MetaChip(
                label: tag,
                icon: FluentIcons.tag_24_regular,
                size: MetaChipSize.small,
              ),
          ],
        ),
      ],
    );
  }

  List<AppMenuEntry<Object>> _menuEntries() => [
    const AppMenuEntry(
      value: _TileAction.open,
      label: 'פתיחה בספר',
      icon: FluentIcons.book_open_24_regular,
    ),
    for (final color in palette.menuColors)
      AppMenuEntry(
        value: color,
        label: 'צבע: ${color.label}',
        labelWidget: MarkerColorLabel(
          color: Color(color.argb),
          label: 'צבע: ${color.label}',
          current: color.id == mark.colorId,
        ),
      ),
    AppMenuEntry(
      value: _TileAction.note,
      label: mark.hasNote ? 'עריכת הערה' : 'הוספת הערה',
      icon: mark.hasNote
          ? FluentIcons.note_edit_24_regular
          : FluentIcons.note_add_24_regular,
    ),
    if (mark.hasNote)
      const AppMenuEntry(
        value: _TileAction.deleteNote,
        label: 'מחיקת ההערה',
        icon: FluentIcons.delete_24_regular,
      ),
    const AppMenuEntry(
      value: _TileAction.range,
      label: 'שינוי המיקום…',
      icon: FluentIcons.arrow_autofit_width_24_regular,
    ),
    const AppMenuEntry(
      value: _TileAction.tags,
      label: 'תגיות…',
      icon: FluentIcons.tag_24_regular,
    ),
    AppMenuEntry(
      value: _TileAction.favorite,
      label: mark.favorite ? 'הסרה מהמועדפים' : 'הוספה למועדפים',
      icon: mark.favorite
          ? FluentIcons.star_off_24_regular
          : FluentIcons.star_24_regular,
    ),
    const AppMenuEntry(
      value: _TileAction.copy,
      label: 'העתקה עם מראה מקום',
      icon: FluentIcons.copy_24_regular,
    ),
    const AppMenuEntry(
      value: _TileAction.delete,
      label: 'מחיקת הסימון',
      icon: FluentIcons.eraser_24_regular,
      isDestructive: true,
    ),
  ];

  /// גובה תצוגת ההערה בכרטיס; הערה ארוכה נחתכת.
  static const double _notePreviewHeight = 140;

  void _onSelected(BuildContext context, Object value) {
    final actions = MarkerActions.instance;
    switch (value) {
      case MarkerColor color:
        actions.recolor([mark.id], color);
      case _TileAction.open:
        openMarkInBook(context, mark);
      case _TileAction.note:
        editMarkerNote(context, mark);
      case _TileAction.deleteNote:
        deleteMarkerNote(context, mark);
      case _TileAction.range:
        editMarkerRangeFromBook(context, mark);
      case _TileAction.tags:
        editMarkerTags(context, mark);
      case _TileAction.favorite:
        actions.setFavorite([mark.id], !mark.favorite);
      case _TileAction.copy:
        actions.copy(mark);
      case _TileAction.delete:
        actions.remove([mark.id]);
    }
  }
}
