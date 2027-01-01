import 'package:otzaria/indexing/models/indexing_resource_policy.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:otzaria/attached_libraries/view/attached_libraries_panel.dart';
import 'package:otzaria/attached_libraries/view/external_link_index_tile.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/settings/panels/settings_panels_exports.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/settings/widgets/personal_books_storage_note.dart';
import 'package:otzaria/widgets/dialogs/zip_extraction_progress_dialog.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/dialogs/change_location_dialog.dart';
import 'package:otzaria/settings/tabs/widgets/android_storage_location_card.dart';
import 'package:otzaria/settings/dialogs/library_setup_dialog.dart';
import 'package:otzaria/settings/services/orphan_library_service.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';
import 'package:otzaria/utils/file/open_in_file_manager.dart';

/// כרטיס מיקום האחסון (כרטיס SD) קיים רק ב-Android.
bool _androidStorageShown(BuildContext _) => Platform.isAndroid;

/// תיקיות מותאמות אישית — רק בדסקטופ; במובייל יש ייבוא ספרים אישיים.
bool _customFoldersShown(BuildContext _) =>
    !(Platform.isAndroid || Platform.isIOS);

/// טאב הגדרות ספרייה
class LibrarySettingsTab extends StatefulWidget {
  const LibrarySettingsTab({super.key});

  /// פריטי חיפוש בהגדרות. נסרק על-ידי tool/generate_search_index.dart.
  static const List<SettingsSearchEntry> searchEntries = [
    SettingsSearchEntry(
      id: 'library.location.path',
      title: 'מיקום הספרייה והאינדקס',
      subtitle: 'התיקיה שבה נמצאים תיקיות הספרים והאינדקס',
      tab: SettingsTab.library,
      cardId: 'library.repository',
      keywords: ['נתיב', 'תיקיה', 'מאגר', 'אינדקס', 'חיפוש', 'שורש'],
    ),
    SettingsSearchEntry(
      id: 'library.search.indexing_resources',
      title: 'משאבי אינדוקס',
      subtitle: 'התאמה אוטומטית למחשב או בחירה במצב חסכוני',
      tab: SettingsTab.library,
      cardId: 'library.repository',
      keywords: ['ביצועים', 'מעבד', 'זיכרון', 'חסכוני', 'אינדוקס'],
    ),
    SettingsSearchEntry(
      id: 'library.search.auto_index',
      title: 'עדכון אינדקס אוטומטי',
      subtitle: 'אינדקס החיפוש יתעדכן אוטומטית',
      tab: SettingsTab.library,
      cardId: 'library.repository',
      keywords: [
        'חיפוש',
        'אינדקס',
        'אוטומטי',
        'מופעל',
        'לא מופעל',
        'ספרים אישיים',
      ],
    ),
    SettingsSearchEntry(
      id: 'library.search.index_pdf_books',
      title: 'אינדוקס ספרי PDF',
      subtitle: 'ספרי PDF נכללים בחיפוש בספרייה',
      tab: SettingsTab.library,
      cardId: 'library.repository',
      keywords: ['PDF', 'אינדקס', 'חיפוש', 'OCR', 'מקום', 'דיסק'],
    ),
    SettingsSearchEntry(
      id: 'library.search.index_status',
      title: 'אינדקס חיפוש',
      subtitle: 'סטטוס ועדכון אינדקס החיפוש',
      tab: SettingsTab.library,
      cardId: 'library.repository',
      keywords: [
        'חיפוש',
        'אינדקס',
        'בנייה',
        'מעודכן',
        'לא מעודכן',
        'איפוס',
        'עדכן',
      ],
    ),
    SettingsSearchEntry(
      id: 'library.search.link_index_status',
      title: 'אינדקס קישורים',
      subtitle: 'סטטוס ועדכון אינדקס הקישורים של מסדי הספרים המצורפים',
      tab: SettingsTab.library,
      cardId: 'library.repository',
      keywords: ['קישורים', 'אינדקס', 'בנייה', 'מעודכן', 'מסד', 'מפרשים'],
    ),
    SettingsSearchEntry(
      id: 'library.location.hebrewbooks',
      title: 'מיקום ספרי היברובוקס',
      subtitle: 'תיקיית ספרי HebrewBooks',
      tab: SettingsTab.library,
      cardId: 'library.external',
      keywords: ['hebrewbooks', 'היברובוקס'],
    ),
    SettingsSearchEntry(
      id: 'library.custom_folders',
      title: 'ספרים אישיים',
      subtitle: 'הוסף תיקיות ספרים נוספות',
      tab: SettingsTab.library,
      cardId: 'library.custom_folders',
      keywords: ['תיקיות מותאמות אישית', 'תיקיות', 'מותאם'],
      isShown: _customFoldersShown,
    ),
    SettingsSearchEntry(
      id: 'library.attached_libraries',
      title: 'מסדי ספרים אישיים',
      subtitle: 'צירוף קובצי מסד בפורמט של ספריית אוצריא',
      tab: SettingsTab.library,
      cardId: 'library.attached_libraries',
      keywords: [
        'מסד',
        'מסדים',
        'db',
        'צירוף',
        'הוספה',
        'ייבוא',
        'ספרים אישיים',
      ],
    ),
    SettingsSearchEntry(
      id: 'library.android_storage',
      title: 'מיקום אחסון הספרייה',
      subtitle: 'העברת הספרייה לכרטיס זיכרון או בחזרה לאחסון הפנימי',
      tab: SettingsTab.library,
      cardId: 'library.android_storage',
      keywords: ['sd', 'כרטיס זיכרון', 'אחסון חיצוני'],
      isShown: _androidStorageShown,
    ),
    SettingsSearchEntry(
      id: 'library.custom_folders.merge_into_library',
      title: 'מיזוג ספרים אישיים לעץ הספרייה',
      subtitle: 'תת-התיקיות של התיקייה הנבחרת ימוזגו לקטגוריות הראשיות לפי שם',
      tab: SettingsTab.library,
      cardId: 'library.custom_folders',
      keywords: [
        'מיזוג',
        'ספרים אישיים',
        'תיקיות',
        'מותאם',
        'מוזג',
        'ממוזג',
        'ספריה',
        'ספרייה',
        'עץ',
      ],
      isShown: _customFoldersShown,
    ),
  ];

  @override
  State<LibrarySettingsTab> createState() => _LibrarySettingsTabState();
}

class _LibrarySettingsTabState extends State<LibrarySettingsTab> {
  static const _hebrewBooksFolderName = 'ספרי היברובוקס';

  bool _isRemovingHebrewPath = false;
  final IndexingRepository _indexingRepository = IndexingRepository(
    TantivyDataProvider.instance,
  );
  late final _indexResetFailure = TantivyDataProvider.instance.indexResetFailed;
  bool? _requiresManualReindex;
  bool _isResettingIndex = false;
  String? _defaultLibraryPath;
  String? _indexPath;
  String? _databasesPath;
  OrphanLibraryInfo? _orphanLibrary;
  bool _isDeletingOrphan = false;

  @override
  void initState() {
    super.initState();
    _indexResetFailure.addListener(_refreshIndexResetRequirement);
    AppPaths.getDefaultLibraryPath().then((path) {
      if (mounted) setState(() => _defaultLibraryPath = path);
    });
    OrphanLibraryService.detect().then((info) {
      if (mounted && info != null) setState(() => _orphanLibrary = info);
    });
    AppPaths.getIndexPath().then((path) {
      if (mounted) setState(() => _indexPath = path);
    });
    AppPaths.getDatabasesPath().then((path) {
      if (mounted) setState(() => _databasesPath = path);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(
        _refreshManualReindexRequirement(context.read<LibraryBloc>().state),
      );
    });
  }

  @override
  void dispose() {
    _indexResetFailure.removeListener(_refreshIndexResetRequirement);
    super.dispose();
  }

  /// נקרא בסוף האיפוס, גם כשנכשל: הדרישה נקראת מחדש כדי שכפתור האיפוס יחזור.
  void _onIndexResetSettled() {
    if (!mounted) return;
    setState(() => _isResettingIndex = false);
    _refreshIndexResetRequirement();
  }

  void _refreshIndexResetRequirement() {
    unawaited(
      _refreshManualReindexRequirement(context.read<LibraryBloc>().state),
    );
  }

  Future<void> _refreshManualReindexRequirement(
    LibraryState libraryState,
  ) async {
    final library = libraryState.library;
    if (!mounted || library == null) {
      if (_requiresManualReindex != false) {
        setState(() => _requiresManualReindex = false);
      }
      return;
    }

    final requiresManualReindex = await _indexingRepository
        .requiresManualReindex(library);
    if (!mounted || _requiresManualReindex == requiresManualReindex) {
      return;
    }

    setState(() {
      _requiresManualReindex = requiresManualReindex;
    });
  }

  Future<void> _showExtractionDialog(
    BuildContext context,
    String path, {
    required bool isLibraryPath,
  }) async {
    await ZipExtractionProgressDialog.showAndExtract(
      context: context,
      path: path,
      onSuccess: (extractionResult) async {
        if (!context.mounted) return;

        // עדכון הנתיב
        if (isLibraryPath) {
          context.read<LibraryBloc>().add(UpdateLibraryPath(path));
        } else {
          context.read<LibraryBloc>().add(UpdateHebrewBooksPath(path));
        }

        // המתנה קצרה
        await Future.delayed(const Duration(milliseconds: 500));

        if (context.mounted) {
          context.read<NavigationBloc>().add(const CheckLibrary());

          if (extractionResult.successfullyExtracted) {
            UiSnack.show(
              SettingsMessages.fileExtracted(
                extractionResult.extractedFileName,
              ),
            );
          }
        }
      },
      onError: (errorMessage) {
        UiSnack.showError(errorMessage);
      },
    );
  }

  /// הסרת מיקום ספרי היברובוקס
  void _removeHebrewBooksPath(BuildContext context) {
    setState(() => _isRemovingHebrewPath = true);
    context.read<LibraryBloc>().add(const RemoveHebrewBooksPath());
  }

  /// מעדכן BLoC לאחר העברת תיקייה (moveDirectory נקרא על-ידי makeChangeLocationCallback).
  Future<void> _afterMoveUpdateBloc(
    String to,
    LibraryEvent Function(String) makeEvent,
  ) async {
    if (!mounted) return;
    context.read<LibraryBloc>().add(makeEvent(to));
    await Future.delayed(const Duration(milliseconds: 500));
    if (mounted) {
      context.read<NavigationBloc>().add(const CheckLibrary());
      setState(() {});
    }
  }

  /// מחיל בחירת תיקיית שורש של הספרייה: ה-DB מאותר תחת <שורש>/books, ואם אינו
  /// שם — ישירות תחת התיקייה שנבחרה (תמיכה במי שמצביע על תיקיית הספרים עצמה).
  Future<void> _applyLibraryRootChange(String root) async {
    final booksDir = p.join(root, 'books');
    String target;
    if (await File(
      p.join(booksDir, DatabaseConstants.databaseFileName),
    ).exists()) {
      target = booksDir;
    } else if (await File(
      p.join(root, DatabaseConstants.databaseFileName),
    ).exists()) {
      target = root;
    } else {
      target = booksDir;
    }
    if (!mounted || !context.mounted) return;
    await _showExtractionDialog(context, target, isLibraryPath: true);
    if (mounted) setState(() {});
  }

  /// תיקיית השורש (ההורה של books/index) עבור נתיב ספרייה נתון.
  /// כשהנתיב הוא תת-תיקיית "books" — השורש הוא ההורה; אחרת המשתמש הצביע
  /// על תיקייה שמכילה את ה-DB ישירות, והיא עצמה השורש.
  String _libraryRootOf(String libraryPath) =>
      p.basename(libraryPath).toLowerCase() == 'books'
      ? p.dirname(libraryPath)
      : libraryPath;

  /// פריטי כרטיס "מאגר הספרים": כשלא זוהתה ספרייה — כפתור "הגדרת ספריה"
  /// שפותח את הדיאלוג המאוחד; אחרת שורת המיקום עם תפריט "אפשרויות מיקום".
  List<Widget> _buildRepositoryCardChildren(
    BuildContext context,
    SettingsState state,
    bool libraryEmpty,
  ) {
    if (libraryEmpty) {
      return [
        SettingsActionTile.text(
          icon: FluentIcons.folder_add_24_regular,
          title: context.settingsText('מיקום הספרייה'),
          subtitle: context.settingsText(
            'לא זוהתה ספרייה — הגדר מיקום, הורד או ייבא ספרייה',
          ),
          actions: [
            ActionButton.recommended(
              text: context.settingsText('הגדרת ספרייה'),
              onPressed: () => _openLibraryDialog(''),
            ),
          ],
        ),
      ];
    }
    return [
      _buildLibraryLocationWidget(context, state),
      if (_orphanLibrary != null) _buildOrphanLibraryWidget(context),
    ];
  }

  /// שורת ניקוי עותק ספרייה יתום שנשאר ב-ProgramData ממעבר בין מצבי התקנה.
  Widget _buildOrphanLibraryWidget(BuildContext context) {
    final orphan = _orphanLibrary!;
    final size = OrphanLibraryService.formatBytes(orphan.sizeBytes);
    return SettingsActionTile.text(
      icon: FluentIcons.broom_24_regular,
      title: context.settingsText('עותק ספרייה ישן שאינו בשימוש'),
      subtitle: context.settingsText(
        'שארית מהתקנה קודמת שתופסת {size} — ניתן למחוק אותה בבטחה',
        args: {'size': size},
      ),
      actions: [
        ActionButton.neutral(
          text: context.settingsText('מחק'),
          isLoading: _isDeletingOrphan,
          onPressed: _isDeletingOrphan
              ? null
              : () => _deleteOrphanLibrary(context, orphan),
        ),
      ],
    );
  }

  Future<void> _deleteOrphanLibrary(
    BuildContext context,
    OrphanLibraryInfo orphan,
  ) async {
    final size = OrphanLibraryService.formatBytes(orphan.sizeBytes);
    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('למחוק את עותק הספרייה הישן?'),
      content: context.settingsText(
        'העותק הישן בנתיב {path} יימחק לצמיתות ויתפנו {size}. הספרייה הפעילה לא תושפע.',
        args: {'path': orphan.path, 'size': size},
      ),
      confirmText: context.settingsText('מחק'),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isDeletingOrphan = true);
    try {
      await OrphanLibraryService.delete(orphan);
      if (!mounted) return;
      setState(() {
        _orphanLibrary = null;
        _isDeletingOrphan = false;
      });
      UiSnack.show(SettingsMessages.oldLibraryCopyDeleted(size));
    } catch (e) {
      if (!mounted) return;
      setState(() => _isDeletingOrphan = false);
      UiSnack.showError(SettingsMessages.oldLibraryCopyDeleteError(e));
    }
  }

  /// פותח את דיאלוג הגדרת/עדכון מיקום הספרייה המאוחד. [booksPath] ריק → מצב
  /// הגדרה ראשונית; אחרת מצב עדכון/מיקום מחדש של ספרייה קיימת.
  Future<void> _openLibraryDialog(String booksPath) async {
    if (!await verifySaferModePassword(context)) return;
    if (!mounted) return;
    final defaultRoot =
        (_defaultLibraryPath == null || _defaultLibraryPath!.isEmpty)
        ? ''
        : _libraryRootOf(_defaultLibraryPath!);
    final configured = await showLibrarySetupDialog(
      context: context,
      defaultTargetPath: defaultRoot,
      currentLibraryPath: booksPath.isEmpty ? null : booksPath,
    );
    if (configured) await _refreshAfterLibraryChange();
  }

  Future<void> _refreshAfterLibraryChange() async {
    if (!mounted) return;
    await context.read<NavigationBloc>().refreshLibrary();
    if (!mounted) return;
    context.read<LibraryBloc>().add(RefreshLibrary());
    setState(() {});
  }

  /// שורת מיקום הספרייה והאינדקס — מציגה את תיקיית השורש המשותפת
  /// (ההורה של books ו-index), בלי אפשרות ניקוי (הספרייה חיונית לפעולה).
  Widget _buildLibraryLocationWidget(
    BuildContext context,
    SettingsState state,
  ) {
    final booksPath = state.libraryPath;
    final rootPath = booksPath.isEmpty ? '' : _libraryRootOf(booksPath);
    final indexPath = _indexPath ?? '';
    final databasesPath = _databasesPath ?? '';

    return SettingsPathTile(
      icon: FluentIcons.folder_24_regular,
      title: context.settingsText('מיקום הספרייה והאינדקס'),
      directoryPurpose: 'library.location',
      currentPath: rootPath,
      placeholder: context.settingsText('בחר מיקום עבור מאגר הספרים'),
      onFolderChanged: (root) async {
        if (!context.mounted) return;
        await _applyLibraryRootChange(root);
      },
      requestChangeLocation: (_) => _openLibraryDialog(booksPath),
      changeLocationLabel: 'מתקדם',
      onOpenFolder: () => openInFileManager(rootPath),
      onOpenPath: openInFileManager,
      pathTargets: [
        PathTarget(
          label: context.settingsText('תיקייה ראשית'),
          path: rootPath,
        ),
        PathTarget(label: context.settingsText('ספרייה'), path: booksPath),
        PathTarget(label: context.settingsText('אינדקס'), path: indexPath),
        PathTarget(
          label: context.settingsText('נתוני משתמש'),
          path: databasesPath,
        ),
      ],
    );
  }

  /// שורת מיקום ספרי היברובוקס — עם אפשרות ניקוי הנתיב
  Widget _buildHebrewBooksLocationWidget(
    BuildContext context,
    SettingsState state,
  ) {
    final pathStr = state.hebrewBooksPath;
    final hasPath = pathStr.isNotEmpty;

    return SettingsPathTile(
      icon: FluentIcons.folder_24_regular,
      title: context.settingsText('מיקום ספרי היברובוקס'),
      directoryPurpose: 'hebrewbooks.location',
      currentPath: pathStr,
      placeholder: context.settingsText(
        'במידה וקיימים ברשותך ספרים ממאגר זה',
      ),
      description: context.settingsText(
        'שמות הקבצים צריכים להישאר כפי שהורדו מהיברובוקס (מספר הספר, למשל hebrewbooks_org_12345.pdf). הספרים יופיעו בחיפוש בספרייה; ספרי PDF אחרים יש להוסיף דרך "ספרים אישיים".',
      ),
      onFolderChanged: (path) async {
        if (!context.mounted) return;
        await _showExtractionDialog(context, path, isLibraryPath: false);
        if (mounted) setState(() {});
      },
      requestChangeLocation: makeChangeLocationCallback(
        directoryPurpose: 'hebrewbooks.location',
        currentPath: pathStr,
        folderName: _hebrewBooksFolderName,
        onPathChanged: (newPath) async {
          if (!context.mounted) return;
          await _showExtractionDialog(context, newPath, isLibraryPath: false);
          if (mounted) setState(() {});
        },
        onAfterMove: hasPath
            ? (newPath) =>
                  _afterMoveUpdateBloc(newPath, UpdateHebrewBooksPath.new)
            : null,
      ),
      onOpenFolder: () => openInFileManager(pathStr),
      onClearPath: () => _removeHebrewBooksPath(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<LibraryBloc, LibraryState>(
      listener: (context, libraryState) {
        if (_isRemovingHebrewPath && !libraryState.isLoading) {
          setState(() => _isRemovingHebrewPath = false);
          if (libraryState.error == null) {
            UiSnack.show(SettingsMessages.hebrewBooksPathRemoved);
          } else {
            UiSnack.showError(
              SettingsMessages.hebrewBooksPathRemoveError(libraryState.error!),
            );
          }
        }

        unawaited(_refreshManualReindexRequirement(libraryState));
      },
      buildWhen: LibraryState.catalogChanged,
      builder: (context, libraryState) {
        return BlocConsumer<SettingsBloc, SettingsState>(
          // מרעננים רק אחרי שה-BLoC כתב ל-`Settings`: אחרת `RefreshLibrary` עלול
          // לקרוא את הערך הישן ב-`_appendUserBooksToLibrary`.
          listenWhen: (prev, curr) =>
              prev.mergeUserBooksIntoLibrary != curr.mergeUserBooksIntoLibrary,
          listener: (context, state) {
            context.read<LibraryBloc>().add(RefreshLibrary());
          },
          buildWhen: SettingsState.changedBesidesPaneLayout,
          builder: (context, state) {
            // זיהוי אמיתי של קיום הספרייה (קובץ seforim.db) — לא רק ערך ההגדרה,
            // כדי שגם הטאב יזהה מצב "אין ספרייה" ויפתח את דיאלוג ההגדרה.
            final libraryEmpty = context.select<NavigationBloc, bool>(
              (b) => b.state.isLibraryEmpty,
            );
            // בניית כפתור בחירת תיקייה רק בדסקטופ והעברה לפאנל
            final hebrewPathWidget = !(Platform.isAndroid || Platform.isIOS)
                ? _buildHebrewBooksLocationWidget(context, state)
                : null;

            return SettingsTabScrollView(
              child: ToolPanelWrapper(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingsCard(
                      cardId: 'library.repository',
                      title: context.settingsText('מאגר הספרים וחיפוש'),
                      subtitle: context.settingsText(
                        'תיקיות הספרים והאינדקס ומצב האינדקס',
                      ),
                      children: [
                        ..._buildRepositoryCardChildren(
                          context,
                          state,
                          libraryEmpty,
                        ),
                        ..._buildSearchChildren(context, state, libraryState),
                      ],
                    ),

                    // הפאנל המשותף (תצוגה + ספרים נוספים, כולל תיקיית היברובוקס)
                    LibrarySettingsPanel(
                      hebrewBooksPathWidget: hebrewPathWidget,
                    ),

                    SettingsCard(
                      cardId: 'library.hidden_books',
                      title: context.settingsText('ספרים וקטגוריות מוסתרים'),
                      subtitle: context.settingsText(
                        'הסתרת ספרים וקטגוריות מהממשק — הספרייה, האיתור והחיפוש. מסד הספרים אינו משתנה, וספר מוסתר עדיין נפתח מקישור או מההיסטוריה',
                      ),
                      children: const [HiddenBooksPanel()],
                    ),

                    // בחירת מיקום אחסון (Android בלבד) — מוצג רק כשקיים
                    // כרטיס SD; הרכיב עצמו מסתיר את עצמו אחרת.
                    if (_androidStorageShown(context))
                      const AndroidStorageLocationCard(),

                    // ייבוא ספרים אישיים (רק במובייל — בדסקטופ יש תיקיות
                    // מותאמות אישית עם גישה ישירה למערכת הקבצים)
                    if (Platform.isAndroid || Platform.isIOS) ...[
                      SettingsCard(
                        cardId: 'library.personal_books_import',
                        title: context.settingsText('ספרים אישיים'),
                        subtitle: Platform.isAndroid
                            ? context.settingsText(
                                'הוספת ספרים משלך לספרייה — TXT, PDF, Word, EPUB ועוד. בוחרים קבצים או תיקייה שלמה, והם מועתקים לספרייה',
                              )
                            : context.settingsText(
                                'הוספת ספרים משלך לספרייה — TXT, PDF, Word, EPUB ועוד. כאן בוחרים קבצים, ולא תיקייה כמו במחשב',
                              ),
                        children: const [
                          PersonalBooksImportPanel(),
                        ],
                      ),
                    ],

                    // תיקיות מותאמות אישית (רק בדסקטופ)
                    if (_customFoldersShown(context)) ...[
                      CustomFoldersPanel(
                        mergeToggle: SettingsSwitchTile(
                          icon: OtzariaIcons.person_24_regular,
                          title: context.settingsText(
                            'מיזוג ספרים אישיים לעץ הספרייה',
                          ),
                          subtitle: state.mergeUserBooksIntoLibrary
                              ? context.settingsText(
                                  'תת-התיקיות של התיקייה הנבחרת ימוזגו לקטגוריות הראשיות לפי שם',
                                )
                              : context.settingsText(
                                  'תיקיות אישיות יוצגו תחת קטגוריית "ספרים אישיים"',
                                ),
                          value: state.mergeUserBooksIntoLibrary,
                          onChanged: (value) {
                            // ה-RefreshLibrary מופעל ב-listener למעלה (ראו שם).
                            context.read<SettingsBloc>().add(
                              UpdateMergeUserBooksIntoLibrary(value),
                            );
                          },
                        ),
                      ),
                      SettingsCard(
                        cardId: 'library.user_content_import',
                        title: context.settingsText(
                          'דורות, קישורים, כותרות וגרסאות לספרים אישיים',
                        ),
                        subtitle: context.settingsText(
                          'ייבוא קובצי CSV/JSON של סדר דורות, קישורים, כותרות וגרסאות לספרים האישיים.',
                        ),
                        children: [
                          const UserContentImportTile(),
                        ],
                      ),
                    ],

                    AttachedLibrariesPanel(
                      supportsLinking: attachedLibrariesSupportLinking,
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  List<Widget> _buildSearchChildren(
    BuildContext context,
    SettingsState state,
    LibraryState libraryState,
  ) {
    final linkSlugs = context.select<AttachedLibrariesBloc, String>(
      (bloc) => externalLinkLibraries(
        bloc.state.libraries,
      ).map((library) => library.slug).join(','),
    );
    final storageNote = personalBooksStorageNote(context);
    return [
      SettingsSegmentedTile<IndexUpdateMode>(
        icon: FluentIcons.arrow_clockwise_24_regular,
        title: context.settingsText('עדכון אינדקס אוטומטי'),
        options: [
          SegmentOption(
            value: IndexUpdateMode.all,
            label: context.settingsText('כל הספרים'),
            subtitle: storageNote.text,
            subtitleEmphasis: storageNote.emphasis,
          ),
          SegmentOption(
            value: IndexUpdateMode.libraryOnly,
            label: context.settingsText('בלי ספרים אישיים'),
            subtitle: context.settingsText(
              'אינדקס החיפוש יתעדכן אוטומטית, בלי ספרים אישיים',
            ),
          ),
          SegmentOption(
            value: IndexUpdateMode.off,
            label: context.settingsText('כבוי'),
            subtitle: context.settingsText('אינדקס החיפוש לא יתעדכן אוטומטית'),
          ),
        ],
        currentValue: state.indexUpdateMode,
        onChanged: (mode) {
          context.read<SettingsBloc>().add(UpdateIndexUpdateMode(mode));
        },
      ),
      SettingsSwitchTile(
        icon: OtzariaIcons.book_pdf_24_regular,
        title: context.settingsText('אינדוקס ספרי PDF'),
        subtitle: state.indexPdfBooks
            ? context.settingsText('ספרי PDF נכללים בחיפוש בספרייה')
            : context.settingsText(
                'ספרי PDF לא ייכללו בחיפוש בספרייה ויוסרו מהאינדקס; פתיחתם וקריאתם אינן מושפעות',
              ),
        value: state.indexPdfBooks,
        onChanged: (value) =>
            context.read<SettingsBloc>().add(UpdateIndexPdfBooks(value)),
      ),
      SettingsSegmentedTile<IndexingResourceMode>(
        icon: FluentIcons.battery_saver_24_regular,
        title: context.settingsText('משאבי אינדוקס'),
        options: [
          SegmentOption(
            value: IndexingResourceMode.automatic,
            label: context.settingsText('אוטומטי'),
            subtitle: context.settingsText(
              'מתאים למעבד ולזיכרון הזמין בתחילת האינדוקס',
            ),
          ),
          SegmentOption(
            value: IndexingResourceMode.economy,
            label: context.settingsText('חסכוני'),
            subtitle: context.settingsText(
              'פחות זיכרון ועומס על המעבד; האינדוקס עשוי להימשך יותר זמן',
            ),
          ),
          SegmentOption(
            value: IndexingResourceMode.normal,
            label: context.settingsText('רגיל'),
            subtitle: context.settingsText('הכנה מקבילית לפי יכולות המעבד'),
          ),
        ],
        currentValue: state.indexingResourceMode,
        onChanged: (mode) =>
            context.read<SettingsBloc>().add(UpdateIndexingResourceMode(mode)),
      ),
      BlocBuilder<IndexingBloc, IndexingState>(
        buildWhen: IndexingInProgress.bookProgressChanged,
        builder: (context, indexingState) {
          final processed = indexingState.booksProcessed ?? 0;
          final total = indexingState.totalBooks ?? 0;
          final isActive = indexingState is IndexingInProgress && total > 0;
          // השהיה מחלונית החיווי; בשלב האיחוד היא כבר אינה עוצרת דבר.
          final isPaused =
              isActive && indexingState.isPaused && !indexingState.isFinalizing;
          final isCheckingManualReindex = _requiresManualReindex == null;
          String subtitleText;
          final libraryPath = state.libraryPath;
          final library = libraryState.library;
          final hasBooks = library?.hasBooks ?? false;
          if (libraryPath.isEmpty) {
            subtitleText = context.settingsText('לא קיימת ספרייה לאינדוקס');
          } else if (!hasBooks) {
            subtitleText = context.settingsText(
              'הספרייה ריקה – אין ספרים לאינדוקס',
            );
          } else if (isCheckingManualReindex) {
            subtitleText = context.settingsText(
              'בודק אם נדרש איפוס ואינדוקס מחדש',
            );
          } else if (_requiresManualReindex == true && !_isResettingIndex) {
            subtitleText = context.settingsText(
              'נדרש איפוס ואינדוקס מחדש באישור המשתמש',
            );
          } else if (isActive && indexingState.isFinalizing) {
            subtitleText = context.settingsText(
              'מסיים ומאחד את קבצי האינדקס',
            );
          } else if (isPaused && indexingState.isScanning) {
            subtitleText = context.settingsText(
              'בדיקת הספרים מושהית: {processed}/{total}',
              args: {'processed': processed, 'total': total},
            );
          } else if (isPaused) {
            subtitleText = context.settingsText(
              'האינדוקס מושהה: {processed}/{total}',
              args: {'processed': processed, 'total': total},
            );
          } else if (isActive && indexingState.isScanning) {
            subtitleText = context.settingsText(
              'בודק אילו ספרים דורשים עדכון: {processed}/{total}',
              args: {'processed': processed, 'total': total},
            );
          } else if (isActive) {
            subtitleText = context.settingsText(
              'התקדמות האינדקס: {processed}/{total}',
              args: {'processed': processed, 'total': total},
            );
          } else if (indexingState is IndexingComplete &&
              indexingState.blockingFailureCount > 0) {
            subtitleText = context.settingsText(
              'האינדוקס הושלם עם {count} בעיות; הפרטים נשמרו ביומן השגיאות',
              args: {'count': indexingState.blockingFailureCount},
            );
          } else if (indexingState is IndexingComplete &&
              indexingState.warningCount > 0) {
            subtitleText = context.settingsText(
              'האינדוקס הושלם; ב-{count} ספרי PDF נשמטו עמודים בודדים מהחיפוש',
              args: {'count': indexingState.warningCount},
            );
          } else if (indexingState is IndexingComplete) {
            subtitleText = context.settingsText('האינדקס מעודכן');
          } else if (indexingState is IndexingStopped) {
            subtitleText = context.settingsText('האינדוקס נעצר לפני שהושלם');
          } else {
            subtitleText = context.settingsText('האינדקס לא מעודכן');
          }
          return SettingsActionTile.text(
            icon: FluentIcons.table_24_regular,
            title: context.settingsText('אינדקס חיפוש'),
            subtitle: subtitleText,
            actions: [
              if (isPaused)
                ActionButton.recommended(
                  text: context.settingsText('המשך'),
                  onPressed: () =>
                      context.read<IndexingBloc>().add(ResumeIndexing()),
                ),
              if (isActive)
                ActionButton.neutral(
                  text: context.settingsText('עצור'),
                  onPressed: () async {
                    final result = await showWarningDialog(
                      context: context,
                      title: context.settingsText('עצירת עדכון'),
                      content: context.settingsText(
                        'האם לעצור את תהליך עדכון האינדקס?',
                      ),
                      confirmText: context.settingsText('עצור'),
                    );
                    if (!context.mounted) return;
                    if (result == true) {
                      context.read<IndexingBloc>().add(CancelIndexing());
                    }
                  },
                )
              else if (isCheckingManualReindex)
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (_requiresManualReindex == true)
                ActionButton.recommended(
                  text: context.settingsText('אפס ועדכן'),
                  onPressed: _isResettingIndex
                      ? null
                      : () async {
                          if (library == null) return;
                          final indexingBloc = context.read<IndexingBloc>();
                          final fullLibrary =
                              await DataRepository.instance.library;
                          if (!mounted || _isResettingIndex) return;
                          setState(() => _isResettingIndex = true);
                          indexingBloc.add(
                            ResetAndIndex(
                              fullLibrary,
                              onSettled: _onIndexResetSettled,
                            ),
                          );
                        },
                )
              else if (indexingState is IndexingComplete)
                ActionButton.ghost(
                  text: context.settingsText('איפוס'),
                  onPressed: () async {
                    final result = await showWarningDialog(
                      context: context,
                      title: context.settingsText('איפוס אינדקס'),
                      content: context.settingsText(
                        'האם למחוק את אינדקס החיפוש? תצטרך לבנות אותו מחדש כדי להשתמש בחיפוש.',
                      ),
                      confirmText: context.settingsText('אפס'),
                    );
                    if (!context.mounted) return;
                    if (result == true) {
                      context.read<IndexingBloc>().add(ClearIndex());
                    }
                  },
                )
              else
                ActionButton.recommended(
                  text: context.settingsText('עדכן'),
                  onPressed: () async {
                    final indexingBloc = context.read<IndexingBloc>();
                    // העץ המלא: העץ של LibraryBloc מסונן מהסתרות.
                    final library = await DataRepository.instance.library;
                    indexingBloc.add(StartIndexing(library));
                  },
                ),
            ],
          );
        },
      ),
      if (linkSlugs.isNotEmpty)
        ExternalLinkIndexTile(slugs: linkSlugs.split(',')),
    ];
  }
}
