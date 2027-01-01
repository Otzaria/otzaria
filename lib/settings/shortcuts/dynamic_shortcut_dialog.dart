import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// מה קרה כשניסו לשמור קיצור דינמי. בכל מקרה חוץ מ-[saved] דבר לא השתנה.
enum DynamicSaveResult {
  saved,

  /// הקיצור השתנה או נמחק מאז שהתחילה העריכה.
  changedMeanwhile,
  keysTaken,
  limitReached,
  failed,
}

typedef DynamicShortcutSaver = Future<DynamicSaveResult> Function(
  DynamicShortcut shortcut, {
  required DynamicShortcut? base,
  required List<String> takenFrom,
});

/// דיאלוג לעריכת [initial], או ליצירת קיצור דינמי כשהוא null. נסגר רק אחרי
/// ש-[onSave] הצליח, כך שעריכה שלא נשמרה אינה אובדת.
Future<void> showDynamicShortcutDialog(
  BuildContext context, {
  DynamicShortcut? initial,
  required DynamicShortcutSaver onSave,
}) => showDialogUntilTornDown<void>(
  context: context,
  builder: settingsDialogBuilder(
    context,
    (_) => _DynamicShortcutDialog(initial: initial, onSave: onSave),
  ),
);

class _DynamicShortcutDialog extends StatefulWidget {
  const _DynamicShortcutDialog({required this.initial, required this.onSave});

  final DynamicShortcut? initial;
  final DynamicShortcutSaver onSave;

  @override
  State<_DynamicShortcutDialog> createState() => _DynamicShortcutDialogState();
}

class _DynamicShortcutDialogState extends State<_DynamicShortcutDialog> {
  late DynamicShortcut _draft =
      widget.initial ??
      DynamicShortcut(
        id: DynamicShortcutRegistry.instance.newId(),
        key: '',
        kind: DynamicShortcutKind.setTextDisplay,
        change: const DynamicDisplayChange(nikud: DynamicMarkChange.toggle),
      );

  /// מה ששמור, כפי שהמשתמש מכיר אותו. null = הקיצור אינו שמור.
  late DynamicShortcut? _base = widget.initial;

  /// הפעולות שהמשתמש אישר לקחת מהן את הצירוף.
  List<String> _takenFrom = const [];
  bool _isSaving = false;

  /// הקיצור השתנה בחלון אחר, וצריך להחליט מה נשאר.
  bool _hasChangedMeanwhile = false;

  /// צירוף שהוקש, ועוד אין תשובה לשאלה עליו.
  String? _unanswered;
  final _keysTile = GlobalKey<_KeysTileState>();

  /// מה שהטופס הראה כשעוד לא היה בו שינוי, והאם יש בו עכשיו.
  late DynamicShortcut _clean;
  final _isDirty = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _clean = _draft;
  }

  @override
  void dispose() {
    _isDirty.dispose();
    super.dispose();
  }

  void _edit(DynamicShortcut draft) {
    setState(() => _draft = draft);
    _updateDirty();
  }

  void _setUnanswered(String? combo) {
    _unanswered = combo;
    _updateDirty();
  }

  void _updateDirty() =>
      _isDirty.value = _draft != _clean || _unanswered != null;

  Future<void> _save() async {
    if (_isSaving) return;
    if (_unanswered case final combo?) {
      _keysTile.currentState!.ask(combo);
      return;
    }
    if (!_validate()) return;
    final sent = _draft;
    setState(() => _isSaving = true);
    final result = await widget.onSave(
      sent,
      base: _base,
      takenFrom: _takenFrom,
    );
    if (!mounted) return;
    setState(() => _isSaving = false);
    switch (result) {
      case DynamicSaveResult.saved:
        setState(() {
          _base = sent;
          _clean = sent;
          // צירוף שהוקלט בזמן השמירה שומר על האישור שלו.
          if (_draft.key == sent.key) _takenFrom = const [];
          _hasChangedMeanwhile = false;
        });
        _updateDirty();
        // נשאר פתוח אם הטופס השתנה בזמן השמירה: השינוי ההוא עוד לא נשמר.
        if (!_isDirty.value && (ModalRoute.of(context)?.isCurrent ?? false)) {
          Navigator.of(context).pop();
        }
      case DynamicSaveResult.changedMeanwhile:
        setState(() {
          _base = DynamicShortcutRegistry.instance.byId(_draft.id);
          _hasChangedMeanwhile = true;
        });
      case DynamicSaveResult.keysTaken
          when _draft.key != sent.key || _unanswered != null:
        // המשתמש כבר הקיש בינתיים צירוף אחר.
        break;
      case DynamicSaveResult.keysTaken:
        _setUnanswered(_draft.key);
        _keysTile.currentState!.ask(_draft.key);
      case DynamicSaveResult.limitReached:
        _reportError(SettingsMessages.dynamicShortcutsLimit);
      case DynamicSaveResult.failed:
        break;
    }
  }

  void _loadSaved(DynamicShortcut saved) {
    _clean = saved;
    _takenFrom = const [];
    _hasChangedMeanwhile = false;
    _unanswered = null;
    _edit(saved);
  }

  bool _validate() {
    if (_draft.key.isEmpty) {
      _reportError(SettingsMessages.dynamicShortcutMissingKey);
      return false;
    }
    if (!_draft.hasEffect) {
      _reportError(SettingsMessages.dynamicShortcutMissingChange);
      return false;
    }
    return true;
  }

  void _reportError(String message) => UiSnack.showError(
    context.settingsText(message),
    window: AppWindowKeys.of(context),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.settingsText;
    final saved = _base;
    // דיאלוג עצמאי ולא AppDialog.twoActions: אישור חייב להיעצר כשהשמירה לא
    // הצליחה, והרכיב הקנוני סוגר תמיד.
    return AppDialogFrame(
      title: t(
        widget.initial == null ? 'קיצור דינמי חדש' : 'עריכת קיצור דינמי',
      ),
      icon: FluentIcons.flash_24_regular,
      size: AppDialogSize.large,
      closeEnabled: !_isSaving,
      isDirty: _isDirty,
      confirmDiscard: confirmDiscardChanges,
      actions: [
        ActionButton.neutral(
          text: t('ביטול'),
          // נשארים פעילים גם בזמן השמירה, כדי שהפוקוס לא יברח מהם.
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        ActionButton.recommended(
          text: t(_hasChangedMeanwhile ? 'שמור בכל זאת' : 'שמור'),
          onPressed: _save,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hasChangedMeanwhile) ...[
            Semantics(
              container: true,
              liveRegion: true,
              child: AppInfoBanner(
                tone: AppInfoBannerTone.warning,
                message: t(
                  saved == null
                      ? 'הקיצור הזה נמחק בחלון אחר. שמירה תוסיף אותו מחדש.'
                      : 'הקיצור הזה השתנה בחלון אחר. שמירה תחליף את השינוי ההוא.',
                ),
              ),
            ),
            if (saved != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ActionButton.ghost(
                  text: t('הצג את השינוי'),
                  onPressed: () => _loadSaved(saved),
                ),
              ),
            const SizedBox(height: AppTokens.spaceSM),
          ],
          Flexible(
            child: _DynamicShortcutForm(
              value: _draft,
              keysTile: _keysTile,
              onChanged: _edit,
              onRecorded: (choice) {
                _unanswered = null;
                _takenFrom = choice.takenFrom;
                _edit(_draft.copyWith(key: choice.combo));
              },
              onAsked: _setUnanswered,
            ),
          ),
        ],
      ),
    );
  }
}

class _DynamicShortcutForm extends StatelessWidget {
  final DynamicShortcut value;
  final ValueChanged<DynamicShortcut> onChanged;
  final ValueChanged<ShortcutChosen> onRecorded;
  final ValueChanged<String?> onAsked;
  final Key keysTile;

  const _DynamicShortcutForm({
    required this.value,
    required this.onChanged,
    required this.onRecorded,
    required this.onAsked,
    required this.keysTile,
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
            _KeysTile(
              key: keysTile,
              shortcut: value,
              onRecorded: onRecorded,
              onAsked: onAsked,
            ),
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
  const _KeysTile({
    super.key,
    required this.shortcut,
    required this.onRecorded,
    required this.onAsked,
  });

  final DynamicShortcut shortcut;
  final ValueChanged<ShortcutChosen> onRecorded;

  /// הצירוף שמחכה לתשובה, או null כשהמשתמש ויתר עליו.
  final ValueChanged<String?> onAsked;

  @override
  State<_KeysTile> createState() => _KeysTileState();
}

class _KeysTileState extends State<_KeysTile> {
  static const double _boxWidth = 176;

  final _recordNode = FocusNode(debugLabel: 'dynamic_shortcut_record');
  bool _isRecording = false;
  String? _candidate;

  /// "שמור" יכול לסגור הקלטה ולפתוח אותה שוב באותו פריים.
  int _recordingId = 0;

  /// פותח את ההקלטה עם השאלה על [combo].
  void ask(String? combo) => setState(() {
    _isRecording = true;
    _recordingId++;
    _candidate = combo;
  });

  void _record() {
    widget.onAsked(null);
    ask(null);
  }

  @override
  void dispose() {
    _recordNode.dispose();
    super.dispose();
  }

  Future<bool> _onChosen(ShortcutChoice choice) async {
    if (choice is ShortcutChosen) widget.onRecorded(choice);
    return true;
  }

  void _stopAndFocus() {
    widget.onAsked(null);
    setState(() => _isRecording = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isRecording && AppWindowKeys.isActiveWindow(context)) {
        _recordNode.requestFocus();
      }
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
          onPressed: _record,
        ),
      );
    }
    return ShortcutRecorder(
      key: ValueKey(_recordingId),
      settingKey: shortcut.settingKey,
      actionName: shortcut.describe(),
      currentShortcut: shortcut.key,
      candidate: _candidate,
      onChosen: _onChosen,
      onDone: _stopAndFocus,
      onLeave: () => setState(() => _isRecording = false),
      onAsked: widget.onAsked,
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
