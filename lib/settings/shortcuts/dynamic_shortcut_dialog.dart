import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// הקיצור שנשמר בדיאלוג, והפעולות שהמשתמש אישר לקחת מהן את הצירוף.
typedef DynamicShortcutDraft = ({
  DynamicShortcut shortcut,
  List<String> takenFrom,
});

/// פותח את דיאלוג הקיצור הדינמי לעריכת [initial] (או ליצירה כשהוא null).
/// מחזיר את מה שיש לשמור, או null בביטול.
Future<DynamicShortcutDraft?> showDynamicShortcutDialog(
  BuildContext context, {
  DynamicShortcut? initial,
}) async {
  final draft = ValueNotifier<DynamicShortcutDraft>((
    shortcut:
        initial ??
        DynamicShortcut(
          id: DynamicShortcutRegistry.instance.newId(),
          key: '',
          kind: DynamicShortcutKind.setTextDisplay,
          change: const DynamicDisplayChange(nikud: DynamicMarkChange.toggle),
        ),
    takenFrom: const [],
  ));
  final confirmed = await showDialogUntilTornDown<bool>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => _DynamicShortcutDialog(draft: draft, isNew: initial == null),
    ),
  );
  final (:shortcut, :takenFrom) = draft.value;
  draft.dispose();
  if (confirmed != true) return null;
  // פעולה שבינתיים כבר אינה משתמשת בצירוף אינה מאבדת את הקיצור שלה.
  final holders = ShortcutTable.read().holdersOf(
    shortcut.key,
    forKey: shortcut.settingKey,
  );
  return (
    shortcut: shortcut,
    takenFrom: takenFrom.where(holders.contains).toList(),
  );
}

class _DynamicShortcutDialog extends StatelessWidget {
  final ValueNotifier<DynamicShortcutDraft> draft;
  final bool isNew;

  const _DynamicShortcutDialog({required this.draft, required this.isNew});

  @override
  Widget build(BuildContext context) {
    final t = context.settingsText;
    // דיאלוג עצמאי ולא AppDialog.twoActions: אישור חייב להיעצר כשהוולידציה
    // נכשלת, והרכיב הקנוני סוגר תמיד.
    return AppDialogFrame(
      title: t(isNew ? 'קיצור דינמי חדש' : 'עריכת קיצור דינמי'),
      icon: FluentIcons.flash_24_regular,
      size: AppDialogSize.large,
      actions: [
        ActionButton.neutral(
          text: t('ביטול'),
          onPressed: () => Navigator.of(context).pop(false),
        ),
        ActionButton.recommended(
          text: t('שמור'),
          onPressed: () {
            if (_validate(context)) Navigator.of(context).pop(true);
          },
        ),
      ],
      child: ValueListenableBuilder<DynamicShortcutDraft>(
        valueListenable: draft,
        builder: (context, value, _) => _DynamicShortcutForm(
          value: value.shortcut,
          onChanged: (next) =>
              draft.value = (shortcut: next, takenFrom: value.takenFrom),
          onRecorded: (choice) => draft.value = (
            shortcut: value.shortcut.copyWith(key: choice.combo),
            takenFrom: choice.takenFrom,
          ),
        ),
      ),
    );
  }

  bool _validate(BuildContext context) {
    final (shortcut: value, :takenFrom) = draft.value;
    if (value.key.isEmpty) {
      UiSnack.showError(SettingsMessages.dynamicShortcutMissingKey);
      return false;
    }
    if (!value.hasEffect) {
      UiSnack.showError(SettingsMessages.dynamicShortcutMissingChange);
      return false;
    }
    final table = ShortcutTable.read();
    final unapproved = [
      for (final holder in table.holdersOf(value.key, forKey: value.settingKey))
        if (!takenFrom.contains(holder)) table.nameOf(holder),
    ];
    if (unapproved.isNotEmpty) {
      UiSnack.showError(
        CommonMessages.shortcutAlreadyInUse(unapproved.join(', ')),
      );
      return false;
    }
    return true;
  }
}

class _DynamicShortcutForm extends StatelessWidget {
  final DynamicShortcut value;
  final ValueChanged<DynamicShortcut> onChanged;
  final ValueChanged<ShortcutChosen> onRecorded;

  const _DynamicShortcutForm({
    required this.value,
    required this.onChanged,
    required this.onRecorded,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.settingsText;
    final change = value.change;
    final markOptions = <SegmentOption<DynamicMarkChange?>>[
      SegmentOption(value: null, label: t('ללא שינוי')),
      SegmentOption(value: DynamicMarkChange.show, label: t('הצג')),
      SegmentOption(value: DynamicMarkChange.hide, label: t('הסתר')),
      SegmentOption(value: DynamicMarkChange.toggle, label: t('החלף')),
    ];
    final isDisplay = value.kind == DynamicShortcutKind.setTextDisplay;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsSegmentedTile<DynamicShortcutKind>(
              icon: FluentIcons.flash_24_regular,
              title: t('פעולה'),
              options: [
                SegmentOption(
                  value: DynamicShortcutKind.setTextDisplay,
                  label: t('שינוי תצוגה'),
                ),
                SegmentOption(
                  value: DynamicShortcutKind.copySelectionWith,
                  label: t('העתקת בחירה'),
                ),
                SegmentOption(
                  value: DynamicShortcutKind.copyParagraphWith,
                  label: t('העתקת פסקה'),
                ),
              ],
              currentValue: value.kind,
              onChanged: (v) => onChanged(value.copyWith(kind: v)),
            ),
            SettingsSegmentedTile<TextTarget>(
              icon: FluentIcons.book_open_24_regular,
              title: t('יעד'),
              options: [
                SegmentOption(value: TextTarget.body, label: t('גוף הספר')),
                SegmentOption(
                  value: TextTarget.commentary,
                  label: t('מפרשים'),
                ),
              ],
              currentValue: value.target,
              onChanged: (v) => onChanged(value.copyWith(target: v)),
            ),
            const Divider(),
            SettingsSegmentedTile<DynamicMarkChange?>(
              icon: OtzariaIcons.alef_niqqud_24_filled,
              title: t('ניקוד'),
              options: markOptions,
              currentValue: change.nikud,
              onChanged: (v) =>
                  onChanged(value.copyWith(change: change.copyWith(nikud: v))),
            ),
            SettingsSegmentedTile<DynamicTeamimChange?>(
              icon: OtzariaIcons.alef_niqqud_taamim_24_filled,
              title: t('טעמי המקרא'),
              options: [
                SegmentOption(value: null, label: t('ללא שינוי')),
                SegmentOption(value: DynamicTeamimChange.show, label: t('הצג')),
                SegmentOption(
                  value: DynamicTeamimChange.hide,
                  label: t('הסתר'),
                ),
                SegmentOption(
                  value: DynamicTeamimChange.followNikud,
                  label: t('כמו הניקוד'),
                ),
              ],
              currentValue: change.teamim,
              onChanged: (v) => onChanged(
                value.copyWith(change: change.copyWith(teamim: v)),
              ),
            ),
            SettingsSegmentedTile<DynamicMarkChange?>(
              icon: OtzariaIcons.alef_punctuation_24_filled,
              title: t('סימני פיסוק'),
              options: markOptions,
              currentValue: change.punctuation,
              onChanged: (v) => onChanged(
                value.copyWith(change: change.copyWith(punctuation: v)),
              ),
            ),
            // התפריט אינו מעביר null, לכן "ללא שינוי" מיוצג במחרוזת.
            SettingsDropdownTile<String>(
              icon: OtzariaIcons.alef_lock_24_filled,
              title: t('שם הוי"ה'),
              entries: [
                AppMenuEntry(value: '', label: t('ללא שינוי')),
                AppMenuEntry(
                  value: HolyNameDisplay.asIs.name,
                  label: t('ככתבו'),
                ),
                AppMenuEntry(
                  value: HolyNameDisplay.kufKuf.name,
                  label: t('יקוק'),
                ),
                AppMenuEntry(
                  value: HolyNameDisplay.daletDalet.name,
                  label: t('ידוד'),
                ),
                AppMenuEntry(
                  value: HolyNameDisplay.hehApostrophe.name,
                  label: t("ה'"),
                ),
                AppMenuEntry(
                  value: HolyNameDisplay.doubleYod.name,
                  label: t('יי'),
                ),
              ],
              value: change.holyName?.name ?? '',
              onSelected: (v) => onChanged(
                value.copyWith(
                  change: change.copyWith(
                    holyName: HolyNameDisplay.fromJson(v),
                  ),
                ),
              ),
            ),
            // ההעתקה לוקחת את הטקסט כפי שהוא מוצג, ולכן רק בשינוי תצוגה.
            if (isDisplay)
              SettingsSegmentedTile<DivineNamesDisplay?>(
                icon: OtzariaIcons.alef_crown_24_filled,
                title: t('שאר שמות הקודש'),
                options: [
                  SegmentOption(value: null, label: t('ללא שינוי')),
                  SegmentOption(
                    value: DivineNamesDisplay.asIs,
                    label: t('ככתבם'),
                  ),
                  SegmentOption(
                    value: DivineNamesDisplay.substitute,
                    label: t('בכינוי'),
                  ),
                ],
                currentValue: change.divineNames,
                onChanged: (v) => onChanged(
                  value.copyWith(change: change.copyWith(divineNames: v)),
                ),
              ),
            if (value.target == TextTarget.body && isDisplay)
              SettingsSegmentedTile<DynamicMarkChange?>(
                icon: OtzariaIcons.text_font_hebrew_24_filled,
                title: t('ציוני המפרשים'),
                options: markOptions,
                currentValue: change.anchorMarkers,
                onChanged: (v) => onChanged(
                  value.copyWith(change: change.copyWith(anchorMarkers: v)),
                ),
              ),
            if (!isDisplay)
              SettingsSwitchTile(
                icon: FluentIcons.text_clear_formatting_24_regular,
                title: t('ללא עיצוב'),
                subtitle: t('העתקת טקסט פשוט בלבד, בלי גופן ועיצוב'),
                value: value.plainTextOnly,
                onChanged: (v) => onChanged(value.copyWith(plainTextOnly: v)),
              ),
            if (isDisplay)
              SettingsSwitchTile(
                icon: FluentIcons.save_24_regular,
                title: t('שמור גם לספר'),
                subtitle: t(
                  'פעיל רק כש"שמירת התאמות לכל ספר" מופעלת בהגדרות',
                ),
                value: value.persistToBook,
                onChanged: (v) => onChanged(value.copyWith(persistToBook: v)),
              ),
            const Divider(),
            _KeysTile(shortcut: value, onRecorded: onRecorded),
            Padding(
              padding: const EdgeInsets.all(AppTokens.spaceSM),
              child: Text(
                value.describe(),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "צירוף המקשים": מציג את הצירוף, ו"הקלט מקשים" מקליט חדש בתוך השורה.
class _KeysTile extends StatefulWidget {
  const _KeysTile({required this.shortcut, required this.onRecorded});

  final DynamicShortcut shortcut;
  final ValueChanged<ShortcutChosen> onRecorded;

  @override
  State<_KeysTile> createState() => _KeysTileState();
}

class _KeysTileState extends State<_KeysTile> {
  static const double _boxWidth = 176;

  final _recordNode = FocusNode(debugLabel: 'dynamic_shortcut_record');
  bool _isRecording = false;

  @override
  void dispose() {
    _recordNode.dispose();
    super.dispose();
  }

  void _onRecorded(ShortcutChoice? choice) {
    setState(() => _isRecording = false);
    if (choice is ShortcutChosen) widget.onRecorded(choice);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isRecording) _recordNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final shortcut = widget.shortcut;
    if (!_isRecording) {
      return _tile(
        context,
        ActionButton.neutral(
          text: context.settingsText('הקלט מקשים'),
          focusNode: _recordNode,
          onPressed: () => setState(() => _isRecording = true),
        ),
      );
    }
    return ShortcutRecorder(
      settingKey: shortcut.settingKey,
      actionName: shortcut.describe(),
      currentShortcut: shortcut.key,
      onDone: _onRecorded,
      onLeave: () => setState(() => _isRecording = false),
      builder: (context, keyBox, details) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tile(context, SizedBox(width: _boxWidth, child: keyBox)),
          Padding(
            // מתחת לכותרת; ListTile מצמצם לפי הצפיפות את הרווח מהאייקון.
            padding: EdgeInsetsDirectional.only(
              start:
                  2 * AppTokens.spaceMD +
                  AppTokens.iconLG +
                  2 * Theme.of(context).visualDensity.horizontal,
              end: AppTokens.spaceMD,
              bottom: AppTokens.spaceSM,
            ),
            child: details,
          ),
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, Widget action) => SettingsActionTile.text(
    icon: FluentIcons.keyboard_24_regular,
    title: context.settingsText('צירוף המקשים'),
    subtitle: widget.shortcut.key.isEmpty
        ? context.settingsText('לא הוגדר')
        : ShortcutHelper.formatShortcutForDisplay(widget.shortcut.key),
    actions: [action],
  );
}
