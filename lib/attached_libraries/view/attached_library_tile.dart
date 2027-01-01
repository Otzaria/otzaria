import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_status.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_library_update_service.dart';
import 'package:otzaria/attached_libraries/view/attached_library_update_view.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

class AttachedLibraryTile extends StatelessWidget {
  const AttachedLibraryTile({
    super.key,
    required this.library,
    required this.duplicateOf,
    required this.placement,
    required this.isLoading,
    required this.linksTooLarge,
    required this.linksBuilding,
    required this.linksIncomplete,
    required this.onRebuildLinks,
    required this.enabled,
    required this.update,
    required this.onCheckUpdate,
    required this.onInstallUpdate,
    required this.onCancelUpdate,
    required this.onInstallFull,
    required this.onPlacementChanged,
    required this.onMenu,
  });

  final AttachedLibrary library;

  /// כשהמסד מסומן כפול: המסד המוצג שמחזיק באותו מזהה.
  final AttachedLibrary? duplicateOf;
  final ({String separateLabel, String mergeLabel, double sideBySideWidth})?
  placement;
  final bool isLoading;
  final bool linksTooLarge;

  /// אינדקס הקישורים נבנה כעת; עד הסיום המפרשים של המסד אינם מוצגים.
  final bool linksBuilding;

  /// הבנייה הקודמת נקטעה, והאינדקס החלקי אינו מוגש עד שבונים מחדש.
  final bool linksIncomplete;
  final VoidCallback onRebuildLinks;
  final bool enabled;
  final AttachedUpdateStatus update;
  final VoidCallback onCheckUpdate;
  final void Function(AttachedUpdateOffer offer) onInstallUpdate;
  final VoidCallback onCancelUpdate;
  final void Function(AttachedUpdateOffer offer) onInstallFull;
  final ValueChanged<AttachedLibraryPlacement> onPlacementChanged;
  final void Function(BuildContext anchor) onMenu;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placement = this.placement;
    return SettingsActionTile(
      // הבורר לצד הכותרת, כמו בשורות שמעליו; כשהתוויות המלאות לא משאירות
      // מקום לכותרת ולתגיות — מתחתיה.
      columnBelowWidth: placement?.sideBySideWidth ?? 620,
      icon: library.hidden
          ? OtzariaIcons.library_database_24_regular
          : OtzariaIcons.library_database_24_filled,
      iconColor: library.isOk && !library.hidden
          ? cs.primary
          : cs.onSurfaceVariant,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            [
              library.displayName,
              context.settingsText(
                '{count} ספרים',
                args: {'count': library.bookCount},
              ),
              if (library.hidden) context.settingsText('מוסתר'),
            ].join('  •  '),
            style: AppTextStyles.settingTitle,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              _statusChip(context),
              // במסד רשמי מקור העדכון קבוע בקוד: אין נעיצה ואין אי-התאמה להציג.
              if (library.isOfficial)
                const OfficialLibraryChip()
              else if (library.isOk)
                AttachedUpdateSourceChip(library: library),
              if (library.isOk && library.rootFolder != null)
                MetaChip(
                  size: MetaChipSize.small,
                  icon: FluentIcons.folder_24_regular,
                  label: context.settingsText(
                    'בתיקייה "{folder}"',
                    args: {'folder': library.rootFolder!},
                  ),
                ),
              if (library.isOk)
                for (final capability in library.capabilities)
                  MetaChip(
                    size: MetaChipSize.small,
                    label: _capabilityLabel(context, capability),
                  ),
              if (linksTooLarge)
                MetaChip(
                  size: MetaChipSize.small,
                  tone: MetaChipTone.error,
                  label: context.settingsText(
                    'הקישורים החיצוניים לא נטענו — יותר מדי שורות',
                  ),
                ),
              if (linksBuilding)
                MetaChip(
                  size: MetaChipSize.small,
                  label: context.settingsText(
                    'בונה אינדקס קישורים — המפרשים של המסד יופיעו בסיום',
                  ),
                ),
              if (library.isOk && linksIncomplete && !linksBuilding)
                MetaChip(
                  size: MetaChipSize.small,
                  tone: MetaChipTone.error,
                  label: context.settingsText(
                    'אינדקס הקישורים לא הושלם — המפרשים של המסד אינם מוצגים',
                  ),
                ),
            ],
          ),
          if (library.isOk && linksIncomplete && !linksBuilding) ...[
            const SizedBox(height: 4),
            ActionButton.neutral(
              onPressed: enabled ? onRebuildLinks : null,
              text: context.settingsText('בנה אינדקס מחדש'),
            ),
          ],
          if (AttachedLibraryUpdateService.isEligible(library)) ...[
            const SizedBox(height: 4),
            AttachedLibraryUpdateRow(
              status: update,
              onCheck: onCheckUpdate,
              onInstall: onInstallUpdate,
              onCancel: onCancelUpdate,
              onInstallFull: library.official != null ? onInstallFull : null,
            ),
          ],
        ],
      ),
      subtitle: Text(
        library.path,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.end,
        style: AppTextStyles.settingSubtitle.copyWith(
          color: cs.onSurfaceVariant,
        ),
      ),
      pinnedTrailing: Builder(
        builder: (anchor) => IconButton(
          icon: const Icon(
            FluentIcons.more_vertical_24_regular,
            size: AppTokens.iconSM,
          ),
          onPressed: enabled ? () => onMenu(anchor) : null,
          tooltip: context.settingsText('אפשרויות'),
        ),
      ),
      actions: [
        if (placement != null)
          IgnorePointer(
            ignoring: !enabled,
            child: AppSegmentedControl<AttachedLibraryPlacement>(
              currentValue: library.placement,
              onChanged: onPlacementChanged,
              maxLabelLines: 2,
              options: [
                SegmentOption(
                  value: AttachedLibraryPlacement.separateRoot,
                  label: placement.separateLabel,
                  shortLabel: context.settingsText('בנפרד'),
                  icon: FluentIcons.folder_24_regular,
                ),
                SegmentOption(
                  value: AttachedLibraryPlacement.mergeIntoLibrary,
                  label: placement.mergeLabel,
                  shortLabel: context.settingsText('ממוזג'),
                  icon: FluentIcons.merge_24_regular,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _statusChip(BuildContext context) {
    final (label, tone) = switch (library.status) {
      AttachedLibraryStatus.ok => (
        context.settingsText('זמין'),
        MetaChipTone.primary,
      ),
      AttachedLibraryStatus.unreachable when isLoading => (
        context.settingsText('נטען'),
        MetaChipTone.neutral,
      ),
      AttachedLibraryStatus.unreachable => (
        context.settingsText('לא זמין'),
        MetaChipTone.neutral,
      ),
      AttachedLibraryStatus.duplicateSlug => (
        context.settingsText('מזהה כפול'),
        MetaChipTone.error,
      ),
      AttachedLibraryStatus.invalid => (
        _problemLabel(context, library.problem),
        MetaChipTone.error,
      ),
    };
    final holder = duplicateOf;
    return MetaChip(
      size: MetaChipSize.small,
      tone: tone,
      label: label,
      tooltip: holder == null
          ? null
          : context.settingsText(
              'יש לו אותו מזהה כמו המסד "{name}", ולכן ספריו אינם מוצגים. '
              'אם אלה שתי ספריות שונות, צור לשנייה מזהה חדש בכלי שבנה אותה '
              'ובנה אותה מחדש',
              args: {'name': holder.displayName},
            ),
    );
  }

  static String _problemLabel(
    BuildContext context,
    AttachedLibraryProblem? problem,
  ) => switch (problem) {
    AttachedLibraryProblem.notSqlite => context.settingsText(
      'אינו מסד SQLite',
    ),
    AttachedLibraryProblem.pendingJournal => context.settingsText(
      'פתוח בתוכנה אחרת',
    ),
    AttachedLibraryProblem.noBooks => context.settingsText('אין טבלת ספרים'),
    _ => context.settingsText('לא ניתן לפתוח'),
  };

  static String _capabilityLabel(
    BuildContext context,
    AttachedLibraryCapability capability,
  ) => switch (capability) {
    AttachedLibraryCapability.categories => context.settingsText('קטגוריות'),
    AttachedLibraryCapability.toc => context.settingsText('תוכן עניינים'),
    AttachedLibraryCapability.links => context.settingsText('קישורים'),
    AttachedLibraryCapability.altToc => context.settingsText('כותרות'),
    AttachedLibraryCapability.versions => context.settingsText('גרסאות'),
    AttachedLibraryCapability.authors => context.settingsText('מחברים'),
    AttachedLibraryCapability.generations => context.settingsText('דורות'),
    AttachedLibraryCapability.acronyms => context.settingsText('ראשי תיבות'),
    AttachedLibraryCapability.lineRef => context.settingsText('הפניות'),
    AttachedLibraryCapability.defaultCommentators => context.settingsText(
      'מפרשי ברירת מחדל',
    ),
    AttachedLibraryCapability.externalLinks => context.settingsText(
      'קישורים לספרים אחרים',
    ),
  };
}
