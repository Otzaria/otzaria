import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/android_update/view/android_update_view.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show mapEquals, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/app_runtime_reset.dart';
import 'package:otzaria/core/update_check_frequency.dart';
import 'package:otzaria/core/windowing/app_quit.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_anchor.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/settings/dialogs/settings_dialogs_exports.dart';
import 'package:otzaria/settings/dialogs/backup_restore_flow.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/settings/panels/portable_shortcut_panel.dart';
import 'package:otzaria/settings/panels/reports_card.dart';
import 'package:otzaria/settings/panels/search_feedback_panel.dart';
import 'package:otzaria/settings/panels/semantic_data_panel.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/settings/services/manual_update_check.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/settings/services/backup/backup_maintenance.dart';
import 'package:otzaria/settings/services/backup/backup_rotation.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_notes.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/services/data_collection_service.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/settings/widgets/download_network_settings_tile.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';
import 'package:otzaria/utils/file/open_in_file_manager.dart';
import 'package:otzaria/utils/file/save_file_with_extension.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:otzaria/widgets/misc/restart_widget.dart';
import 'package:otzaria/update/app_release_version.dart';
import 'package:otzaria/update/my_update_widget.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';
import 'package:otzaria/theme/app_motion.dart';

/// טאב "אוצריא" — גרסאות, נתיב ספרייה, גיבוי, מצב סייפר, איפוס.
class SystemSettingsTab extends StatefulWidget {
  const SystemSettingsTab({super.key});

  /// פריטי חיפוש בהגדרות. נסרק על-ידי tool/generate_search_index.dart.
  static const List<SettingsSearchEntry> searchEntries = [
    SettingsSearchEntry(
      id: 'system.language.settings_language',
      title: 'שפת ההגדרות',
      subtitle: 'שורת הכותרת, סרגל הניווט, ההגדרות, הדיאלוגים וטופסי הדיווח',
      tab: SettingsTab.system,
      cardId: 'system.language',
      keywords: ['שפה', 'אנגלית', 'עברית', 'language', 'english', 'hebrew'],
    ),
    SettingsSearchEntry(
      id: 'system.versions.app',
      title: 'גרסת תוכנה',
      subtitle: 'גרסת אוצריא המותקנת',
      tab: SettingsTab.system,
      cardId: 'system.versions',
      keywords: ['גרסה', 'version'],
    ),
    SettingsSearchEntry(
      id: 'system.versions.library',
      title: 'גרסת ספרייה',
      subtitle: 'גרסת מאגר הספרים וכמות ספרי הספרייה והספרים האישיים',
      tab: SettingsTab.system,
      cardId: 'system.versions',
      keywords: ['גרסה', 'ספריה', 'ספרים', 'ספרים אישיים', 'כמות'],
    ),
    SettingsSearchEntry(
      id: 'system.updates.network_mode',
      title: 'סינכרון ומצב רשת',
      subtitle: 'מקוון / מנותק לחלוטין מהרשת',
      tab: SettingsTab.system,
      cardId: 'system.updates',
      keywords: ['רשת', 'אופליין', 'אונליין', 'מקוון', 'מנותק'],
    ),
    SettingsSearchEntry(
      id: 'system.updates.software',
      title: 'עדכוני תוכנה וספרים',
      subtitle: 'הפעלת עדכוני תוכנה וספרים אוטומטיים',
      tab: SettingsTab.system,
      cardId: 'system.updates',
      keywords: ['עדכון', 'גרסה', 'מופעל', 'לא מופעל'],
    ),
    SettingsSearchEntry(
      id: 'system.updates.library_sync',
      title: 'סינכרון הספרייה באופן אוטומטי',
      subtitle: 'עדכון מסד הנתונים של הספרייה אוטומטית',
      tab: SettingsTab.system,
      cardId: 'system.updates',
      keywords: ['סנכרון', 'ספריה', 'אוטומטי', 'מופעל', 'לא מופעל'],
    ),
    SettingsSearchEntry(
      id: 'system.reports.email',
      title: 'כתובת דואר אלקטרוני לזיהוי',
      subtitle: 'דואר אלקטרוני לזיהוי בדיווחי טעויות',
      tab: SettingsTab.system,
      cardId: 'system.reports',
      expandSection: 'books',
      keywords: ['מייל', 'דיווח', 'דואר אלקטרוני', 'email'],
    ),
    SettingsSearchEntry(
      id: 'system.reports.queue_offline',
      title: 'שמירת דיווחים אוטומטית כשאין חיבור',
      subtitle: 'תור אוטומטי לדיווחים במצב אופליין',
      tab: SettingsTab.system,
      cardId: 'system.reports',
      expandSection: 'books',
      keywords: ['דיווח', 'אופליין', 'תור', 'מופעל', 'לא מופעל'],
    ),
    SettingsSearchEntry(
      id: 'system.reports.pending',
      title: 'ניהול דיווחים שמורים',
      subtitle: 'צפיה ושליחה של דיווחים שעדיין לא נשלחו',
      tab: SettingsTab.system,
      cardId: 'system.reports',
      expandSection: 'manage',
      keywords: ['דיווח', 'תור', 'שליחה'],
    ),
    SettingsSearchEntry(
      id: 'system.reports.sent',
      title: 'דיווחים שנשלחו',
      subtitle: 'היסטוריית דיווחים שנשלחו',
      tab: SettingsTab.system,
      cardId: 'system.reports',
      expandSection: 'books',
      keywords: ['דיווח', 'היסטוריה'],
    ),
    SettingsSearchEntry(
      id: 'system.appReports.open',
      title: 'דווח על תקלה בתוכנה',
      subtitle: 'תקלה, קריסה, בעיית ביצועים או הצעה לשיפור',
      tab: SettingsTab.system,
      cardId: 'system.reports',
      keywords: ['דיווח', 'באג', 'תקלה', 'קריסה', 'github'],
    ),
    SettingsSearchEntry(
      id: 'system.appReports.crash_mode',
      title: 'דיווח אחרי קריסה או תקיעה',
      subtitle: 'מה לעשות כשהתוכנה נסגרת בלי סגירה מסודרת או מפסיקה להגיב',
      tab: SettingsTab.system,
      cardId: 'system.reports',
      expandSection: 'app',
      keywords: ['קריסה', 'תקיעה', 'דיווח', 'אוטומטי', 'שאל'],
    ),
    SettingsSearchEntry(
      id: 'system.searchFeedback.consent',
      title: 'שיפור המנגנון',
      subtitle: 'שליחת נתוני שימוש לשיפור החיפוש',
      tab: SettingsTab.system,
      cardId: 'system.searchFeedback',
      keywords: ['פרטיות', 'נתוני שימוש', 'אנונימי', 'הסכמה'],
    ),
    SettingsSearchEntry(
      id: 'system.semanticData.status',
      title: 'נתוני {name}',
      subtitle: 'הורדת הנתונים, הרישיון ומחיקת הנתונים',
      args: {'name': kSemanticSearchModeName},
      tab: SettingsTab.system,
      cardId: 'system.semanticData',
      keywords: ['סמנטי', 'הורדה', 'רישיון'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup',
      title: 'גיבוי אוטומטי',
      subtitle: 'תדירות גיבוי + יצירה ושחזור גיבוי',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup',
      keywords: [
        'גיבוי',
        'שחזור',
        'backup',
        'ללא',
        'שבועי',
        'חודשי',
        'תדירות',
      ],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.mode',
      title: 'מצב גיבוי',
      subtitle: 'גבה הכל / מותאם אישית',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup.mode',
      keywords: ['גיבוי', 'הכל', 'מותאם אישית'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.settings',
      title: 'גיבוי הגדרות',
      subtitle: 'כולל את כלל הגדרות התוכנה',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup.options.settings',
      keywords: ['גיבוי', 'הגדרות'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.bookmarks',
      title: 'גיבוי סימניות',
      subtitle: 'כל הסימניות שנשמרו',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup.options.bookmarks',
      keywords: ['גיבוי', 'סימניות'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.history',
      title: 'גיבוי היסטוריה',
      subtitle: 'היסטוריית הלימוד',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup.options.history',
      keywords: ['גיבוי', 'היסטוריה', 'לימוד'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.notes',
      title: 'גיבוי הערות אישיות',
      subtitle: 'כל ההערות האישיות שלך',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup.options.notes',
      keywords: ['גיבוי', 'הערות'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.workspaces',
      title: 'גיבוי שולחנות עבודה',
      subtitle: 'כל שולחנות העבודה',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup.options.workspaces',
      keywords: ['גיבוי', 'שולחנות עבודה', 'workspace'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.shamor_zachor',
      title: 'גיבוי שמור וזכור',
      subtitle: 'ספרים ומעקב לימוד',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup.options.shamor_zachor',
      keywords: ['גיבוי', 'שמור וזכור', 'מעקב לימוד'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.create',
      title: 'צור גיבוי עכשיו',
      subtitle: 'יצירת קובץ גיבוי באופן ידני',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      keywords: ['גיבוי', 'יצירה', 'ידני', 'export'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.restore',
      title: 'שחזר מגיבוי',
      subtitle: 'שחזור הנתונים מקובץ גיבוי',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      keywords: ['שחזור', 'גיבוי', 'restore', 'import'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.retention',
      title: 'ניקוי גיבויים ישנים',
      subtitle: 'מדיניות שמירת גיבויים ומיזוגם לארכיון',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      expandSection: 'backup.retention',
      keywords: ['גיבוי', 'ניקוי', 'רוטציה', 'ארכיון', 'מקום', 'חסכוני'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.backup.archive_restore',
      title: 'שחזר מהארכיון',
      subtitle: 'שחזור כל הנתונים שגובו אי-פעם, כולל פריטים שנמחקו',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      keywords: ['שחזור', 'ארכיון', 'גיבוי', 'היסטוריה'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.cypher',
      title: 'מצב סייפר',
      subtitle: 'נעילת הגדרות בסיסמה',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      keywords: ['נעילה', 'סיסמה', 'הגנה', 'מופעל', 'לא מופעל', 'מוגן'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.cypher.toggle',
      title: 'הפעל מצב סייפר',
      subtitle: 'הפעלה/השבתה של נעילת ההגדרות',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      keywords: ['סייפר', 'מצב מוגן', 'מופעל', 'לא מופעל', 'נעילה'],
    ),
    SettingsSearchEntry(
      id: 'system.advanced.cypher.password',
      title: 'סיסמה',
      subtitle: 'הגדרת או שינוי סיסמת מצב סייפר',
      tab: SettingsTab.system,
      cardId: 'system.advanced',
      keywords: ['סיסמה', 'סייפר', 'password', 'שינוי סיסמה'],
    ),
    SettingsSearchEntry(
      id: 'system.versions.tour',
      title: 'סיור מודרך להכרת התוכנה',
      subtitle: 'הפעל סיור מודרך להדרכה והכרת כל מסכי אוצריא',
      tab: SettingsTab.system,
      cardId: 'system.versions',
      keywords: ['סיור', 'הדרכה', 'tour', 'מודרך'],
    ),
    SettingsSearchEntry(
      id: 'system.reset',
      title: 'איפוס הגדרות',
      subtitle: 'מחיקת כל ההגדרות וחזרה למצב ההתחלתי',
      tab: SettingsTab.system,
      cardId: 'system.reset',
      keywords: ['איפוס', 'reset'],
    ),
  ];

  @override
  State<SystemSettingsTab> createState() => _SystemSettingsTabState();
}

class _SystemSettingsTabState extends State<SystemSettingsTab> {
  final GlobalKey _networkModeTileKey = GlobalKey();
  final GlobalKey _backupHeaderKey = GlobalKey();

  late _BackupMode _selectedBackupMode =
      context.read<SettingsBloc>().state.backupIncludesAllSections
      ? _BackupMode.all
      : _BackupMode.custom;

  /// הבורר "גבה הכל / מותאם אישית" הוא בחירה מקומית, ומתעדכן רק כשסעיפי
  /// הגיבוי עצמם משתנים בבלוק (כאן, בחלון אחר, בשחזור).
  late final StreamSubscription<SettingsState> _settingsSubscription;

  // ── גיבוי (expandable) ─────────────────────────────────────────────────────
  bool _isBackupExpanded = false;
  BackupStatus? _backupStatus;
  BackupOverview? _backupOverview;
  bool _isRunningMaintenance = false;
  bool _isCreatingBackup = false;

  // ── גרסאות ────────────────────────────────────────────────────────────────
  String? _appVersion;
  String? _libraryVersion;
  ({int library, int personal})? _bookCounts;
  bool _checkingSoftwareUpdate = false;
  bool _checkingLibraryUpdate = false;
  static const _backupFolderName = 'תיקיית גיבוי';

  String _resolvedBackupPath = '';
  String _defaultBackupPath = '';

  /// הבלוק של התהליך, נקרא פעם אחת: העברת תיקיית הגיבוי ממשיכה גם אם הלשונית
  /// נסגרה בינתיים, והנתיב החדש עדיין צריך להישמר.
  late final SettingsBloc _settingsBloc;

  @override
  void initState() {
    super.initState();
    SettingsSearchRegistry.instance.registerAnchor(
      'system.backup',
      _backupHeaderKey,
    );
    SettingsSearchRegistry.instance.registerSectionOpener(
      'system.advanced',
      _openAdvancedSection,
    );
    _settingsBloc = context.read<SettingsBloc>();
    var backupSections = _settingsBloc.state.backupSections;
    var backupPath = _settingsBloc.state.backupPath;
    _settingsSubscription = _settingsBloc.stream.listen((state) {
      if (!mapEquals(state.backupSections, backupSections)) {
        backupSections = state.backupSections;
        setState(() {
          _selectedBackupMode = state.backupIncludesAllSections
              ? _BackupMode.all
              : _BackupMode.custom;
        });
      }
      if (state.backupPath != backupPath) {
        backupPath = state.backupPath;
        _loadResolvedBackupPath();
      }
    });
    _loadVersionInfo();
    _loadBackupStatus();
    _loadResolvedBackupPath();
    AppPaths.getDefaultBackupPath().then((p) {
      if (mounted) setState(() => _defaultBackupPath = p);
    });
  }

  void _loadResolvedBackupPath() {
    AppPaths.getBackupPath().then((path) {
      if (mounted) setState(() => _resolvedBackupPath = path);
    });
  }

  /// התרגום נעשה כאן ולא בטעינה: `context.settingsText` בגוף הסינכרוני של
  /// [_loadVersionInfo] רץ בתוך `initState` ושם רישום תלות ב-InheritedWidget זורק.
  String _libraryVersionLabel(BuildContext context) {
    final version = _libraryVersion;
    if (version == null) return context.settingsText('טוען...');
    if (version == 'unknown') return context.settingsText('לא ידוע');
    return version;
  }

  Future<void> _loadVersionInfo() async {
    final packageInfo = await PackageInfo.fromPlatform();
    final dataService = DataCollectionService();
    final libVersion = await dataService.readLibraryVersion();

    var counts = (library: 0, personal: 0);
    try {
      final library = await DataRepository.instance.library;
      final books = library.getAllBooks();
      final personal = books.where((book) => book.isPersonalBook).length;
      counts = (library: books.length - personal, personal: personal);
    } catch (_) {
      // נשארים אפסים.
    }

    if (!mounted) return;
    setState(() {
      _appVersion = appReleaseVersion(packageInfo);
      _libraryVersion = libVersion;
      _bookCounts = counts;
    });
  }

  Future<void> _checkUpdatesNow(
    Future<String?> Function() check,
    void Function(bool checking) setChecking,
  ) async {
    setState(() => setChecking(true));
    final message = await check();
    if (!mounted) return;
    setState(() => setChecking(false));
    if (message != null) UiSnack.show(message);
  }

  @override
  void dispose() {
    SettingsSearchRegistry.instance.unregisterAnchor(
      'system.backup',
      _backupHeaderKey,
    );
    SettingsSearchRegistry.instance.unregisterSectionOpener(
      'system.advanced',
      _openAdvancedSection,
    );
    unawaited(_settingsSubscription.cancel());
    super.dispose();
  }

  void _openAdvancedSection(String section, {bool Function()? isCurrent}) {
    if (!mounted || isCurrent?.call() == false) return;
    if (section != 'backup' && !section.startsWith('backup.')) return;
    setState(() {
      _isBackupExpanded = true;
      if (section.startsWith('backup.options.')) {
        _selectedBackupMode = _BackupMode.custom;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || isCurrent?.call() == false) return;
      // The expanded rows must contribute to the scroll extent first.
      await Future<void>.delayed(AppTokens.animNormal);
      if (!mounted || isCurrent?.call() == false) return;
      await SettingsSearchRegistry.instance.scrollAndHighlight(
        'system.$section',
        isCurrent: isCurrent,
      );
    });
  }

  Future<void> _loadBackupStatus() async {
    final status = await BackupService.analyzeBackupStatus();
    if (!mounted) return;
    setState(() => _backupStatus = status);
    final overview = await BackupMaintenance.getOverview();
    if (!mounted) return;
    setState(() => _backupOverview = overview);
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }

  String _buildOverviewSubtitle(RetentionProfile profile) {
    final base = switch (profile) {
      RetentionProfile.economy => context.settingsText(
        'שמירה מצומצמת — גיבויים ישנים ממוזגים לארכיון מוקדם',
      ),
      RetentionProfile.balanced => context.settingsText(
        'שבוע מלא, חודשיים שבועי, שנה חודשי — הישן ממוזג לארכיון',
      ),
      RetentionProfile.keepAll => context.settingsText('שום גיבוי לא נמחק'),
    };
    final overview = _backupOverview;
    if (overview == null) return base;
    final parts = [
      context.settingsText(
        '{count} גיבויים',
        args: {'count': overview.backupCount},
      ),
      if (overview.archiveExists) context.settingsText('ארכיון'),
      _formatBytes(overview.totalBytes),
    ];
    final now = context.settingsText(
      'כעת: {parts}',
      args: {'parts': parts.join(' · ')},
    );
    return '$base\n$now';
  }

  Future<void> _openBooksListDialog(BuildContext context) async {
    try {
      final library = await DataRepository.instance.library;
      if (!context.mounted) return;
      await showBooksListDialog(
        context: context,
        books: library.getAllBooks(),
      );
    } catch (e) {
      if (!mounted) return;
      UiSnack.showError(SettingsMessages.booksListLoadError(e));
    }
  }

  String? _buildAutoBackupSubtitle(String frequency) {
    final status = _backupStatus;
    if (status == null) return null;

    if (status.lastBackupDate == null) {
      return context.settingsText(
        'לא נמצא קובץ גיבוי במערכת. מומלץ ליצור גיבוי כדי לשמור על הנתונים שלך.',
      );
    }

    if (frequency == 'none') {
      final dateStr = getHebrewDateFormattedAsString(status.lastBackupDate!);
      return context.settingsText(
        'גיבוי אוטומטי מושבת. הגיבוי האחרון נוצר ב{date}.',
        args: {'date': dateStr},
      );
    }

    if (frequency == 'daily') {
      return context.settingsText('הגיבוי מתבצע כל יום.');
    }

    final thresholdDays = frequency == 'weekly' ? 7 : 30;
    final isUpToDate =
        DateTime.now().difference(status.lastBackupDate!).inDays <=
        thresholdDays;
    final isWeekly = frequency == 'weekly';
    final unitLabel = context.settingsText(isWeekly ? 'שבוע' : 'חודש');

    if (isUpToDate) {
      return context.settingsText(
        'הגיבוי מתבצע כל {unit}, ומעודכן לשינויים האחרונים.',
        args: {'unit': unitLabel},
      );
    }
    if (!status.hasSignificantChanges) {
      return context.settingsText(
        'הגיבוי מתבצע כל {unit}, ואינו מעודכן לשינויים האחרונים - לא קרו הרבה שינויים.',
        args: {'unit': unitLabel},
      );
    }
    final recommendedUnitLabel = context.settingsText(
      isWeekly ? 'יומי' : 'שבועי',
    );
    return context.settingsText(
      'הגיבוי מתבצע כל {unit} ואינו מעודכן, מומלץ להגדיר גיבוי {recommended}.',
      args: {'unit': unitLabel, 'recommended': recommendedUnitLabel},
    );
  }

  /// בלי context: נקרא גם אחרי await moveDirectory, כשהלשונית אולי כבר סגורה.
  Future<void> _setBackupPath(String path) async =>
      _settingsBloc.add(UpdateBackupPath(path));

  bool _shouldInclude(String key) =>
      context.read<SettingsBloc>().state.backupIncludes(key);

  // ════════════════════════════════════════════════════════════════════════════
  //  BUILD
  // ════════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, state) {
        return BlocListener<LibraryBloc, LibraryState>(
          // הספרייה נטענת מחדש אחרי עדכון/החלפת מיקום — בלי ריענון כאן
          // כרטיס "מערכת" ממשיך להציג גרסת ספרייה ישנה (issue #895).
          listenWhen: LibraryState.reloadCompleted,
          listener: (context, libraryState) => _loadVersionInfo(),
          child: SettingsTabScrollView(
            child: ToolPanelWrapper(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // שפת ממשק התוכנה (#7049: הועבר מלשונית "מראה").
                  SettingsCard(
                    cardId: 'system.language',
                    title: context.settingsText('שפת ההגדרות'),
                    children: [
                      SettingsDropdownTile<String>(
                        icon: OtzariaIcons.alef_latin_a_24_filled,
                        title: context.settingsText('שפת ההגדרות'),
                        subtitle: context.settingsText(
                          'שורת הכותרת, סרגל הניווט, ההגדרות, הדיאלוגים וטופסי הדיווח; '
                          'תוכן הספרים והדיווחים אינו מתורגם',
                        ),
                        value: state.settingsLanguageCode,
                        entries: [
                          AppMenuEntry(
                            value: kSettingsLanguageSystemCode,
                            label: context.settingsText('אוטומטי'),
                            subtitle: context.settingsText(
                              'לפי שפת מערכת ההפעלה',
                            ),
                          ),
                          // נבנה מהרשימה עצמה, כך ששפה חדשה מופיעה מאליה.
                          for (final language in SettingsLanguage.values)
                            AppMenuEntry(
                              value: language.code,
                              label: language.label,
                            ),
                        ],
                        onSelected: (code) {
                          if (code == null) return;
                          context.read<SettingsBloc>().add(
                            UpdateSettingsLanguageCode(code),
                          );
                        },
                      ),
                    ],
                  ),

                  // 1. גרסאות + נתיב ספרייה
                  _buildVersionAndPathSection(context, state),

                  // מוצגים רק בחלק מההתקנות.
                  const PortableShortcutPanel(),

                  // 2. עדכוני מערכת (רשת + עדכון מפתחים)
                  _buildSystemUpdatesSection(context, state),

                  // 3. דיווחים (טעויות בספרים, תוכנה ותוספים)
                  const ReportsCard(),

                  const SearchFeedbackPanel(),

                  const SemanticDataPanel(),

                  // 4. מתקדם (גיבוי + מצב סייפר)
                  _buildAdvancedSection(context, state),

                  // 6. איפוס
                  _buildResetSection(context),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ════════════════════════════════════════════════════════════════════════════
  //  2. עדכוני מערכת (רשת + עדכון מפתחים)
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildSystemUpdatesSection(BuildContext context, SettingsState state) {
    return SettingsCard(
      cardId: 'system.updates',
      title: context.settingsText('עדכוני מערכת'),
      children: [
        KeyedSubtree(
          key: _networkModeTileKey,
          child: SettingsSegmentedTile<bool>(
            title: context.settingsText('סינכרון ומצב רשת'),
            options: [
              SegmentOption<bool>(
                value: false,
                label: context.settingsText('מקוון'),
                icon: FluentIcons.wifi_1_24_regular,
                subtitle: context.settingsText('התוכנה יכולה להתחבר לרשת'),
              ),
              SegmentOption<bool>(
                value: true,
                label: context.settingsText('מנותק'),
                icon: FluentIcons.wifi_off_24_regular,
                subtitle: context.settingsText('התוכנה מנותקת לגמרי מהרשת'),
              ),
            ],
            currentValue: state.isOfflineMode,
            onChanged: (value) {
              context.read<SettingsBloc>().add(UpdateOfflineMode(value));
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                final ctx = _networkModeTileKey.currentContext;
                if (ctx != null) {
                  Scrollable.ensureVisible(
                    ctx,
                    duration: AppMotion.duration(
                      ctx,
                      AppTokens.animPanelOpacity,
                    ),
                    alignment: 0.0,
                  );
                }
              });
            },
          ),
        ),
        if (defaultTargetPlatform == TargetPlatform.android)
          const DownloadNetworkSettingsTile(),
        SettingsSwitchTile(
          icon: FluentIcons.arrow_download_24_regular,
          title: context.settingsText('עדכוני תוכנה וספרים'),
          subtitle: state.isOfflineMode
              ? context.settingsText('מושבת במצב מנותק')
              : state.softwareAndBookUpdatesEnabled
              ? context.settingsText('עדכוני תוכנה וספרים פעילים')
              : context.settingsText('עדכוני מערכת של התוכנה והספרים מושבתים'),
          value: state.canUseSoftwareAndBookUpdates,
          enabled: !state.isOfflineMode,
          onChanged: state.isOfflineMode
              ? null
              : (value) {
                  context.read<SettingsBloc>().add(
                    UpdateSoftwareAndBookUpdatesEnabled(value),
                  );
                },
        ),
        if (state.canUseSoftwareAndBookUpdates)
          SettingsSegmentedTile<String>(
            icon: FluentIcons.clock_24_regular,
            title: context.settingsText('תדירות בדיקת עדכונים'),
            subtitle: context.settingsText(
              'חל על הבדיקה האוטומטית של עדכוני התוכנה והספרייה בעליית התוכנה',
            ),
            options: [
              SegmentOption<String>(
                value: UpdateCheckFrequency.everyLaunch.storageValue,
                label: context.settingsText('בכל הפעלה'),
              ),
              SegmentOption<String>(
                value: UpdateCheckFrequency.daily.storageValue,
                label: context.settingsText('פעם ביום'),
              ),
              SegmentOption<String>(
                value: UpdateCheckFrequency.weekly.storageValue,
                label: context.settingsText('פעם בשבוע'),
              ),
            ],
            currentValue: UpdateCheckFrequency.fromStorage(
              state.updateCheckFrequency,
            ).storageValue,
            onChanged: (value) => context.read<SettingsBloc>().add(
              UpdateUpdateCheckFrequency(value),
            ),
          ),
        if (!(Platform.isAndroid || Platform.isIOS) &&
            state.canUseSoftwareAndBookUpdates) ...[
          SettingsSwitchTile(
            icon: FluentIcons.arrow_sync_24_regular,
            title: context.settingsText('סינכרון הספרייה באופן אוטומטי'),
            subtitle: state.autoSync
                ? context.settingsText(
                    'מסד הנתונים של הספרייה יתעדכן אוטומטית בטעינת הספרייה',
                  )
                : context.settingsText(
                    'סינכרון הספרייה לא יופעל אוטומטית, אך עדיין אפשר להפעיל סינכרון ידני',
                  ),
            value: state.autoSync,
            onChanged: (value) =>
                context.read<SettingsBloc>().add(UpdateAutoSync(value)),
          ),
        ],
      ],
    );
  }

  // ════════════════════════════════════════════════════════════════════════════
  //  2. גרסאות + נתיב ספרייה
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildVersionAndPathSection(
    BuildContext context,
    SettingsState state,
  ) {
    final managedUpdate = ManagedUpdateScope.maybeOf(context);
    return SettingsCard(
      cardId: 'system.versions',
      title: context.settingsText('מערכת אוצריא'),
      children: [
        SettingsActionTile.text(
          icon: OtzariaIcons.otzaria_icon_24_regular,
          title: context.settingsText('גרסת תוכנה'),
          subtitle: _appVersion ?? context.settingsText('טוען...'),
          subtitleLtr: _appVersion != null,
          actions: [
            if (state.canUseSoftwareAndBookUpdates && managedUpdate != null)
              ActionButton.ghost(
                icon: FluentIcons.arrow_sync_24_regular,
                text: context.settingsText('בדוק עדכונים'),
                isLoading: _checkingSoftwareUpdate,
                onPressed: _checkingSoftwareUpdate
                    ? null
                    : () => _checkUpdatesNow(
                        () => softwareUpdateCheckMessage(
                          managedUpdate.checkForUpdate,
                        ),
                        (v) => _checkingSoftwareUpdate = v,
                      ),
              ),
            ActionButton.ghost(
              icon: FluentIcons.history_24_regular,
              text: context.settingsText('יומן שינויים'),
              onPressed: () => _showChangelogDialog(context),
            ),
          ],
        ),
        if (Platform.isAndroid) const AndroidUpdateSettingsTile(),
        SettingsActionTile.text(
          icon: OtzariaIcons.library_info_24_regular,
          title: context.settingsText(
            'גרסת ספרייה {version}',
            args: {'version': _libraryVersionLabel(context)},
          ),
          subtitle: _bookCounts != null
              ? [
                  context.settingsText(
                    '{count} ספרים',
                    args: {'count': _bookCounts!.library},
                  ),
                  context.settingsText(
                    '{count} ספרים אישיים',
                    args: {'count': _bookCounts!.personal},
                  ),
                ].join(' · ')
              : context.settingsText('טוען...'),
          actions: [
            if (state.canUseSoftwareAndBookUpdates)
              ActionButton.ghost(
                icon: FluentIcons.arrow_sync_24_regular,
                text: context.settingsText('בדוק עדכונים'),
                isLoading: _checkingLibraryUpdate,
                onPressed: _checkingLibraryUpdate
                    ? null
                    : () => _checkUpdatesNow(
                        () => libraryUpdateCheckMessage(
                          context.read<LibraryUpdateBloc>(),
                        ),
                        (v) => _checkingLibraryUpdate = v,
                      ),
              ),
            ActionButton.ghost(
              icon: FluentIcons.sparkle_24_regular,
              text: context.settingsText('מה חדש בגרסת הספרייה'),
              onPressed: () => LibraryChangesNotes.instance.showAll(context),
            ),
            if (_bookCounts != null)
              ActionButton.ghost(
                icon: OtzariaIcons.list_24_regular,
                text: context.settingsText('הצג רשימה'),
                onPressed: () => _openBooksListDialog(context),
              ),
          ],
        ),
        SettingsActionTile.text(
          icon: FluentIcons.sparkle_24_regular,
          title: context.settingsText('סיור מודרך להכרת התוכנה'),
          subtitle: context.settingsText(
            'הפעל סיור מודרך להדרכה והכרת כל מסכי אוצריא',
          ),
          actions: [
            ActionButton.recommended(
              icon: FluentIcons.play_24_regular,
              text: context.settingsText('הפעל'),
              onPressed: () {
                final libraryLoaded = !context
                    .read<NavigationBloc>()
                    .state
                    .isLibraryEmpty;
                context.read<NavigationBloc>().add(
                  const CheckLibrary(),
                );
                context.read<TourCubit>().restart(libraryLoaded: libraryLoaded);
              },
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _createBackup() async {
    // הכפתור מושבת בזמן ההרצה (isLoading), אבל קיצור או לחיצה כפולה מהירה
    // יכולים להגיע לפני הבנייה מחדש; שתי יצירות במקביל כותבות לאותו קובץ.
    if (_isCreatingBackup) return;
    setState(() => _isCreatingBackup = true);
    try {
      final result = await BackupService.createBackup(
        includeSettings: _shouldInclude(SettingsRepository.keyBackupSettings),
        includeBookmarks: _shouldInclude(SettingsRepository.keyBackupBookmarks),
        includeHistory: _shouldInclude(SettingsRepository.keyBackupHistory),
        includeNotes: _shouldInclude(SettingsRepository.keyBackupNotes),
        includeWorkspaces: _shouldInclude(
          SettingsRepository.keyBackupWorkspaces,
        ),
        includeShamorZachor: _shouldInclude(
          SettingsRepository.keyBackupShamorZachor,
        ),
        includePlugins: _shouldInclude(SettingsRepository.keyBackupPlugins),
      );
      if (!mounted) return;
      final backupPath = result.path;
      final file = File(backupPath);
      final exists = await file.exists();
      final size = exists ? await file.length() : 0;
      if (!mounted) return;
      if (exists) {
        _loadBackupStatus();
        final oversized = result.oversizedPlugins;
        final partial =
            result.skippedSections.isNotEmpty || oversized.isNotEmpty;
        final sizeStr = '${(size / 1024).toStringAsFixed(1)} KB';
        final message = partial
            ? SettingsMessages.partialBackupSaved(
                sizeStr,
                [
                  ...result.skippedSections,
                  if (oversized.isNotEmpty)
                    SettingsMessages.backupPluginsTooLarge(oversized),
                ].join(", "),
              )
            : SettingsMessages.backupSaved(sizeStr);
        // במובייל תיקיית הגיבוי פנימית ונמחקת עם האפליקציה — הפעולה
        // מייצאת עותק למיקום שהמשתמש בוחר (SAF) במקום לפתוח סייר קבצים.
        final isMobile = Platform.isAndroid || Platform.isIOS;
        UiSnack.showWithAction(
          message: message,
          actionLabel: isMobile
              ? context.settingsText('ייצא קובץ')
              : context.settingsText('פתח מיקום קובץ'),
          onAction: () async {
            if (isMobile) {
              await _exportBackupFile(file);
              return;
            }
            await openInFileManager(file.parent.path);
          },
          icon: FluentIcons.checkmark_circle_24_regular,
        );
      }
    } catch (e) {
      if (!mounted) return;
      UiSnack.showError(SettingsMessages.backupCreateError(e));
    } finally {
      if (mounted) setState(() => _isCreatingBackup = false);
    }
  }

  /// מייצא עותק של קובץ הגיבוי למיקום שהמשתמש בוחר (דיאלוג שמירה של המערכת).
  Future<void> _exportBackupFile(File file) async {
    try {
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final path = await saveFileWithExtension(
        context: context,
        fileName: p.basename(file.path),
        extension: 'json',
        bytes: bytes,
        directoryPurpose: 'backup.export',
      );
      if (path == null || !mounted) return;
      UiSnack.showSuccess(SettingsMessages.backupExported);
    } catch (e) {
      if (!mounted) return;
      UiSnack.showError(SettingsMessages.backupExportError(e));
    }
  }

  /// שחזור מקובץ גיבוי שהמשתמש בוחר — הדרך היחידה לשחזר אחרי התקנה מחדש
  /// במובייל, שבו תיקיית הגיבוי הפנימית נמחקת עם האפליקציה.
  Future<void> _restoreFromPickedFile() async {
    final result = await withFilePickerOwner(
      context,
      (picker) => picker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
        windowsOptions: modalWindowsOptions(context),
        linuxOptions: kModalLinuxOptions,
      ),
      directoryPurpose: 'backup.restore',
    );
    final filePath = result?.path;
    if (filePath == null || !mounted) return;

    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('שחזור מגיבוי?'),
      content: context.settingsText(
        'פעולה זו תחליף את הנתונים הקיימים בנתונים מקובץ הגיבוי שנבחר.',
      ),
      subtitle: context.settingsText('פעולה זו אינה הפיכה!'),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('שחזר'),
    );
    if (confirmed != true) return;

    await _performRestore(filePath);
  }

  /// ייבוא ממזג מגיבוי של מכשיר אחר — מוסיף פריטים ואינו מוחק דבר, ולכן
  /// דיאלוג רגיל ולא אזהרה.
  Future<void> _importMergeFromPickedFile() async {
    final result = await withFilePickerOwner(
      context,
      (picker) => picker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
        windowsOptions: modalWindowsOptions(context),
        linuxOptions: kModalLinuxOptions,
      ),
      directoryPurpose: 'backup.merge',
    );
    final filePath = result?.path;
    if (filePath == null || !mounted) return;

    final confirmed = await showTwoActionsDialog(
      context: context,
      title: context.settingsText('ייבוא ממכשיר אחר?'),
      icon: FluentIcons.arrow_import_24_regular,
      content: context.settingsText(
        'הסימניות, ההערות, ההיסטוריה ושולחנות העבודה שבקובץ יתווספו לנתונים '
        'הקיימים. שום דבר לא יימחק, ההגדרות והכרטיסיות הפתוחות לא ישתנו, '
        'ושולחנות העבודה שבקובץ ייווספו כשולחנות חדשים.',
      ),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('ייבא'),
    );
    if (confirmed != true) return;

    await _performRestore(filePath, mode: BackupImportMode.merge);
  }

  Future<void> _restoreBackup() => BackupRestoreFlow.restoreLatest(context);

  /// שחזור מהארכיון הממוזג — כולל פריטים שנמחקו בעבר, ולכן אזהרה נפרדת.
  Future<void> _restoreFromArchive() async {
    final archivePath = await BackupService.getArchivePathIfExists();
    if (!mounted) return;
    if (archivePath == null) {
      UiSnack.show(SettingsMessages.archiveNotCreatedYet);
      return;
    }

    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('שחזור מהארכיון?'),
      content: context.settingsText(
        'הארכיון מאחד את כל הגיבויים הישנים, ולכן הוא כולל גם פריטים '
        '(סימניות, הערות, תוספים ועוד) שנמחקו מאז בכוונה — הם ישוחזרו גם הם.',
      ),
      subtitle: context.settingsText('פעולה זו אינה הפיכה!'),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('שחזר הכל'),
    );
    if (confirmed != true) return;

    await _performRestore(archivePath);
  }

  /// סיכום הייבוא הממזג — בלי הפירוט המשתמש אינו יודע אם נוסף משהו בכלל.
  Future<void> _showImportSummary(
    BackupImportCounts added,
    List<String> skipped,
  ) async {
    final items = <String>[
      if (added.bookmarks > 0)
        context.settingsText(
          '{count} סימניות',
          args: {'count': added.bookmarks},
        ),
      if (added.bookmarkGroups > 0)
        context.settingsText(
          '{count} קבוצות סימניות',
          args: {'count': added.bookmarkGroups},
        ),
      if (added.notes > 0)
        context.settingsText('{count} הערות', args: {'count': added.notes}),
      if (added.notesUpdated > 0)
        context.settingsText(
          '{count} הערות עודכנו לגרסה חדשה יותר',
          args: {'count': added.notesUpdated},
        ),
      if (added.history > 0)
        context.settingsText(
          '{count} רשומות היסטוריה',
          args: {'count': added.history},
        ),
      if (added.workspaces > 0)
        context.settingsText(
          '{count} שולחנות עבודה',
          args: {'count': added.workspaces},
        ),
      if (added.plugins > 0)
        context.settingsText('{count} תוספים', args: {'count': added.plugins}),
      if (added.shamorZachorBooks > 0)
        context.settingsText(
          '{count} ספרים בשמור וזכור',
          args: {'count': added.shamorZachorBooks},
        ),
    ];

    final content = [
      if (items.isEmpty)
        context.settingsText(
          'לא נוסף דבר — כל מה שבקובץ כבר קיים במכשיר זה.',
        )
      else
        context.settingsText(
          'נוספו: {items}.',
          args: {'items': items.join(', ')},
        ),
      if (added.skipped > 0)
        context.settingsText(
          '{count} רשומות פגומות בקובץ לא יובאו.',
          args: {'count': added.skipped},
        ),
      if (skipped.isNotEmpty)
        context.settingsText(
          'סעיפים שלא ניתן היה לייבא: {items}.',
          args: {'items': skipped.join(", ")},
        ),
      if (added.plugins > 0)
        context.settingsText(
          'התוספים שוחזרו מושבתים. יש להפעיל אותם בהגדרות ← ניהול כלים, '
          'ולתת מחדש גישה לתיקיות אם נדרשת.',
        ),
      context.settingsText('האפליקציה תיטען מחדש כעת.'),
    ].join('\n\n');

    await showSingleActionDialog(
      context: context,
      title: context.settingsText('הייבוא הושלם'),
      icon: FluentIcons.arrow_clockwise_24_regular,
      content: content,
      confirmText: context.settingsText('טען מחדש'),
    );
    if (!mounted) return;
    await resetRuntimeStateForAppRestart();
    if (!mounted) return;
    AppQuit.restartAll(
      context,
      afterRestart: WebViewEnvironmentHolder.disposeForAppRestart,
    );
  }

  Future<void> _performRestore(
    String filePath, {
    BackupImportMode mode = BackupImportMode.replace,
  }) async {
    try {
      final result = await BackupRestoreFlow.restoreWithProgress(
        context,
        filePath,
        mode: mode,
      );
      if (!mounted) return;
      final added = result.added;
      if (added != null) {
        await _showImportSummary(added, result.skippedSections);
        return;
      }
      await BackupRestoreFlow.showResultAndRestart(context, result);
    } catch (e) {
      if (!mounted) return;
      UiSnack.showError(SettingsMessages.backupRestoreError(e));
    }
  }

  /// "נקה עכשיו" — רוטציה, מיזוג לארכיון ואיסוף קבצים יתומים.
  Future<void> _runMaintenanceNow() async {
    setState(() => _isRunningMaintenance = true);
    try {
      final result = await BackupMaintenance.runMaintenance();
      if (!mounted) return;
      final actions = <String>[
        if (result.mergedIntoArchive > 0)
          SettingsMessages.backupsMergedToArchive(result.mergedIntoArchive),
        if (result.deletedBackups > 0)
          SettingsMessages.backupFilesDeleted(result.deletedBackups),
        if (result.freedBytes > 0)
          SettingsMessages.backupSpaceFreed(_formatBytes(result.freedBytes)),
      ];
      UiSnack.show(
        actions.isEmpty ? SettingsMessages.nothingToClean : actions.join(', '),
      );
      await _loadBackupStatus();
    } catch (e) {
      if (!mounted) return;
      UiSnack.showError(SettingsMessages.backupCleanupError(e));
    } finally {
      if (mounted) setState(() => _isRunningMaintenance = false);
    }
  }

  Future<void> _handleToggleProtectedMode(
    BuildContext context,
    bool newValue,
  ) async {
    final verified = await showSaferModePasswordDialog(
      context,
      title: 'אמת סיסמה',
      hint: newValue
          ? 'הזן את הסיסמה כדי להפעיל את המצב המוגן'
          : 'הזן את הסיסמה כדי להשבית את המצב המוגן',
    );
    if (!verified) return;
    if (context.mounted) {
      context.read<SettingsBloc>().add(UpdateProtectedModeEnabled(newValue));
      UiSnack.show(
        newValue
            ? SettingsMessages.protectedModeEnabled
            : SettingsMessages.protectedModeDisabled,
      );
    }
  }

  Future<void> _handleSetPassword(
    BuildContext context,
    bool hasExistingPassword,
    bool isSaferModeEnabled,
  ) async {
    if (hasExistingPassword &&
        !await showSaferModePasswordDialog(
          context,
          title: 'אמת סיסמה נוכחית',
          hint: 'הזן את הסיסמה הנוכחית כדי לשנות אותה',
        )) {
      return;
    }
    if (!context.mounted) return;
    final settingsBloc = context.read<SettingsBloc>();
    final result = await showDialogUntilTornDown<bool>(
      context: context,
      builder: settingsDialogBuilder(
        context,
        (_) => SaferModeSetPasswordDialog(
          onSetPassword: (password) async {
            settingsBloc.add(UpdateProtectedModePassword(password));
          },
          onClearPassword: hasExistingPassword
              ? () async {
                  settingsBloc.add(const ClearProtectedModePassword());
                }
              : null,
          isSaferModeEnabled: isSaferModeEnabled,
        ),
      ),
    );
    if (result == true && context.mounted && !hasExistingPassword) {
      final activate = await showTwoActionsDialog(
        context: context,
        title: context.settingsText('הפעלת מצב סייפר'),
        icon: FluentIcons.shield_lock_24_regular,
        content: context.settingsText(
          'האם להפעיל כעת את מצב הסייפר?\n'
          'ניתן להפעיל ולבטל אותו מאוחר יותר דרך ההגדרות.',
        ),
        cancelText: context.settingsText('לא עכשיו'),
        confirmText: context.settingsText('הפעל'),
      );
      if (activate == true && context.mounted) {
        context.read<SettingsBloc>().add(
          const UpdateProtectedModeEnabled(true),
        );
      }
    }
  }

  // ════════════════════════════════════════════════════════════════════════════
  //  4. מתקדם (גיבוי + מצב סייפר)
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildAdvancedSection(BuildContext context, SettingsState state) {
    final autoFrequency = state.autoBackupFrequency;
    final retentionProfile = RetentionProfile.fromName(
      state.backupRetentionProfile,
    );
    final hasPassword = state.protectedModePasswordSet;

    return SettingsCard(
      cardId: 'system.advanced',
      title: context.settingsText('מתקדם'),
      children: [
        // ── צור/שחזר גיבוי ──
        SettingsActionTile.text(
          icon: FluentIcons.arrow_sync_24_regular,
          title: context.settingsText('גיבוי ושחזור'),
          subtitle: context.settingsText(
            'צור גיבוי, או שחזר מהגיבוי האחרון או מהארכיון המלא',
          ),
          actions: [
            ActionButton.recommended(
              icon: FluentIcons.arrow_upload_24_regular,
              text: context.settingsText('צור כעת'),
              isLoading: _isCreatingBackup,
              onPressed: _createBackup,
            ),
            AppDropdownField<String>(
              value: null,
              isExpanded: false,
              selectedBuilder: (context, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(FluentIcons.arrow_download_24_regular),
                  const SizedBox(width: 8),
                  Text(context.settingsText('שחזור')),
                ],
              ),
              entries: [
                AppMenuEntry(
                  value: 'latest',
                  label: context.settingsText('מהגיבוי האחרון'),
                  icon: FluentIcons.arrow_download_24_regular,
                ),
                AppMenuEntry(
                  value: 'archive',
                  label: context.settingsText('מהארכיון (כולל שנמחקו)'),
                  icon: FluentIcons.archive_24_regular,
                ),
                AppMenuEntry(
                  value: 'file',
                  label: context.settingsText('מקובץ גיבוי...'),
                  icon: FluentIcons.folder_open_24_regular,
                ),
                AppMenuEntry(
                  value: 'merge',
                  label: context.settingsText(
                    'ייבוא ממכשיר אחר (ללא מחיקה)...',
                  ),
                  icon: FluentIcons.arrow_swap_24_regular,
                ),
              ],
              onSelected: (value) {
                if (value == 'latest') {
                  _restoreBackup();
                } else if (value == 'archive') {
                  _restoreFromArchive();
                } else if (value == 'file') {
                  _restoreFromPickedFile();
                } else if (value == 'merge') {
                  _importMergeFromPickedFile();
                }
              },
            ),
          ],
        ),

        // ── גיבוי אוטומטי ──
        ExpandableCard(
          wrapInCard: false,
          isExpanded: _isBackupExpanded,
          header: ExpandableSettingsTile(
            headerKey: _backupHeaderKey,
            icon: FluentIcons.calendar_clock_24_regular,
            title: context.settingsText('גיבוי אוטומטי'),
            subtitle: _buildAutoBackupSubtitle(autoFrequency),
            trailing: AppDropdownField<String>(
              value: autoFrequency,
              entries: [
                AppMenuEntry(
                  value: 'none',
                  label: context.settingsText('ללא'),
                  subtitle: context.settingsText('גיבוי אוטומטי מושבת'),
                ),
                AppMenuEntry(
                  value: 'daily',
                  label: context.settingsText('יומי'),
                  subtitle: context.settingsText('יתבצע גיבוי בכל יום'),
                ),
                AppMenuEntry(
                  value: 'weekly',
                  label: context.settingsText('שבועי'),
                  subtitle: context.settingsText('יתבצע גיבוי כל שבוע'),
                ),
                AppMenuEntry(
                  value: 'monthly',
                  label: context.settingsText('חודשי'),
                  subtitle: context.settingsText('יתבצע גיבוי כל חודש'),
                ),
              ],
              onSelected: (value) {
                if (value == null) return;
                context.read<SettingsBloc>().add(
                  UpdateAutoBackupFrequency(value),
                );
              },
              isExpanded: false,
            ),
            isExpanded: _isBackupExpanded,
            onTap: () => setState(() => _isBackupExpanded = !_isBackupExpanded),
          ),
          children: [
            // במובייל dart:io לא יכול לכתוב לתיקייה שנבחרת דרך SAF —
            // הגיבוי נשאר בתיקייה הפנימית והייצוא נעשה דרך "ייצא קובץ".
            if (!Platform.isAndroid && !Platform.isIOS)
              SettingsPathTile(
                icon: FluentIcons.folder_24_regular,
                title: context.settingsText('תיקיית גיבוי'),
                directoryPurpose: 'backup.location',
                currentPath: _resolvedBackupPath,
                placeholder: context.settingsText(
                  'שימוש בתיקיית ברירת המחדל',
                ),
                simpleButtonWhenEmpty: false,
                clearPathEnabled: state.backupPath.isNotEmpty,
                onFolderChanged: _setBackupPath,
                requestChangeLocation: makeChangeLocationCallback(
                  directoryPurpose: 'backup.location',
                  currentPath: _resolvedBackupPath,
                  folderName: _backupFolderName,
                  onPathChanged: _setBackupPath,
                  onAfterMove: _resolvedBackupPath.isNotEmpty
                      ? _setBackupPath
                      : null,
                  defaultPath: _defaultBackupPath.isNotEmpty
                      ? _defaultBackupPath
                      : null,
                ),
                onOpenFolder: () =>
                    unawaited(openInFileManager(_resolvedBackupPath)),
                onClearPath: () => _setBackupPath(''),
              ),
            SettingsAnchor(
              cardId: 'system.backup.mode',
              child: SettingsSegmentedTile<_BackupMode>(
                icon: FluentIcons.options_24_regular,
                title: context.settingsText('מצב גיבוי'),
                subtitle: context.settingsText(
                  'בחר האם לגבות את כל הנתונים או רק חלק מהם',
                ),
                options: [
                  SegmentOption<_BackupMode>(
                    value: _BackupMode.all,
                    label: context.settingsText('גבה הכל'),
                  ),
                  SegmentOption<_BackupMode>(
                    value: _BackupMode.custom,
                    label: context.settingsText('מותאם אישית'),
                  ),
                ],
                currentValue: _selectedBackupMode,
                onChanged: (value) {
                  if (value == _BackupMode.all) {
                    context.read<SettingsBloc>().add(
                      const IncludeAllBackupSections(),
                    );
                  }
                  setState(() => _selectedBackupMode = value);
                },
              ),
            ),
            if (_selectedBackupMode == _BackupMode.custom) ...[
              _BackupOptionTile(
                searchSection: 'settings',
                icon: FluentIcons.settings_24_regular,
                title: context.settingsText('הגדרות'),
                subtitle: context.settingsText('כולל את כלל הגדרות התוכנה'),
                settingKey: SettingsRepository.keyBackupSettings,
                state: state,
              ),
              _BackupOptionTile(
                searchSection: 'bookmarks',
                icon: FluentIcons.bookmark_24_regular,
                title: context.settingsText('סימניות'),
                subtitle: context.settingsText('כל הסימניות שנשמרו'),
                settingKey: SettingsRepository.keyBackupBookmarks,
                state: state,
              ),
              _BackupOptionTile(
                searchSection: 'history',
                icon: FluentIcons.history_24_regular,
                title: context.settingsText('היסטוריה'),
                subtitle: context.settingsText('היסטוריית הלימוד'),
                settingKey: SettingsRepository.keyBackupHistory,
                state: state,
              ),
              _BackupOptionTile(
                searchSection: 'notes',
                icon: FluentIcons.note_24_regular,
                title: context.settingsText('הערות אישיות'),
                subtitle: context.settingsText('כל ההערות האישיות שלך'),
                settingKey: SettingsRepository.keyBackupNotes,
                state: state,
              ),
              _BackupOptionTile(
                searchSection: 'workspaces',
                icon: FluentIcons.grid_24_regular,
                title: context.settingsText('שולחנות עבודה'),
                subtitle: context.settingsText('כל שולחנות העבודה'),
                settingKey: SettingsRepository.keyBackupWorkspaces,
                state: state,
              ),
              _BackupOptionTile(
                searchSection: 'shamor_zachor',
                icon: OtzariaIcons.book_24_regular,
                title: context.settingsText('שמור וזכור'),
                subtitle: context.settingsText('ספרים ומעקב לימוד'),
                settingKey: SettingsRepository.keyBackupShamorZachor,
                state: state,
              ),
              _BackupOptionTile(
                searchSection: 'plugins',
                icon: FluentIcons.puzzle_piece_24_regular,
                title: context.settingsText('תוספים'),
                subtitle: context.settingsText(
                  'התוספים שהותקנו, הגדרותיהם ונתוניהם',
                ),
                settingKey: SettingsRepository.keyBackupPlugins,
                state: state,
              ),
            ],
            SettingsAnchor(
              cardId: 'system.backup.retention',
              child: SettingsActionTile.text(
                icon: FluentIcons.broom_24_regular,
                title: context.settingsText('ניקוי גיבויים ישנים'),
                subtitle: _buildOverviewSubtitle(retentionProfile),
                actions: [
                  AppDropdownField<String>(
                    value: retentionProfile.name,
                    isExpanded: false,
                    entries: [
                      AppMenuEntry(
                        value: 'economy',
                        label: context.settingsText('חסכוני'),
                      ),
                      AppMenuEntry(
                        value: 'balanced',
                        label: context.settingsText('מאוזן'),
                      ),
                      AppMenuEntry(
                        value: 'keepAll',
                        label: context.settingsText('שמור הכל'),
                      ),
                    ],
                    onSelected: (value) {
                      if (value == null) return;
                      context.read<SettingsBloc>().add(
                        UpdateBackupRetentionProfile(value),
                      );
                    },
                  ),
                  ActionButton.neutral(
                    text: context.settingsText('נקה עכשיו'),
                    isLoading: _isRunningMaintenance,
                    onPressed: _runMaintenanceNow,
                  ),
                ],
              ),
            ),
          ],
        ),

        // ── מצב סייפר ──
        if (hasPassword)
          SettingsSwitchTile(
            icon: state.protectedModeEnabled
                ? FluentIcons.shield_lock_24_filled
                : FluentIcons.shield_lock_24_regular,
            iconColor: state.protectedModeEnabled
                ? Theme.of(context).colorScheme.primary
                : null,
            title: context.settingsText('מצב סייפר'),
            subtitle: context.settingsText(
              state.protectedModeEnabled
                  ? 'נעילת ההגדרות וסייר הקבצים פעילה'
                  : 'נעילת ההגדרות וסייר הקבצים מושבתת',
            ),
            value: state.protectedModeEnabled,
            onChanged: (value) => _handleToggleProtectedMode(context, value),
          )
        else
          SettingsActionTile.text(
            icon: FluentIcons.shield_lock_24_regular,
            title: context.settingsText('מצב סייפר'),
            subtitle: context.settingsText(
              'נעילת הגדרות וסייר הקבצים, יש להגדיר סיסמה תחילה',
            ),
            actions: [
              ActionButton.recommended(
                icon: FluentIcons.key_24_regular,
                text: context.settingsText('בחר סיסמה'),
                onPressed: () => _handleSetPassword(
                  context,
                  hasPassword,
                  state.protectedModeEnabled,
                ),
              ),
            ],
          ),
        if (hasPassword)
          SettingsActionTile.text(
            icon: FluentIcons.key_24_regular,
            title: context.settingsText('סיסמה'),
            subtitle: context.settingsText(
              'סיסמה הוגדרה, ניתן לשנות או למחוק את הסיסמה',
            ),
            actions: [
              ActionButton.recommended(
                icon: FluentIcons.key_24_regular,
                text: context.settingsText('אפשרויות'),
                onPressed: () => _handleSetPassword(
                  context,
                  hasPassword,
                  state.protectedModeEnabled,
                ),
              ),
            ],
          ),
      ],
    );
  }

  // ════════════════════════════════════════════════════════════════════════════
  //  6. איפוס
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildResetSection(BuildContext context) {
    return SettingsCard(
      cardId: 'system.reset',
      title: context.settingsText('איפוס'),
      children: [
        SettingsActionTile.text(
          icon: FluentIcons.arrow_reset_24_regular,
          title: context.settingsText('איפוס הגדרות'),
          subtitle: context.settingsText('מחיקת כל ההגדרות וחזרה למצב ההתחלתי'),
          actions: [
            ActionButton.ghost(
              icon: FluentIcons.arrow_reset_24_regular,
              text: context.settingsText('אפס הגדרות'),
              onPressed: () async {
                if (!await verifySaferModePassword(context)) return;
                if (!context.mounted) return;

                final confirmed = await showWarningDialog(
                  context: context,
                  title: context.settingsText('איפוס הגדרות?'),
                  content: context.settingsText(
                    'כל ההגדרות האישיות שלך ימחקו.',
                  ),
                  subtitle: context.settingsText('פעולה זו אינה הפיכה!'),
                  cancelText: context.settingsText('ביטול'),
                  confirmText: context.settingsText('אפס'),
                );
                if (confirmed == true && mounted) {
                  await HiveCache.clearAllPreferences();
                  await resetRuntimeStateAfterSettingsReset();
                  if (!mounted) return;
                  RestartWidget.restartApp(
                    this.context,
                    afterRestart: WebViewEnvironmentHolder.disposeForAppRestart,
                  );
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  // ── Changelog dialogs ──────────────────────────────────────────────────────

  Future<void> _showChangelogDialog(BuildContext context) async {
    final notFoundText = context.settingsText('לא נמצא קובץ יומן שינויים.');
    String changelog;
    try {
      changelog = await rootBundle.loadString('assets/יומן שינויים.md');
    } catch (_) {
      changelog = notFoundText;
    }
    if (!context.mounted) return;
    showDialogUntilTornDown(
      context: context,
      builder: settingsDialogBuilder(
        context,
        (ctx) => AppDialog.singleAction(
          title: ctx.settingsText('יומן שינויים בתוכנה'),
          icon: FluentIcons.history_24_regular,
          size: AppDialogSize.large,
          confirmText: ctx.settingsText('סגור'),
          customContent: SizedBox(
            width: 600,
            height: 400,
            // Markdown הגלילתי אומד את היקף התוכן מהפריטים הבנויים בלבד
            // והאגודל "רוקד" בגלילה; היקף מדויק דרך SingleChildScrollView.
            child: AppCard(
              // RepaintBoundary: הגלילה מזיזה את ציור היומן השמור במקום
              // לצייר מחדש את כל מאות הפסקאות בכל פריים (issue #6694).
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: RepaintBoundary(
                  child: MarkdownBody(
                    data: changelog,
                    styleSheet: changelogMarkdownStyle(Theme.of(ctx)),
                    onTapLink: (text, href, title) {
                      if (href != null) launchUrl(Uri.parse(href));
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// סגנון יומן השינויים: כותרות גרסה בצבע הנושא, וגוף קריא ברווחי שורה.
@visibleForTesting
MarkdownStyleSheet changelogMarkdownStyle(ThemeData theme) {
  final cs = theme.colorScheme;
  TextStyle heading(double size) => TextStyle(
    fontSize: size,
    fontWeight: FontWeight.bold,
    color: cs.primary,
  );
  return MarkdownStyleSheet.fromTheme(theme).copyWith(
    h1: heading(AppTokens.fontXL + 2),
    h2: heading(AppTokens.fontXL),
    h3: heading(AppTokens.fontLG),
    p: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
    listBullet: theme.textTheme.bodyMedium?.copyWith(color: cs.primary),
    h2Padding: const EdgeInsets.only(top: AppTokens.spaceMD),
  );
}

// ── _BackupOptionTile ─────────────────────────────────────────────────────────

class _BackupOptionTile extends StatelessWidget {
  final String searchSection;
  final IconData icon;
  final String title;
  final String subtitle;
  final String settingKey;
  final SettingsState state;

  const _BackupOptionTile({
    required this.searchSection,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.settingKey,
    required this.state,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsAnchor(
      cardId: 'system.backup.options.$searchSection',
      child: SettingsSwitchTile(
        icon: icon,
        title: title,
        subtitle: subtitle,
        value: state.backupIncludes(settingKey),
        onChanged: (value) => context.read<SettingsBloc>().add(
          UpdateBackupSection(settingKey, value),
        ),
      ),
    );
  }
}

enum _BackupMode { all, custom }
