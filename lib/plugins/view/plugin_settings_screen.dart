import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/plugin_permission_groups.dart';
import 'package:otzaria/plugins/models/plugin_permission_labels.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_trusted_link_targets.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/plugins/services/plugin_user_folder_grants.dart';
import 'package:otzaria/plugins/utils/plugin_last_used_text.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/plugins/view/plugin_actions.dart';
import 'package:otzaria/plugins/view/plugin_new_tab_page_choice.dart';
import 'package:otzaria/plugins/view/widgets/plugin_permission_rows.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_service.dart';
import 'package:otzaria/core/messages/plugin_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:path/path.dart' as p;

/// מחיקת תוסף אחד. ניתוק תוסף פיתוח מציג אזהרה רק אם יש כרטיסיות לסגור.
Future<bool> showDeletePluginDialog(
  BuildContext context,
  InstalledPlugin plugin,
) async {
  if (!plugin.isDevelopment) return showDeletePluginsDialog(context, [plugin]);
  final bloc = context.read<PluginSystemBloc>();
  if (!await confirmDetachingPluginWithOpenTabs(context, plugin) ||
      !context.mounted ||
      bloc.isClosed) {
    return false;
  }
  bloc.add(DetachDevelopmentPluginRequested(plugin.pluginId));
  return true;
}

/// אישור אחד למחיקת תוסף אחד או יותר, עם השמות. תוסף פיתוח רק מנותק.
/// [onlyIfUnused]: מי שנעשה בו שימוש בזמן שהדיאלוג פתוח אינו נמחק.
///
/// מחזירה `true` אם המשתמש אישר והמחיקה הופעלה, `false` אם ביטל.
Future<bool> showDeletePluginsDialog(
  BuildContext context,
  List<InstalledPlugin> plugins, {
  bool onlyIfUnused = false,
}) async {
  if (plugins.isEmpty) return false;
  final bloc = context.read<PluginSystemBloc>();
  final tabsNote = await openPluginTabsNote(context, plugins);
  if (!context.mounted || bloc.isClosed) return false;
  final names = plugins.map((p) => p.name).join('\n• ');
  final confirmed = await showWarningDialog(
    context: context,
    title: context.settingsText(
      plugins.length == 1 ? 'למחוק את התוסף?' : 'למחוק את התוספים?',
    ),
    content: plugins.length == 1
        ? context.settingsText(
            'האם למחוק את "{name}"?',
            args: {'name': names},
          )
        : context.settingsText(
            'האם למחוק {count} תוספים?\n\n• {names}',
            args: {'count': plugins.length, 'names': names},
          ),
    subtitle: [
      context.settingsText(
        'פעולה זו אינה הפיכה! נתוני התוסף יימחקו, וגם טיוטות תיקון שלא נשלחו.',
      ),
      ?tabsNote,
    ].join('\n\n'),
    confirmText: context.settingsText('מחק'),
  );
  if (confirmed != true || !context.mounted || bloc.isClosed) return false;
  // עריכה שהתחילה בזמן שהדיאלוג היה פתוח לא הוצגה: שואלים שוב, איתה.
  if (hasUnshownPluginEdits(context, plugins)) {
    return showDeletePluginsDialog(
      context,
      plugins,
      onlyIfUnused: onlyIfUnused,
    );
  }
  bloc.add(
    UninstallPluginsRequested(
      plugins,
      deleteCorrectionDrafts: true,
      onlyIfUnused: onlyIfUnused,
    ),
  );
  return true;
}

/// אחרי התקנת תוסף שיש לו תוספים ישנים באותו שם: שואל אם להסיר את הישנים,
/// ומזהיר כשהם יסגרו כרטיסיות פתוחות (#7883). "השאר" לא מסיר דבר.
Future<void> showRemoveDuplicatePluginsDialog(
  BuildContext context,
  PluginSystemDuplicateNameDetected state,
) async {
  final bloc = context.read<PluginSystemBloc>();
  final versions = state.duplicates.map((p) => p.version).join(', ');
  final tabsNote = await openPluginTabsNote(context, state.duplicates);
  if (!context.mounted || bloc.isClosed) return;
  final value = await showWarningDialog(
    context: context,
    title: 'נמצא תוסף ישן באותו שם',
    content: state.duplicates.length == 1
        ? 'מותקן אצלך תוסף נוסף בשם "${state.pluginName}" (גרסה $versions) '
              'שאינו קשור לגרסה ${state.installedVersion} שהותקנה כעת.'
        : 'מותקנים אצלך ${state.duplicates.length} תוספים נוספים בשם '
              '"${state.pluginName}" (גרסאות $versions) שאינם קשורים '
              'לגרסה ${state.installedVersion} שהותקנה כעת.',
    subtitle: [
      'האם להסיר את הישן? כך יישאר תוסף אחד בלבד בשם זה.',
      ?tabsNote,
    ].join('\n\n'),
    cancelText: 'השאר',
    confirmText: 'הסר את הישן',
  );
  if (!context.mounted || bloc.isClosed) return;
  if (value == true) {
    if (hasUnshownPluginEdits(context, state.duplicates)) {
      return showRemoveDuplicatePluginsDialog(context, state);
    }
    bloc.add(UninstallPluginsRequested(state.duplicates));
  } else {
    bloc.add(LoadPlugins());
  }
}

/// דיאלוג אישור לאיפוס כל הנתונים שהתוסף אגר (KV, אירועי לוח, התראות, קבצים).
/// התוסף עצמו, הרשאותיו והגדרות התצוגה נשארים.
///
/// מחזירה `true` אם המשתמש אישר והאיפוס הופעל, `false` אם ביטל.
Future<bool> showResetPluginDataDialog(
  BuildContext context,
  InstalledPlugin plugin,
) async {
  final bloc = context.read<PluginSystemBloc>();
  final confirmed = await showWarningDialog(
    context: context,
    title: 'איפוס נתוני התוסף',
    content: 'האם לאפס את כל הנתונים של התוסף "${plugin.name}"?',
    subtitle:
        'כל המידע שהתוסף שמר יימחק — הגדרות, נתונים, אירועים שהוסיף ללוח השנה '
        'והתראות שתזמן, וגם טיוטות תיקון שלא נשלחו. התוסף יישאר מותקן. '
        'הליך זה סופי.',
    cancelText: 'ביטול',
    confirmText: 'אפס',
  );
  if (confirmed != true) return false;
  bloc.add(
    ResetPluginDataRequested(plugin.pluginId, deleteCorrectionDrafts: true),
  );
  return true;
}

/// פונקציה משותפת לפתיחת דיאלוג הגדרות תוסף — קוראת מ-tools_management_panel
/// ומ-tools_launcher_panel.
Future<bool?> showPluginSettingsDialog(
  BuildContext context,
  InstalledPlugin plugin,
) {
  return showDialogUntilTornDown<bool>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => BlocProvider<PluginSystemBloc>.value(
        value: context.read<PluginSystemBloc>(),
        child: PluginSettingsScreen(plugin: plugin),
      ),
    ),
  );
}

/// סימון "DEV" לתוסף פיתוח — משותף ל-tools_launcher_panel ול-tools_management_panel.
class PluginDevBadge extends StatelessWidget {
  const PluginDevBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: cs.tertiary,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Text(
        'DEV',
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.bold,
          color: cs.onTertiary,
        ),
      ),
    );
  }
}

class PluginSettingsScreen extends StatefulWidget {
  final InstalledPlugin plugin;

  const PluginSettingsScreen({super.key, required this.plugin});

  @override
  State<PluginSettingsScreen> createState() => _PluginSettingsScreenState();
}

class _PluginSettingsScreenState extends State<PluginSettingsScreen> {
  final _repo = PluginRegistryRepository();
  static final RegExp _pathSeparatorRegExp = RegExp(r'[/\\]');
  late final _folderGrants = PluginUserFolderGrants(_repo);
  late final _trustedLinks = PluginTrustedLinkTargets(_repo);
  Map<String, bool> _permissions = {};
  List<PluginUserFolderGrant> _userFolders = const [];
  List<String> _trustedLinkTargets = const [];
  String? _newTabOwnerName;

  static String _formatPathForDisplay(String path) =>
      path.replaceAllMapped(_pathSeparatorRegExp, (m) => '${m[0]!}\u200E');

  @override
  void initState() {
    super.initState();
    PluginNewTabPageRegistry.instance.addListener(_loadPermissions);
    _loadPermissions();
    _loadUserFolders();
    _loadTrustedLinks();
  }

  @override
  void dispose() {
    PluginNewTabPageRegistry.instance.removeListener(_loadPermissions);
    super.dispose();
  }

  Future<void> _loadUserFolders() async {
    final folders = await _folderGrants.list(widget.plugin.pluginId);
    if (!mounted) return;
    setState(() => _userFolders = folders);
  }

  /// ביטול גישה קבועה — אותה פעולה כמו `fs.revokeFolder`. אינו מוחק דבר מהדיסק,
  /// ולכן אין דיאלוג אישור.
  Future<void> _revokeUserFolder(PluginUserFolderGrant folder) async {
    await _folderGrants.revoke(widget.plugin.pluginId, folder.token);
    await _loadUserFolders();
  }

  Future<void> _loadTrustedLinks() async {
    final targets = await _trustedLinks.list(widget.plugin.pluginId);
    if (!mounted) return;
    setState(() => _trustedLinkTargets = targets);
  }

  Future<void> _revokeTrustedLink(String target) async {
    await _trustedLinks.revoke(widget.plugin.pluginId, target);
    await _loadTrustedLinks();
  }

  Future<void> _loadPermissions() async {
    Map<String, bool> map = {};
    for (final p in effectiveManifestPermissions(
      widget.plugin.manifest.permissions,
    )) {
      // מציגים את מה שהגשר אוכף: הרשאה בלי החלטה שמורה חסומה.
      map[p] = await _repo.getPermission(widget.plugin.pluginId, p) == true;
    }
    final newTabPage = await _repo.getPermission(
      widget.plugin.pluginId,
      pluginNewTabPagePermission,
    );
    String? ownerName;
    if (newTabPage != null) {
      map[pluginNewTabPagePermission] = newTabPage;
      final ownerId = await PluginNewTabPageService.instance.ownerId(_repo);
      if (ownerId != null) {
        ownerName = (await _repo.getPlugin(ownerId))?.name ?? ownerId;
      }
    }
    if (!mounted) return;
    setState(() {
      _permissions = map;
      _newTabOwnerName = ownerName;
    });
  }

  String? _missingParent(String permission, InstalledPlugin plugin) =>
      missingPluginPermissionParent(
        permission,
        plugin.manifest,
        (p) => _permissions[p] ?? false,
      );

  bool _isEffectivelyGranted(String permission, InstalledPlugin plugin) =>
      (_permissions[permission] ?? false) &&
      _missingParent(permission, plugin) == null;

  Widget _permissionTile(String p, InstalledPlugin currentPlugin) {
    final info = getPermissionInfo(
      p,
      manifest: currentPlugin.manifest,
    );
    final missingParent = _missingParent(p, currentPlugin);
    final isGranted = _isEffectivelyGranted(p, currentPlugin);
    final isSensitive = p == pluginRunOnStartupPermission;
    final isCritical = p == pluginBackgroundKeepAlivePermission;
    final colorScheme = Theme.of(context).colorScheme;
    final iconData = pluginPermissionIcon(
      p,
      isGranted: isGranted,
      manifest: currentPlugin.manifest,
    );
    final iconColor = isCritical
        ? colorScheme.error
        : isSensitive
        ? AppSurfaces.warning(context)
        : (isGranted ? colorScheme.primary : colorScheme.error);
    final description = p == pluginNewTabPagePermission
        ? context.settingsText(
            'פתיחת דף התוסף בכפתור "+". רק תוסף אחד יכול לקבל הרשאה זו. בעל הכפתור כעת: {owner}',
            args: {
              'owner': _newTabOwnerName ?? context.settingsText('אין'),
            },
          )
        : info.description;
    return SettingsSwitchTile(
      icon: iconData,
      iconColor: iconColor,
      title: p == pluginNewTabPagePermission
          ? context.settingsText('כפתור לשונית חדשה (+)')
          : info.label,
      subtitle: missingParent == null
          ? description
          : '$description\n${pluginPermissionLockedNote(missingParent, manifest: currentPlugin.manifest)}',
      value: isGranted,
      enabled:
          missingParent == null &&
          (p != pluginNewTabPagePermission ||
              isGranted ||
              (currentPlugin.enabled &&
                  _permissions['navigation.write'] == true)),
      onChanged: (val) async {
        if (p == pluginNewTabPagePermission && val) {
          try {
            await choosePluginNewTabPage(
              context,
              currentPlugin,
              _repo,
            );
            await _loadPermissions();
          } catch (error) {
            UiSnack.showError(
              PluginMessages.updatePermissionError(error),
            );
          }
          return;
        }
        context.read<PluginSystemBloc>().add(
          SetPluginPermissionRequested(
            pluginId: currentPlugin.pluginId,
            permission: p,
            granted: val,
          ),
        );
        setState(() {
          _permissions[p] = val;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Wrap with BlocBuilder so that we get latest state (e.g. for enabled)
    return BlocBuilder<PluginSystemBloc, PluginSystemState>(
      builder: (context, state) {
        InstalledPlugin currentPlugin = widget.plugin;
        if (state is PluginSystemLoaded) {
          try {
            currentPlugin = state.plugins.firstWhere(
              (p) => p.pluginId == widget.plugin.pluginId,
            );
          } catch (_) {
            // plugin uninstalled or not found
          }
        }

        final permissionKeys = orderedPluginPermissions({
          ...effectiveManifestPermissions(currentPlugin.manifest.permissions),
          if (_permissions.containsKey(pluginNewTabPagePermission))
            pluginNewTabPagePermission,
        });
        return AppDialogFrame(
          icon: FluentIcons.shield_keyhole_24_regular,
          title: 'ניהול הרשאות: ${currentPlugin.name}',
          // שם תוסף ארוך בהגדלת טקסט היה דוחף את הגוף מחוץ לחלון; השם המלא
          // נשאר ברמז ובראש הגוף (_PluginIdentity).
          titleMaxLines: 2,
          size: AppDialogSize.medium,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PluginIdentity(
                  plugin: currentPlugin,
                  grantedCount: permissionKeys
                      .where((p) => _isEffectivelyGranted(p, currentPlugin))
                      .length,
                  totalCount: permissionKeys.length,
                ),
                if (_permissions.isNotEmpty ||
                    effectiveManifestPermissions(
                      currentPlugin.manifest.permissions,
                    ).isNotEmpty) ...[
                  const SizedBox(height: AppTokens.spaceMD),
                  SettingsCard(
                    title: 'הרשאות מבוקשות',
                    subtitle: 'אפשר או חסום הרשאות ספציפיות כפי שנדרש במניפסט',
                    children: pluginPermissionRows(
                      permissionKeys,
                      currentPlugin.manifest,
                      (p) => _permissionTile(p, currentPlugin),
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: AppTokens.spaceMD),
                  SettingsCard(
                    title: 'הרשאות',
                    children: [
                      SettingsActionTile.text(
                        icon: FluentIcons.shield_checkmark_24_regular,
                        iconColor: Theme.of(context).colorScheme.primary,
                        title: 'אין הרשאות מיוחדות נדרשות',
                        subtitle: 'תוסף זה אינו מבקש גישה למשאבים רגישים',
                      ),
                    ],
                  ),
                ],
                if (_userFolders.isNotEmpty) ...[
                  const SizedBox(height: AppTokens.spaceMD),
                  SettingsCard(
                    title: 'תיקיות עם גישה קבועה',
                    subtitle:
                        'התוסף קורא וכותב בתיקיות אלה בלי לשאול שוב. הסרה מבטלת '
                        'את הגישה ואינה מוחקת דבר מהדיסק.',
                    children: [
                      for (final folder in _userFolders)
                        SettingsActionTile.path(
                          key: ValueKey(folder.token),
                          icon: FluentIcons.folder_24_regular,
                          iconColor: Theme.of(context).colorScheme.primary,
                          title: p.basename(folder.path).isEmpty
                              ? folder.path
                              : p.basename(folder.path),
                          path: folder.path,
                          placeholder: '',
                          pinnedTrailing: IconButton(
                            icon: const Icon(
                              FluentIcons.dismiss_24_regular,
                              size: AppTokens.iconSM,
                            ),
                            tooltip: 'הסר גישה',
                            onPressed: () => _revokeUserFolder(folder),
                          ),
                        ),
                    ],
                  ),
                ],
                if (_trustedLinkTargets.isNotEmpty) ...[
                  const SizedBox(height: AppTokens.spaceMD),
                  SettingsCard(
                    title: 'קישורים שנפתחים בלי אישור',
                    subtitle:
                        'התוסף פותח קישורים לאפליקציות ולאתרים אלה בלי לשאול. '
                        'הסרה מחזירה את חלון האישור.',
                    children: [
                      for (final target in _trustedLinkTargets)
                        SettingsActionTile.text(
                          key: ValueKey(target),
                          icon: FluentIcons.open_24_regular,
                          iconColor: Theme.of(context).colorScheme.primary,
                          title: target.endsWith(':') ? 'אפליקציה' : 'אתר',
                          subtitle: target,
                          subtitleLtr: true,
                          pinnedTrailing: IconButton(
                            icon: const Icon(
                              FluentIcons.dismiss_24_regular,
                              size: AppTokens.iconSM,
                            ),
                            tooltip: 'הסר אישור קבוע',
                            onPressed: () => _revokeTrustedLink(target),
                          ),
                        ),
                    ],
                  ),
                ],
                if (currentPlugin.isDevelopment) ...[
                  const SizedBox(height: AppTokens.spaceMD),
                  SettingsCard(
                    title: 'פיתוח',
                    children: [
                      SettingsActionTile.text(
                        icon: FluentIcons.folder_24_regular,
                        title: 'נתיב תיקייה',
                        subtitle: _formatPathForDisplay(
                          currentPlugin.resolvedRootPath,
                        ),
                        subtitleLtr: true,
                      ),
                      SettingsActionTile.text(
                        icon: FluentIcons.arrow_clockwise_24_regular,
                        title: 'רענן עכשיו',
                        onTap: () {
                          context.read<PluginSystemBloc>().add(
                            ReloadDevelopmentPluginRequested(
                              currentPlugin.pluginId,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// פרטי התוסף בראש דיאלוג ההרשאות: שם ותיאור, ותגיות מצב (פעיל, גרסה, מפתח
/// וכמה מההרשאות מופעלות).
class _PluginIdentity extends StatelessWidget {
  const _PluginIdentity({
    required this.plugin,
    required this.grantedCount,
    required this.totalCount,
  });

  final InstalledPlugin plugin;
  final int grantedCount;
  final int totalCount;

  @override
  Widget build(BuildContext context) {
    final author = plugin.manifest.author.trim();
    final lastUsed = PluginUsageTracker.instance.lastUsedOf(plugin.pluginId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DetailsHeading(
          title: plugin.name,
          subtitle: plugin.manifest.description,
        ),
        const SizedBox(height: AppTokens.spaceSM),
        Wrap(
          spacing: AppTokens.spaceSM,
          runSpacing: AppTokens.spaceSM,
          children: [
            MetaChip(
              icon: plugin.enabled
                  ? FluentIcons.checkmark_circle_24_regular
                  : FluentIcons.dismiss_circle_24_regular,
              label: plugin.enabled ? 'פעיל' : 'מושבת',
              tone: plugin.enabled
                  ? MetaChipTone.success
                  : MetaChipTone.neutral,
            ),
            Directionality(
              textDirection: TextDirection.ltr,
              child: MetaChip(label: 'v${plugin.version}'),
            ),
            if (author.isNotEmpty) MetaChip(label: author),
            if (plugin.isDevelopment)
              const MetaChip(
                icon: FluentIcons.code_24_regular,
                label: 'פיתוח',
              ),
            if (totalCount > 0)
              MetaChip(
                icon: FluentIcons.shield_checkmark_24_regular,
                label: '$grantedCount מתוך $totalCount הרשאות מופעלות',
              ),
            if (lastUsed != null)
              MetaChip(
                icon: FluentIcons.clock_24_regular,
                label: pluginLastUsedText(context, lastUsed),
              ),
          ],
        ),
      ],
    );
  }
}
