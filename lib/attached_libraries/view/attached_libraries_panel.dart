import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_status.dart';
import 'package:otzaria/attached_libraries/models/official_attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/external_link_repository.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_library_update_service.dart';
import 'package:otzaria/attached_libraries/repository/update/official_offline_package.dart'
    show offlineArchiveNameOf;
import 'package:otzaria/attached_libraries/view/attached_library_update_view.dart';
import 'package:otzaria/attached_libraries/view/external_link_index_tile.dart';
import 'package:otzaria/attached_libraries/view/official_library_offer_tile.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/empty_library/services/library_package/package_folder.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:path/path.dart' as p;

/// כרטיס "מסדי ספרים אישיים" בהגדרות הספרייה: צירוף קובצי מסד בפורמט
/// seforim.db, תיקיות מסדים, וניהול כל מסד מצורף.
class AttachedLibrariesPanel extends StatefulWidget {
  /// האם אפשר לקשר קובץ במקומו ולהוסיף תיקיות. במובייל הקובץ תמיד מועתק.
  final bool supportsLinking;

  const AttachedLibrariesPanel({super.key, required this.supportsLinking});

  @override
  State<AttachedLibrariesPanel> createState() => _AttachedLibrariesPanelState();
}

class _AttachedLibrariesPanelState extends State<AttachedLibrariesPanel> {
  final _repository = AttachedLibrariesRepository.instance;
  final _links = ExternalLinkRepository.instance;

  @override
  void initState() {
    super.initState();
    context.read<AttachedLibrariesBloc>()
      ..add(const LoadAttachedLibraries())
      ..add(const CheckOfficialLibraries());
    _repository.loadingPaths.addListener(_rebuild);
    _links.tooLargeSlugs.addListener(_rebuild);
    _links.buildingSlugs.addListener(_rebuild);
    _links.incompleteSlugs.addListener(_rebuild);
  }

  @override
  void dispose() {
    _repository.loadingPaths.removeListener(_rebuild);
    _links.tooLargeSlugs.removeListener(_rebuild);
    _links.buildingSlugs.removeListener(_rebuild);
    _links.incompleteSlugs.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _importFile({bool packageOnly = false}) async {
    final bloc = context.read<AttachedLibrariesBloc>();
    final dialogTitle = context.settingsText(
      packageOnly ? 'בחר חבילת מסד רשמי' : 'בחר קובץ מסד ספרים',
    );
    final isAndroid = Platform.isAndroid;
    final filterExtensions = widget.supportsLinking && !packageOnly;
    final selected = await withFilePickerOwner(
      context,
      (picker) async {
        if (isAndroid) {
          // חלקי חבילה שנבחרים ב-SAF עשויים להישמר בתיקיות נפרדות.
          return picker.pickFiles(type: FileType.any, dialogTitle: dialogTitle);
        }
        final file = await picker.pickFile(
          type: filterExtensions ? FileType.custom : FileType.any,
          allowedExtensions: filterExtensions
              ? const ['db', 'zst', 'part-000', 'json']
              : null,
          dialogTitle: dialogTitle,
          windowsOptions: modalWindowsOptions(context),
          linuxOptions: kModalLinuxOptions,
        );
        return [?file];
      },
      directoryPurpose: packageOnly
          ? 'attached-library.import-package'
          : 'attached-library.import-database',
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    final first = selected.first;
    final name = offlineArchiveNameOf(first.name);
    if (!packageOnly &&
        !OfficialAttachedLibraries.catalog.any(
          (entry) => entry.isActive && entry.offlinePackageName == name,
        )) {
      if (selected.length != 1) {
        UiSnack.showError(SettingsMessages.officialPackageNotPackage);
      } else if (first.path case final String path) {
        bloc.add(ImportAttachedLibraryFile(path));
      }
      return;
    }

    if (isAndroid) {
      final paths = {
        for (final file in selected)
          if (file.path case final String path) file.name: path,
      };
      if (paths.length != selected.length ||
          selected.any((file) => offlineArchiveNameOf(file.name) != name)) {
        UiSnack.showError(SettingsMessages.officialPackageNotPackage);
        return;
      }
      bloc.add(
        ImportOfficialLibraryPackage(
          SelectedPackageFolder(paths, displayName: name),
          name,
        ),
      );
      return;
    }
    if (first.path case final String path) {
      bloc.add(
        ImportOfficialLibraryPackage(
          DirectoryPackageFolder(p.dirname(path)),
          name,
          selectedName: first.name,
        ),
      );
    }
  }

  Future<void> _importOfficialPackage() => _importFile(packageOnly: true);

  Future<void> _addFolder() async {
    final bloc = context.read<AttachedLibrariesBloc>();
    final path = await withFilePickerOwner(
      context,
      (picker) => picker.getDirectoryPath(
        windowsOptions: modalWindowsOptions(context),
        linuxOptions: kModalLinuxOptions,
      ),
      directoryPurpose: 'attached-library.add-folder',
    );
    if (path != null) bloc.add(AddAttachedLibraryFolder(path));
  }

  Future<void> _removeFolder(String folder) async {
    final bloc = context.read<AttachedLibrariesBloc>();
    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('להסיר את תיקיית המסדים?'),
      content: context.settingsText(
        'המסדים שבתיקייה "{name}" יוסרו מהספרייה. הקבצים עצמם לא יימחקו.',
        args: {'name': p.basename(folder)},
      ),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('הסר'),
    );
    if (confirmed == true) bloc.add(RemoveAttachedLibraryFolder(folder));
  }

  Future<void> _remove(AttachedLibrary library) async {
    final bloc = context.read<AttachedLibrariesBloc>();
    final isCopy = library.mode == AttachedLibraryMode.copy;
    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('להסיר את המסד?'),
      content: isCopy
          ? context.settingsText(
              'המסד "{name}" יוסר מהספרייה, והעותק שלו בתוכנה יימחק.',
              args: {'name': library.displayName},
            )
          : context.settingsText(
              'המסד "{name}" יוסר מהספרייה. הקובץ עצמו לא יימחק.',
              args: {'name': library.displayName},
            ),
      subtitle: isCopy
          ? context.settingsText('שים לב שלא ניתן לבטל פעולה זו')
          : null,
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('הסר'),
    );
    if (confirmed == true) bloc.add(RemoveAttachedLibrary(library));
  }

  Future<void> _install(
    AttachedLibrary library,
    AttachedUpdateOffer offer, {
    bool forceFull = false,
  }) async {
    final bloc = context.read<AttachedLibrariesBloc>();
    final shown = forceFull
        ? offer.withPlannedDownloadSize(offer.manifest.full.compressedSize)
        : offer;
    if (await confirmAttachedUpdate(context, library, shown)) {
      bloc.add(InstallAttachedLibraryUpdate(library, forceFull: forceFull));
    }
  }

  Future<void> _copyPath(String path) async {
    await Clipboard.setData(ClipboardData(text: path));
    UiSnack.showSuccess(SettingsMessages.pathCopied);
  }

  Future<void> _showFolderMenu(BuildContext anchor, String folder) async {
    final selected = await _showMenu(anchor, [
      AppMenuEntry(
        value: _MenuAction.copyPath,
        label: context.settingsText('העתק נתיב'),
        icon: FluentIcons.copy_24_regular,
      ),
      AppMenuEntry(
        value: _MenuAction.remove,
        label: context.settingsText('הסר תיקייה'),
        icon: FluentIcons.delete_24_regular,
        isDestructive: true,
      ),
    ]);
    switch (selected) {
      case _MenuAction.copyPath:
        await _copyPath(folder);
      case _MenuAction.remove:
        await _removeFolder(folder);
      default:
        break;
    }
  }

  Future<void> _showLibraryMenu(
    BuildContext anchor,
    AttachedLibrary library,
    int index,
    int count,
  ) async {
    final bloc = context.read<AttachedLibrariesBloc>();
    final selected = await _showMenu(anchor, [
      AppMenuEntry(
        value: _MenuAction.toggleHidden,
        label: library.hidden
            ? context.settingsText('הצג בספרייה')
            : context.settingsText('הסתר מהספרייה'),
        icon: library.hidden
            ? FluentIcons.eye_24_regular
            : FluentIcons.eye_off_24_regular,
      ),
      AppMenuEntry(
        value: _MenuAction.moveUp,
        label: context.settingsText('הזז למעלה'),
        icon: FluentIcons.arrow_up_24_regular,
        enabled: index > 0,
      ),
      AppMenuEntry(
        value: _MenuAction.moveDown,
        label: context.settingsText('הזז למטה'),
        icon: FluentIcons.arrow_down_24_regular,
        enabled: index < count - 1,
      ),
      if (library.official != null)
        AppMenuEntry(
          value: _MenuAction.importPackage,
          label: context.settingsText('עדכון מקובץ'),
          icon: FluentIcons.folder_open_24_regular,
        ),
      AppMenuEntry(
        value: _MenuAction.release,
        label: context.settingsText('שחרר קובץ'),
        icon: FluentIcons.lock_open_24_regular,
      ),
      AppMenuEntry(
        value: _MenuAction.copyPath,
        label: context.settingsText('העתק נתיב'),
        icon: FluentIcons.copy_24_regular,
      ),
      if (library.isImported)
        AppMenuEntry(
          value: _MenuAction.remove,
          label: context.settingsText('הסר מסד'),
          icon: FluentIcons.delete_24_regular,
          isDestructive: true,
        ),
    ]);
    switch (selected) {
      case _MenuAction.toggleHidden:
        bloc.add(SetAttachedLibraryHidden(library, !library.hidden));
      case _MenuAction.moveUp:
        bloc.add(MoveAttachedLibrary(library, -1));
      case _MenuAction.moveDown:
        bloc.add(MoveAttachedLibrary(library, 1));
      case _MenuAction.importPackage:
        await _importOfficialPackage();
      case _MenuAction.release:
        bloc.add(ReleaseAttachedLibrary(library));
      case _MenuAction.copyPath:
        await _copyPath(library.path);
      case _MenuAction.remove:
        await _remove(library);
      case null:
        break;
    }
  }

  Future<_MenuAction?> _showMenu(
    BuildContext anchor,
    List<AppMenuEntry<_MenuAction>> entries,
  ) {
    return showAnchoredAppMenu<_MenuAction>(
      context: context,
      anchorContext: anchor,
      itemsBuilder: (metrics) => [
        for (final entry in entries)
          buildAppPopupMenuItem<_MenuAction>(context, entry, metrics, null),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AttachedLibrariesBloc, AttachedLibrariesState>(
      listenWhen: (previous, current) =>
          current.notice != null && current.notice != previous.notice,
      listener: (context, state) {
        final notice = state.notice!;
        final attached = notice.attached;
        if (attached?.updateSource != null) {
          showAttachedSummaryDialog(context, attached!);
          return;
        }
        notice.isError
            ? UiSnack.showError(notice.text)
            : UiSnack.show(notice.text);
      },
      builder: (context, state) {
        final libraries = state.libraries;
        late final separateLabel = context.settingsText(
          'בנפרד ב׳ספרים אישיים׳',
        );
        late final mergeLabel = context.settingsText('מיזוג לעץ הספרייה הכללי');
        late final placement = (
          separateLabel: separateLabel,
          mergeLabel: mergeLabel,
          sideBySideWidth: _placementSideBySideWidth(context, [
            separateLabel,
            mergeLabel,
          ]),
        );
        return SettingsCard(
          cardId: 'library.attached_libraries',
          title: context.settingsText('מסדי ספרים אישיים'),
          subtitle: widget.supportsLinking
              ? context.settingsText(
                  'צירוף קובצי מסד בפורמט של ספריית אוצריא. הספרים נקראים '
                  'ישירות מהמסד, והקובץ עצמו אינו משתנה.',
                )
              : context.settingsText(
                  'צירוף קובצי מסד בפורמט של ספריית אוצריא. הקובץ שנבחר '
                  'מועתק לאחסון התוכנה.',
                ),
          children: [
            _buildActionsTile(context, state),
            ..._buildOfficialOffers(context, state),
            for (final folder in state.folders) _buildFolderTile(folder),
            for (var i = 0; i < libraries.length; i++)
              _AttachedLibraryTile(
                library: libraries[i],
                duplicateOf:
                    libraries[i].status == AttachedLibraryStatus.duplicateSlug
                    ? libraries
                          .where(
                            (other) =>
                                other.slug == libraries[i].slug &&
                                other.status == AttachedLibraryStatus.ok,
                          )
                          .firstOrNull
                    : null,
                placement: libraries[i].isOk && libraries[i].rootFolder == null
                    ? placement
                    : null,
                isLoading: _repository.isLoading(libraries[i]),
                linksTooLarge: _links.tooLargeSlugs.value.contains(
                  libraries[i].slug,
                ),
                linksBuilding: _links.buildingSlugs.value.contains(
                  libraries[i].slug,
                ),
                linksIncomplete: _links.incompleteSlugs.value.contains(
                  libraries[i].slug,
                ),
                onRebuildLinks: () async {
                  if (await confirmLinkIndexRebuild(context)) {
                    _links.requestRebuild(libraries[i].slug);
                  }
                },
                enabled: !state.isBusy,
                update: state.updateOf(libraries[i]),
                onCheckUpdate: () => context.read<AttachedLibrariesBloc>().add(
                  CheckAttachedLibraryUpdate(libraries[i]),
                ),
                onInstallUpdate: (offer) => _install(libraries[i], offer),
                onInstallFull: (offer) =>
                    _install(libraries[i], offer, forceFull: true),
                onCancelUpdate: () => context.read<AttachedLibrariesBloc>().add(
                  CancelAttachedLibraryUpdate(libraries[i]),
                ),
                onPlacementChanged: (placement) => context
                    .read<AttachedLibrariesBloc>()
                    .add(SetAttachedLibraryPlacement(libraries[i], placement)),
                onMenu: (anchor) =>
                    _showLibraryMenu(anchor, libraries[i], i, libraries.length),
              ),
          ],
        );
      },
    );
  }

  /// רוחב לתוויות המלאות, לאייקונים ולריווח (64 לכל מקטע), ולכותרת,
  /// לתגיות ולתפריט (360).
  static double _placementSideBySideWidth(
    BuildContext context,
    List<String> labels,
  ) {
    final theme = Theme.of(context);
    final style =
        theme.segmentedButtonTheme.style?.textStyle?.resolve(const {}) ??
        theme.textTheme.labelLarge;
    var width = 360.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      width += painter.width + 64;
      painter.dispose();
    }
    return width;
  }

  Widget _buildActionsTile(BuildContext context, AttachedLibrariesState state) {
    final count = state.libraries.length;
    return SettingsActionTile.text(
      icon: OtzariaIcons.library_database_24_regular,
      title: context.settingsText('צירוף מסד'),
      subtitle: count == 0
          ? context.settingsText('לא צורפו מסדים')
          : context.settingsText('{count} מסדים', args: {'count': count}),
      actions: [
        IconButton(
          icon: const Icon(FluentIcons.arrow_clockwise_24_regular),
          onPressed: state.isBusy
              ? null
              : () => context.read<AttachedLibrariesBloc>().add(
                  const RescanAttachedLibraries(),
                ),
          tooltip: context.settingsText('בדוק מחדש את המסדים'),
        ),
        if (widget.supportsLinking)
          ActionButton.neutral(
            text: context.settingsText('הוסף תיקיית מסדים'),
            icon: FluentIcons.folder_add_24_regular,
            onPressed: state.isBusy ? null : _addFolder,
          ),
        ActionButton.recommended(
          // בדסקטופ הקובץ רק מצורף ונקרא במקומו (המקור חייב להישאר), ולכן
          // "הוסף". במובייל הוא מועתק לתיקיית התוכנה והמקור אפשר למחוק — "ייבא".
          text: context.settingsText(
            widget.supportsLinking ? 'הוסף קובץ מסד' : 'ייבא קובץ מסד',
          ),
          icon: FluentIcons.database_arrow_down_20_regular,
          onPressed: state.isBusy ? null : _importFile,
          isLoading: state.isBusy,
        ),
      ],
    );
  }

  List<Widget> _buildOfficialOffers(
    BuildContext context,
    AttachedLibrariesState state,
  ) {
    final bloc = context.read<AttachedLibrariesBloc>();
    final declined = [
      for (final entry in state.officialOffers)
        if (state.publishedOfficial.contains(entry.libraryId) &&
            state.declinedOfficial.contains(entry.libraryId))
          entry,
    ];
    return [
      for (final entry in state.shownOfficialOffers)
        OfficialLibraryOfferTile(
          entry: entry,
          status: state.officialUpdateOf(entry.libraryId),
          onDownload: () => bloc.add(InstallOfficialLibrary(entry)),
          onCancel: () => bloc.add(CancelOfficialLibrary(entry.libraryId)),
          onRetry: () => bloc.add(const CheckOfficialLibraries()),
          onImportPackage: _importOfficialPackage,
          onDecline: () => bloc.add(
            SetOfficialLibraryDeclined(entry.libraryId, declined: true),
          ),
        ),
      if (declined.isNotEmpty)
        DeclinedOfficialLibrariesTile(
          entries: declined,
          onShow: (entry) => bloc.add(
            SetOfficialLibraryDeclined(entry.libraryId, declined: false),
          ),
        ),
    ];
  }

  Widget _buildFolderTile(String folder) {
    return SettingsActionTile.path(
      icon: FluentIcons.folder_24_regular,
      title: context.settingsText('תיקיית מסדים'),
      path: folder,
      placeholder: '',
      pinnedTrailing: Builder(
        builder: (anchor) => IconButton(
          icon: const Icon(
            FluentIcons.more_vertical_24_regular,
            size: AppTokens.iconSM,
          ),
          onPressed: () => _showFolderMenu(anchor, folder),
          tooltip: context.settingsText('אפשרויות'),
        ),
      ),
    );
  }
}

enum _MenuAction {
  toggleHidden,
  moveUp,
  moveDown,
  importPackage,
  release,
  copyPath,
  remove,
}

class _AttachedLibraryTile extends StatelessWidget {
  const _AttachedLibraryTile({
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
            child: ExcludeFocus(
              excluding: !enabled,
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

/// ברירת המחדל לפי הפלטפורמה: קישור במחשב, העתקה במובייל.
bool get attachedLibrariesSupportLinking =>
    !(Platform.isAndroid || Platform.isIOS);
