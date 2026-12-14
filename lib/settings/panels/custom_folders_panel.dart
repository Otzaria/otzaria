import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:file_picker/file_picker.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';

import 'dart:async';
import 'dart:io';

import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/settings/panels/user_import_files_dialog.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/widgets/dialogs/zip_extraction_progress_dialog.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/settings/widgets/personal_books_storage_note.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/open_in_file_manager.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// סיווג הרכב הקבצים בתיקייה מותאמת אישית — קובע אילו אפשרויות אחסון
/// רלוונטיות ואילו הסברים להציג למשתמש.
enum _FolderContentKind {
  /// אין קבצים נתמכים בתיקייה.
  empty,

  /// רק קבצי טקסט (TXT) — ניתן לשמור כעותק עצמאי בתוכנה.
  textOnly,

  /// רק קבצים שאינם טקסט (PDF, Word, EPUB, ODT…) — נקראים תמיד מהקבצים.
  binaryOnly,

  /// גם טקסט וגם קבצים שאינם טקסט — רק הטקסט יישמר כעותק עצמאי.
  mixed,
}

/// Widget להוספה וניהול תיקיות מותאמות אישית
class CustomFoldersPanel extends StatefulWidget {
  /// שורת הגדרה נוספת השייכת לאותו כרטיס (למשל מיזוג ספרים אישיים לעץ הספרייה),
  /// מועברת מהטאב הראשי כי היא תלויה ב-bloc אחר.
  final Widget? mergeToggle;

  const CustomFoldersPanel({super.key, this.mergeToggle});

  @override
  State<CustomFoldersPanel> createState() => _CustomFoldersPanelState();
}

class _CustomFoldersPanelState extends State<CustomFoldersPanel> {
  bool _isExpanded = false;

  /// תוצאות סיווג הרכב הקבצים לכל תיקייה (לפי נתיב). מתמלא בעצלתיים
  /// כשהרשימה נפתחת, כדי לא לסרוק תיקיות שאינן מוצגות.
  final Map<String, _FolderContentKind> _folderKinds = {};
  final Set<String> _scanningFolders = {};

  // מאזין לתור הגלובלי כדי שהכפתורים ייחסמו גם כשמסלול אחר (כגון file_sync)
  // כותב ל-DB באמצעות אותו תור.
  void _onQueueBusyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    DatabaseLibraryProvider.operationQueue.busyCount.addListener(
      _onQueueBusyChanged,
    );
  }

  @override
  void dispose() {
    DatabaseLibraryProvider.operationQueue.busyCount.removeListener(
      _onQueueBusyChanged,
    );
    super.dispose();
  }

  /// סורק את התיקייה (רק לפי סיומות, לא קורא תוכן) ומסווג את הרכב הקבצים.
  /// הסריקה אסינכרונית ולא חוסמת את ה-UI, ועוצרת מוקדם ברגע שהתגלה גם
  /// טקסט וגם קובץ בינארי (כלומר "מעורב").
  Future<_FolderContentKind> _classifyFolder(String path) async {
    var hasText = false;
    var hasBinary = false;
    try {
      final dir = Directory(path);
      if (!await dir.exists()) return _FolderContentKind.empty;
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final format = documentFormatFromExtension(entity.path);
        if (format == null || !format.isProductionSupported) continue;
        if (format.requiresConversion || !format.isTextual) {
          hasBinary = true;
        } else {
          hasText = true;
        }
        if (hasText && hasBinary) break;
      }
    } catch (_) {
      return _FolderContentKind.empty;
    }
    if (hasText && hasBinary) return _FolderContentKind.mixed;
    if (hasText) return _FolderContentKind.textOnly;
    if (hasBinary) return _FolderContentKind.binaryOnly;
    return _FolderContentKind.empty;
  }

  /// מתחיל סריקת סיווג לתיקייה אם טרם נסרקה. בטוח לקריאה חוזרת.
  void _ensureFolderClassified(String path) {
    if (_folderKinds.containsKey(path) || _scanningFolders.contains(path)) {
      return;
    }
    _scanningFolders.add(path);
    _classifyFolder(path).then((kind) {
      if (!mounted) return;
      setState(() {
        _folderKinds[path] = kind;
        _scanningFolders.remove(path);
      });
    });
  }

  Future<void> _addFolder() async {
    final bloc = context.read<CustomFoldersBloc>();
    final path = await withFilePickerOwner(
      context,
      (picker) => picker.getDirectoryPath(
        windowsOptions: modalWindowsOptions(context),
        linuxOptions: kModalLinuxOptions,
      ),
      directoryPurpose: 'custom-folders.add-folder',
    );
    if (path == null) return;

    final dir = Directory(path);
    if (!await dir.exists()) {
      if (!mounted) return;
      UiSnack.showError(SettingsMessages.folderNotFound);
      return;
    }

    bool zipExtracted = false;
    String? extractedFileName;

    final zipFiles = dir
        .listSync()
        .where(
          (entity) =>
              entity is File && entity.path.toLowerCase().endsWith('.zip'),
        )
        .cast<File>()
        .toList();

    if (zipFiles.isNotEmpty) {
      if (!mounted) return;
      await ZipExtractionProgressDialog.showAndExtract(
        context: context,
        path: path,
        onSuccess: (result) {
          if (result.successfullyExtracted) {
            zipExtracted = true;
            extractedFileName = result.extractedFileName;
          }
        },
        onError: (msg) => UiSnack.showError(msg),
      );
    }

    bloc.add(AddCustomFolder(path));
    // אין צורך לאפס כאן את הסיווג — ה-listener מאפס את כל הקאש בסיום
    // הסריקה (כולל חילוץ ZIP ששינה את הרכב הקבצים).

    String msg = SettingsMessages.folderAdded(
      path.split(Platform.pathSeparator).last,
    );
    if (zipExtracted && extractedFileName != null) {
      msg += '\n${SettingsMessages.fileExtracted(extractedFileName)}';
    }
    UiSnack.show(msg, duration: const Duration(seconds: 9));
  }

  Future<void> _removeFolder(CustomFolder folder) async {
    final bloc = context.read<CustomFoldersBloc>();
    final confirmed = await showConfirmationDialog(
      context: context,
      title: context.settingsText('להסיר את התיקייה?'),
      icon: FluentIcons.delete_24_regular,
      content: context.settingsText(
        'האם להסיר את התיקייה "{name}" מהספרייה?\n'
        'הספרים יוסרו מהתוכנה, אך הקבצים המקוריים בדיסק לא יימחקו.',
        args: {'name': folder.name},
      ),
      confirmText: context.settingsText('הסר'),
      isDangerous: false,
    );
    if (confirmed != true || !mounted) return;

    // הסרת תיקייה תמיד מוחקת את ספריה מהתוכנה — גם אם תוכנם נשמר כעותק
    // עצמאי וגם אם הם מוגדרים לקריאה ישירה מהקבצים. ה-prune שרץ ברענון
    // ימחק אותם בכל מקרה, ולכן אין משמעות ל"השארה" שלהם ב-DB.
    bloc.add(RemoveCustomFolder(folder, deleteFromDb: true));
  }

  /// מחליף את מצב האחסון של התיקייה: עותק עצמאי בתוכנה (true) או קריאה
  /// ישירה מהקבצים (false).
  Future<void> _setStorageMode(CustomFolder folder, bool toDatabase) async {
    final bloc = context.read<CustomFoldersBloc>();
    if (toDatabase) {
      final confirmed = await showConfirmationDialog(
        context: context,
        title: context.settingsText('שמירת עותק עצמאי בתוכנה'),
        icon: OtzariaIcons.library_folder_24_regular,
        content: context.settingsText(
          'עותק של תוכן הספרים יישמר בתוך התוכנה, כך שהם יעבדו גם '
          'אם הקבצים המקוריים יוזזו או יימחקו.\n'
          'הקבצים המקוריים יישארו במקומם.\n\n'
          'שים לב: אם תערוך קובץ בעתיד, יהיה עליך ללחוץ "סרוק מחדש" '
          'כדי שהשינוי יתעדכן.\n\n'
          'האם להמשיך?',
        ),
        isDangerous: false,
      );
      if (confirmed != true || !mounted) return;
    }
    bloc.add(ToggleAddToDatabase(folder, toDatabase));
  }

  /// קובע אם התיקייה תמוזג לעץ הספרייה. `null` = לפי ההגדרה הגלובלית.
  void _setMergeMode(CustomFolder folder, bool? value) {
    if (folder.mergeIntoLibrary == value) return;
    context.read<CustomFoldersBloc>().add(SetFolderMergeMode(folder, value));
  }

  /// תפריט אפשרויות לתיקייה — פתיחה במנהל הקבצים, העתקת נתיב והסרה.
  Future<void> _showFolderMenu(
    BuildContext anchorContext,
    CustomFolder folder,
  ) async {
    // נקרא בפתיחת התפריט ולא ב-build, כדי לשקף את המתג הגלובלי העדכני בלי
    // לקשור את הפאנל ל-SettingsBloc.
    final mergeDefault =
        Settings.getValue<bool>(
          SettingsRepository.keyMergeUserBooksIntoLibrary,
          defaultValue: false,
        ) ??
        false;
    final merge = folder.mergeIntoLibrary;
    AppMenuEntry<_FolderMenuAction> mergeEntry(
      _FolderMenuAction value,
      String label,
      bool isSelected,
    ) {
      return AppMenuEntry(
        value: value,
        label: label,
        reserveTrailingGap: true,
        trailing: isSelected
            ? const Icon(FluentIcons.checkmark_24_regular, size: 16)
            : null,
      );
    }

    final entries = <AppMenuEntry<_FolderMenuAction>>[
      mergeEntry(
        _FolderMenuAction.mergeDefault,
        mergeDefault
            ? context.settingsText('מיזוג לעץ הספרייה — כברירת המחדל (ממוזג)')
            : context.settingsText(
                'מיזוג לעץ הספרייה — כברירת המחדל (לא ממוזג)',
              ),
        merge == null,
      ),
      mergeEntry(
        _FolderMenuAction.mergeAlways,
        context.settingsText('תמיד למזג לעץ הספרייה'),
        merge == true,
      ),
      mergeEntry(
        _FolderMenuAction.mergeNever,
        context.settingsText('להציג תחת "ספרים אישיים"'),
        merge == false,
      ),
      AppMenuEntry(
        value: _FolderMenuAction.toggleHidden,
        label: folder.hidden
            ? context.settingsText('הצג בספרייה')
            : context.settingsText('הסתר מהספרייה'),
        icon: folder.hidden
            ? FluentIcons.eye_24_regular
            : FluentIcons.eye_off_24_regular,
      ),
      AppMenuEntry(
        value: _FolderMenuAction.openFolder,
        label: context.settingsText('פתח תיקייה'),
        icon: FluentIcons.folder_open_24_regular,
      ),
      AppMenuEntry(
        value: _FolderMenuAction.copyPath,
        label: context.settingsText('העתק נתיב'),
        icon: FluentIcons.copy_24_regular,
      ),
      AppMenuEntry(
        value: _FolderMenuAction.remove,
        label: context.settingsText('הסר תיקייה'),
        icon: FluentIcons.delete_24_regular,
        isDestructive: true,
      ),
    ];

    final selected = await showAnchoredAppMenu<_FolderMenuAction>(
      context: context,
      anchorContext: anchorContext,
      itemsBuilder: (m) => entries
          .map(
            (e) =>
                buildAppPopupMenuItem<_FolderMenuAction>(context, e, m, null),
          )
          .toList(),
    );

    if (selected == null || !mounted) return;

    switch (selected) {
      case _FolderMenuAction.mergeDefault:
        _setMergeMode(folder, null);
      case _FolderMenuAction.mergeAlways:
        _setMergeMode(folder, true);
      case _FolderMenuAction.mergeNever:
        _setMergeMode(folder, false);
      case _FolderMenuAction.toggleHidden:
        context.read<CustomFoldersBloc>().add(
          SetFolderHidden(folder, !folder.hidden),
        );
      case _FolderMenuAction.openFolder:
        unawaited(openInFileManager(folder.path));
      case _FolderMenuAction.copyPath:
        await Clipboard.setData(ClipboardData(text: folder.path));
        UiSnack.showSuccess(SettingsMessages.pathCopied);
      case _FolderMenuAction.remove:
        await _removeFolder(folder);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<CustomFoldersBloc, CustomFoldersState>(
      listenWhen: (prev, curr) =>
          (curr.message != null && curr.message != prev.message) ||
          (curr.error != null && curr.error != prev.error) ||
          (prev.isSyncing && !curr.isSyncing),
      listener: (context, state) {
        if (state.message != null) UiSnack.show(state.message!);
        if (state.error != null) UiSnack.showError(state.error!);
        if (!state.isSyncing) {
          // סריקה/סנכרון הסתיימו — ייתכן שתוכן התיקיות בדיסק השתנה (נוספו
          // או הוסרו קבצים). מאפסים את קאש סיווג סוגי הקבצים כדי שיחושב
          // מחדש, אחרת ה-UI עלול להציג מצב אחסון או הסבר מיושן.
          _folderKinds.clear();
          _scanningFolders.clear();
        }
      },
      builder: (context, state) {
        final folders = state.folders;
        final isSyncing =
            state.isSyncing || DatabaseLibraryProvider.operationQueue.isBusy;
        final folderDescription = context.settingsText(
          'הוסף תיקיות עם ספרים או קבצים, בהוספת/הסרת קבצים יש לסרוק את התיקיה מחדש.',
        );
        final storageNote = personalBooksStorageNote(context);
        return SettingsCard(
          cardId: 'library.custom_folders',
          title: context.settingsText('ספרים אישיים'),
          subtitle: '$folderDescription\n\n${storageNote.text}',
          subtitleEmphasis: storageNote.emphasis,
          children: [
            ExpandableCard(
              wrapInCard: false,
              isExpanded: _isExpanded && folders.isNotEmpty,
              header: ExpandableSettingsTile(
                icon: FluentIcons.folder_add_24_regular,
                title: context.settingsText('הוסף תיקייה'),
                subtitle: folders.isEmpty
                    ? context.settingsText('לחץ להוספת תיקיות אישיות')
                    : context.settingsText(
                        '{count} תיקיות',
                        args: {'count': folders.length},
                      ),
                // סריקה מחדש בשורה עצמה ולא בתוך הענף הסגור (#7053).
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (folders.isNotEmpty) ...[
                      _buildRescanButton(context, isSyncing),
                      const SizedBox(width: AppTokens.spaceSM),
                    ],
                    ActionButton.recommended(
                      text: context.settingsText('הוסף תיקייה'),
                      icon: FluentIcons.folder_add_24_regular,
                      onPressed: _addFolder,
                      isLoading: isSyncing,
                    ),
                  ],
                ),
                isExpanded: _isExpanded,
                onTap: folders.isNotEmpty
                    ? () => setState(() => _isExpanded = !_isExpanded)
                    : null,
              ),
              children: [
                ..._buildStorageLegendTiles(context),
                ...folders.map(
                  (folder) => _buildFolderItem(
                    folder,
                    isSyncing,
                    state.activePath,
                  ),
                ),
              ],
            ),
            if (widget.mergeToggle != null) widget.mergeToggle!,
          ],
        );
      },
    );
  }

  Widget _buildFolderItem(
    CustomFolder folder,
    bool isSyncing,
    String? activePath,
  ) {
    // הספינר על תיקייה בודדת מוצג כשהפעולה נוגעת בה:
    // • כשזו התיקייה הפעילה (הוספה / החלפת מצב) — תמיד, גם אם היא מוגדרת
    //   לקריאה מהקבצים (תיקייה חדשה נוצרת עם addToDatabase=false אך עדיין
    //   נסרקת).
    // • כשהפעולה גלובלית (activePath == null, כגון סריקה מחדש או כתיבה דרך
    //   התור המשותף) — רק על תיקיות שנשמרות כעותק עצמאי, שהן אלו שנכתבות.
    final showFolderSpinner =
        isSyncing &&
        (activePath == folder.path ||
            (activePath == null && folder.addToDatabase));
    // מתחיל סיווג עצלן של הרכב הקבצים (פעם אחת לכל תיקייה).
    _ensureFolderClassified(folder.path);
    final kind = _folderKinds[folder.path];
    final cs = Theme.of(context).colorScheme;

    // קובץ שאינו טקסט נקרא תמיד מהדיסק — אין משמעות ל"עותק עצמאי".
    final binaryOnly = kind == _FolderContentKind.binaryOnly;

    // תיקייה שנקבעה לה חריגה מתנהגת אחרת מהמתג הגלובלי — בלי סימון בשורה
    // ההבדל אינו נראה בלי לפתוח את התפריט.
    final badges = [
      folder.name,
      if (folder.hidden) context.settingsText('מוסתרת'),
      switch (folder.mergeIntoLibrary) {
        true => context.settingsText('ממוזגת'),
        false => context.settingsText('לא ממוזגת'),
        null => null,
      },
    ].nonNulls;

    return SettingsActionTile.path(
      icon: folder.hidden
          ? FluentIcons.folder_24_regular
          : FluentIcons.folder_24_filled,
      iconColor: folder.hidden ? cs.onSurfaceVariant : cs.primary,
      title: badges.join('  •  '),
      path: folder.path,
      placeholder: '',
      // הכפתור נשאר צמוד לטקסט תמיד — בניגוד ל-actions, לא גולש למטה במסך צר.
      pinnedTrailing: Builder(
        builder: (buttonContext) => IconButton(
          icon: const Icon(
            FluentIcons.more_vertical_24_regular,
            size: AppTokens.iconSM,
          ),
          onPressed: isSyncing
              ? null
              : () => _showFolderMenu(buttonContext, folder),
          tooltip: context.settingsText('אפשרויות'),
        ),
      ),
      actions: [
        if (showFolderSpinner)
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        // בחירת מצב אחסון. כשהתיקייה מכילה רק קבצים שאינם טקסט אין בחירה (הם
        // תמיד נקראים מהקבצים), ולכן מוצגת תווית במקום הפקד.
        if (!binaryOnly)
          Opacity(
            opacity: isSyncing ? 0.5 : 1.0,
            child: IgnorePointer(
              ignoring: isSyncing,
              child: AppSegmentedControl<bool>(
                currentValue: folder.addToDatabase,
                onChanged: (value) => _setStorageMode(folder, value),
                options: [
                  SegmentOption(
                    value: false,
                    label: context.settingsText('הצגה', context: 'storage'),
                    icon: FluentIcons.document_24_regular,
                  ),
                  SegmentOption(
                    value: true,
                    label: context.settingsText('הוספה'),
                    icon: OtzariaIcons.library_folder_24_regular,
                  ),
                ],
              ),
            ),
          )
        else
          Text(
            context.settingsText('קבצים שאינם טקסט — נקראים ישירות מהקבצים'),
            style: AppTextStyles.settingSubtitle.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _buildRescanButton(BuildContext context, bool isSyncing) =>
      AppIconButton(
        icon: isSyncing
            ? const LoadingIndicator.inline()
            : const Icon(FluentIcons.arrow_clockwise_24_regular),
        size: AppIconButtonSize.small,
        onPressed: isSyncing
            ? null
            : () => context.read<CustomFoldersBloc>().add(
                const RescanCustomFolders(),
              ),
        tooltip: context.settingsText('סרוק מחדש תיקיות אישיות'),
      );

  /// מסביר בקצרה את ההבדל בין "הצגה" ל"הוספה", עם כפתור מידע נוסף.
  List<Widget> _buildStorageLegendTiles(BuildContext context) {
    return [
      SettingsActionTile.text(
        icon: FluentIcons.info_24_regular,
        title: context.settingsText('הצגה או הוספה של הקבצים למערכת'),
        subtitle: context.settingsText(
          'הצגה: בודק את הקבצים בכל פתיחה של התוכנה ובכל פתיחת ספר, שינוי הספר מוצג מיידית בתוכנה.\n'
          'הוספה: מוסיף את התוכן הקיים לתוכנה, תוכן הקבצים ישתנה רק בסריקה מחדש, (קבצים שאינם טקסט רק יוצגו בתוכנה)',
        ),
        actions: [
          AppIconButton(
            icon: const Icon(FluentIcons.info_24_regular),
            size: AppIconButtonSize.small,
            onPressed: _showStorageInfoDialog,
            tooltip: context.settingsText('מידע נוסף'),
          ),
        ],
      ),
    ];
  }

  /// דיאלוג מידע נוסף — מפרט את מצבי האחסון וסוגי הקבצים, בשני מקטעים:
  /// הספרים שבתיקייה, והנתונים שנוספים להם.
  Future<void> _showStorageInfoDialog() async {
    await showSingleActionDialog(
      context: context,
      title: context.settingsText('הצגה או הוספה של הקבצים'),
      icon: FluentIcons.folder_24_regular,
      // חמש פסקאות הסבר: ברוחב small השורות נשברות כל כמה מילים.
      size: AppDialogSize.medium,
      scrollable: true,
      confirmText: context.settingsText('סגור'),
      // כל מקטע ב-SettingsCard, כמו בדיאלוג "שינוי מיקום": כותרת, ומתחתיה
      // השורות בכרטיס על גוף הדיאלוג.
      customContent: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCard(
            title: context.settingsText('הספרים שבתיקייה'),
            children: [
              _StorageInfoItem(
                icon: FluentIcons.document_24_regular,
                title: context.settingsText('הצגה', context: 'storage'),
                description: context.settingsText(
                  'הספרים נקראים ישירות מהקבצים שבדיסק. אל תזיז אותם — אחרת '
                  'הם לא ייפתחו. למחיקה: מחק את הקובץ מהדיסק וסרוק מחדש.',
                ),
              ),
              _StorageInfoItem(
                icon: OtzariaIcons.library_folder_24_regular,
                title: context.settingsText('הוספה'),
                description: context.settingsText(
                  'התוכן נשמר בתוך התוכנה ועובד גם אם הקבצים יוסרו. אחרי '
                  'עריכת קובץ לחץ "סרוק מחדש" לעדכון; מחיקה רק דרך הספרייה.',
                ),
              ),
              _StorageInfoItem(
                icon: FluentIcons.info_24_regular,
                title: context.settingsText('קבצים שאינם טקסט'),
                description: context.settingsText(
                  'אין אפשרות להוספה, והם רק מוצגים ונקראים ישירות מהקבצים שבדיסק.',
                ),
              ),
            ],
          ),
          SettingsCard(
            title: context.settingsText('נתונים נוספים'),
            children: [
              _StorageInfoItem(
                icon: OtzariaIcons.links_24_regular,
                title: context.settingsText('דורות, קישורים, כותרות וגרסאות'),
                description: context.settingsText(
                  'קובץ "דורות.csv", וקבצים שמחוץ לתיקיית הספרים, מייבאים '
                  'בכפתור "ייבוא נתונים" שבהמשך.',
                ),
              ),
              _StorageInfoItem(
                icon: OtzariaIcons.books_stacked_high_24_regular,
                title: context.settingsText('קישורים, כותרות וגרסאות בתיקייה'),
                description: context.settingsText(
                  'הקבצים הבאים נקלטים בסריקת התיקייה:',
                ),
                files: [
                  _StorageInfoFile(
                    names: [context.settingsText('<שם הספר>.כותרות.csv')],
                    description: context.settingsText(
                      'ליד ספר טקסט: מוסיף לו את לשונית "כותרות". עמודות: '
                      'מבנה, רמה, כותרת, שורה או טקסט.',
                    ),
                  ),
                  _StorageInfoFile(
                    names: const ['גרסאות.csv'],
                    description: context.settingsText(
                      'בתיקייה: מאחד כמה קבצים לספר אחד. עמודות: ראשי, גרסה, '
                      'שם.',
                    ),
                  ),
                  _StorageInfoFile(
                    names: [
                      context.settingsText('<שם הספר>.links.csv'),
                      context.settingsText('<שם הספר>_links.json'),
                    ],
                    description: context.settingsText('מוסיף קישורים.'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// שורה בכרטיס של דיאלוג "הצגה או הוספה של הקבצים": אייקון בתחילת השורה,
/// כותרת ומתחתיה הסבר, ואם יש — קבצים, כל אחד בשורה משלו. הריפוד כשל
/// [SettingsActionTile].
class _StorageInfoItem extends StatelessWidget {
  const _StorageInfoItem({
    required this.icon,
    required this.title,
    required this.description,
    this.files = const [],
  });

  final IconData icon;
  final String title;
  final String description;
  final List<Widget> files;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceMD,
        vertical: AppTokens.spaceSMD,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppTokens.iconMD, color: cs.primary),
          const SizedBox(width: AppTokens.spaceSMD),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppTokens.space2XS,
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                Text(
                  description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                if (files.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      top: AppTokens.spaceXS,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppTokens.spaceSM,
                      children: files,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// קובץ בתוך [_StorageInfoItem]: שם או שמות הקובץ כיחידות LTR, ומתחתם מה
/// הקובץ עושה.
class _StorageInfoFile extends StatelessWidget {
  const _StorageInfoFile({required this.names, required this.description});

  final List<String> names;
  final String description;

  /// RLI..PDI סביב כל רצף עברית: בלי זה, שם עם כמה מקטעים עבריים
  /// ("<שם הספר>.כותרות.csv") נקרא בסדר הפוך גם בתוך טקסט LTR.
  static final RegExp _hebrewRun = RegExp(
    r'[\u0590-\u05FF]+(?: [\u0590-\u05FF]+)*',
  );

  static String isolateHebrew(String name) =>
      name.replaceAllMapped(_hebrewRun, (m) => '\u2067${m[0]}\u2069');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppTokens.space2XS,
      children: [
        for (final name in names)
          Text(
            isolateHebrew(name),
            textDirection: TextDirection.ltr,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: AppTextStyles.monospaceFamily,
              color: cs.onSurface,
            ),
          ),
        Text(
          description,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

enum _FolderMenuAction {
  mergeDefault,
  mergeAlways,
  mergeNever,
  toggleHidden,
  openFolder,
  copyPath,
  remove,
}

/// ייבוא ידני של דורות וקישורים מקבצי CSV/JSON שהמשתמש בוחר, ומחיקת כל
/// המיובא. הייבוא קבוע (לא תלוי בנוכחות הקבצים) ומצטבר בדריסה.
class UserContentImportTile extends StatefulWidget {
  const UserContentImportTile({super.key});

  @override
  State<UserContentImportTile> createState() => _UserContentImportTileState();
}

class _UserContentImportTileState extends State<UserContentImportTile> {
  @override
  void initState() {
    super.initState();
    // כדי ש"נקה הכל" יידע אם יש מה למחוק.
    context.read<CustomFoldersBloc>().add(const LoadUserImportFiles());
  }

  Future<void> _import(BuildContext context) async {
    final bloc = context.read<CustomFoldersBloc>();
    final files =
        (await withFilePickerOwner(
          context,
          (picker) => picker.pickFiles(
            type: FileType.custom,
            allowedExtensions: const ['csv', 'json'],
            windowsOptions: modalWindowsOptions(context),
            linuxOptions: kModalLinuxOptions,
          ),
          directoryPurpose: 'custom-folders.import',
        )) ??
        [];
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return;
    bloc.add(ImportUserContentFiles(paths));
  }

  Future<void> _clear(BuildContext context) async {
    final bloc = context.read<CustomFoldersBloc>();
    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('למחוק את הנתונים המיובאים?'),
      content: context.settingsText(
        'פעולה זו תמחק את כל הדורות, הקישורים, הכותרות והגרסאות שיובאו לתוכנה.',
      ),
      subtitle: context.settingsText(
        'הספרים עצמם לא יימחקו, וגם לא נתונים מקבצים שבתיקיות הספרים.',
      ),
      confirmText: context.settingsText('מחק'),
    );
    if (confirmed == true) bloc.add(const ClearUserContent());
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CustomFoldersBloc, CustomFoldersState>(
      buildWhen: (p, c) =>
          p.isSyncing != c.isSyncing || p.hasUserContent != c.hasUserContent,
      builder: (context, state) {
        final isSyncing =
            state.isSyncing || DatabaseLibraryProvider.operationQueue.isBusy;
        return SettingsActionTile.text(
          icon: FluentIcons.arrow_import_24_regular,
          title: context.settingsText('ייבוא נתונים'),
          subtitle: context.settingsText(
            'בחר קובצי "דורות.csv", "כותרות.csv", "גרסאות.csv", '
            '"<שם הספר>.links.csv" או קובצי קישורים של אוצריא '
            '("<שם הספר>_links.json") והם יכנסו לספרייה. '
            'ייבוא חוזר מעדכן ערכים קיימים ומוסיף חדשים. עמודות "כותרות.csv": '
            'ספר, מבנה, רמה, כותרת, שורה או טקסט; "רמה" 2 ומעלה יוצרת '
            'כותרות משנה.',
          ),
          actions: [
            ActionButton.warningSoft(
              text: context.settingsText('נקה הכל'),
              onPressed: isSyncing || !state.hasUserContent
                  ? null
                  : () => _clear(context),
            ),
            ActionButton.neutral(
              text: context.settingsText('ניהול קבצים'),
              icon: OtzariaIcons.document_bullet_list_24_regular,
              onPressed: isSyncing
                  ? null
                  : () => UserImportFilesDialog.show(context),
            ),
            ActionButton.recommended(
              text: context.settingsText('ייבוא נתונים'),
              icon: FluentIcons.arrow_import_24_regular,
              onPressed: isSyncing ? null : () => _import(context),
              isLoading: isSyncing,
            ),
          ],
        );
      },
    );
  }
}
