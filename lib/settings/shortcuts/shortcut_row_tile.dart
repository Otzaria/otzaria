import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_anchor.dart';
import 'package:otzaria/settings/search/settings_highlighted_text.dart';
import 'package:otzaria/settings/shortcuts/shortcut_editor.dart';
import 'package:otzaria/settings/shortcuts/shortcut_list_model.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

/// שורה של קיצור: פעולה (לחיצה על השורה מקליטה בתוכה), קיצור קבוע לקריאה
/// בלבד, או קיצור דינמי. משמשת את הנושאים, את "קיצורים ששינית" ואת החיפוש.
class ShortcutRowTile extends StatefulWidget {
  const ShortcutRowTile({
    super.key,
    required this.row,
    required this.model,
    this.query = '',
    this.showDefault = false,
  });

  final ShortcutRow row;
  final ShortcutListModel model;

  /// החלק בשם שמתאים לחיפוש מודגש.
  final String query;

  /// מציג את ברירת המחדל במקום ההסבר.
  final bool showDefault;

  /// העוגן שהניווט מהחיפוש גולל אליו ומבזיק אותו.
  static String anchorId(String rowId) => 'shortcuts.row.$rowId';

  @override
  State<ShortcutRowTile> createState() => _ShortcutRowTileState();
}

class _ShortcutRowTileState extends State<ShortcutRowTile> {
  /// כפתור הצירוף ברוחב אחיד, כדי שהכפתורים יעמדו בטור. צר כשאחרת לא היה
  /// נשאר מקום לשם.
  static const double _keyWidth = 176;
  static const double _narrowKeyWidth = 136;

  /// הרוחב (בגודל הכתב הרגיל) שנשמר לשם; כשאין אותו הכפתור יורד מתחתיו.
  static const double _minTitleWidth = 140;

  /// האייקון והרווחים שסביב השם, בלי ריפוד השורה.
  static const double _rowChrome = AppTokens.iconLG + 2 * AppTokens.spaceMD;

  /// מתחת לרוחב הזה "ערוך" ו"מחק" יורדים מתחת לשם של קיצור דינמי.
  static const double _dynamicStackedBelow = 640;

  final _focusNode = FocusNode(debugLabel: 'shortcut_row');

  ShortcutRow get _row => widget.row;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  bool _isRecording = false;

  /// צירוף שההקלטה נפתחת עם השאלה עליו.
  String? _candidate;

  /// מבדיל בין ההקלטה ששומרת עכשיו לבין אחת שנפתחה אחריה.
  int _recordingId = 0;

  void _record([String? candidate]) => setState(() {
    _isRecording = true;
    _recordingId++;
    _candidate = candidate;
  });

  Future<bool> _save(ShortcutChoice choice) async {
    final editor = ShortcutEditor(context);
    final recordingId = _recordingId;
    final saved = await editor.save(_row.id, _row.title, choice);
    final isAsking = mounted && _isRecording && recordingId == _recordingId;
    if (!saved && !isAsking) editor.reportNotSaved(_row.title);
    return saved;
  }

  void _stopRecording() => setState(() => _isRecording = false);

  void _stopAndFocus() {
    _stopRecording();
    // בזמן ההקלטה השורה אינה לחיצה, ולכן היא יכולה לקבל פוקוס רק בפריים הבא.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isRecording && AppWindowKeys.isActiveWindow(context)) {
        _focusNode.requestFocus();
      }
    });
  }

  Future<void> _reset() async {
    _focusNode.requestFocus();
    final editor = ShortcutEditor(context);
    final taken = await editor.resetToDefault(_row.id, _row.title);
    if (taken == null) return;
    // המשתמש עבר בינתיים למקום או לחלון אחר, ואין למשוך אותו בחזרה.
    mounted && _focusNode.hasFocus
        ? _record(taken)
        : editor.reportNotSaved(_row.title);
  }

  @override
  Widget build(BuildContext context) => SettingsAnchor(
    cardId: ShortcutRowTile.anchorId(_row.id),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (_row.dynamicShortcut != null) return _dynamicTile(context, scale);

        final padding =
            ListTileTheme.of(context).contentPadding ??
            AppTokens.listRowPadding;
        final available =
            constraints.maxWidth - padding.horizontal - _rowChrome;
        final minTitle = _minTitleWidth * scale;
        final keyScale = scale.clamp(1.0, 1.5);
        final keyWidth =
            (available - _keyWidth * keyScale >= minTitle
                ? _keyWidth
                : _narrowKeyWidth) *
            keyScale;
        final isChanged = widget.model.table.isChanged(_row.id);
        final resetWidth = isChanged
            ? AppTokens.spaceSM +
                  AppIconButtonSize.small.extent(
                    compact: AppDensity.of(context).isCompact,
                  )
            : 0;
        final stacked = available - keyWidth - resetWidth < minTitle;
        if (_row.fixed case final fixed?) {
          final keys = _ltr(
            MetaChip(
              label: fixed.keysLabel,
              tooltip: switch (fixed.note) {
                null => null,
                final note => context.settingsText(note),
              },
            ),
          );
          return stacked
              ? _tile(context, below: [keys])
              : _tile(
                  context,
                  trailing: [
                    SizedBox(
                      width: keyWidth,
                      child: Center(heightFactor: 1, child: keys),
                    ),
                  ],
                );
        }
        final Widget content;
        if (_isRecording) {
          content = ShortcutRecorder(
            key: ValueKey(_recordingId),
            settingKey: _row.id,
            actionName: _row.title,
            currentShortcut: _row.combo,
            candidate: _candidate,
            onChosen: _save,
            onDone: _stopAndFocus,
            onLeave: _stopRecording,
            builder: (context, keyBox, details) {
              // ListTile מצמצם לפיה את הרווח שבין האייקון לשם.
              final density = Theme.of(context).visualDensity;
              final box = [SizedBox(width: keyWidth, child: keyBox)];
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _tile(
                    context,
                    trailing: stacked ? const [] : box,
                    below: stacked ? box : const [],
                  ),
                  Padding(
                    // מתחת לשם.
                    padding: padding
                        .add(
                          EdgeInsetsDirectional.only(
                            start:
                                AppTokens.iconLG +
                                AppTokens.spaceMD +
                                2 * density.horizontal,
                          ),
                        )
                        .resolve(Directionality.of(context))
                        .copyWith(top: 0, bottom: AppTokens.spaceSM),
                    child: details,
                  ),
                ],
              );
            },
          );
        } else {
          final controls = [
            if (isChanged) _resetButton(context),
            _keyButton(context, keyWidth, stacked: stacked),
          ];
          content = _tile(
            context,
            trailing: stacked ? const [] : controls,
            below: stacked ? controls.reversed.toList() : const [],
            onTap: _record,
          );
        }
        return AppMotion.reduced(context)
            ? content
            : AnimatedSize(
                duration: AppTokens.animFast,
                curve: AppTokens.curveStandard,
                alignment: Alignment.topCenter,
                child: content,
              );
      },
    ),
  );

  Widget _tile(
    BuildContext context, {
    List<Widget> trailing = const [],
    List<Widget> below = const [],
    VoidCallback? onTap,
  }) {
    final details = [
      ?_conflictText(context),
      if (_subtitle(context) case final subtitle?)
        SettingsHighlightedText(
          text: subtitle,
          query: widget.query,
          style: AppTextStyles.settingSubtitle,
          maxLines: 4,
        ),
      if (below.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: AppTokens.spaceSM),
          child: Wrap(
            spacing: AppTokens.spaceSM,
            runSpacing: AppTokens.spaceXS,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: below,
          ),
        ),
    ];
    return SettingsActionTile(
      leading: _icon(),
      title: _title(),
      subtitle: details.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: details,
            ),
      actions: trailing,
      responsiveActions: false,
      focusNode: _focusNode,
      onTap: onTap,
    );
  }

  Widget _title() => SettingsHighlightedText(
    text: _row.title,
    query: widget.query,
    style: AppTextStyles.settingTitle,
    maxLines: 3,
  );

  Widget _dynamicTile(BuildContext context, double scale) {
    final shortcut = _row.dynamicShortcut!;
    return SettingsActionTile(
      leading: _icon(),
      title: _title(),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ?_conflictText(context),
          Text(
            _row.combo.isEmpty
                ? context.settingsText('לא הוגדר')
                : isolatedShortcut(_row.combo),
            style: AppTextStyles.settingSubtitle,
          ),
        ],
      ),
      columnBelowWidth: _dynamicStackedBelow * scale,
      focusNode: _focusNode,
      actions: [
        ActionButton.neutral(
          text: context.settingsText('ערוך'),
          onPressed: () => ShortcutEditor(context).editDynamic(shortcut),
        ),
        ActionButton.warningSoft(
          text: context.settingsText('מחק'),
          onPressed: () => ShortcutEditor(context).removeDynamic(shortcut),
        ),
      ],
    );
  }

  Widget _icon() {
    if (_row.iconScale == 1) return RtlIcon(_row.icon);
    final size = AppTokens.iconLG * _row.iconScale;
    return SizedBox.square(
      dimension: AppTokens.iconLG,
      child: OverflowBox(
        minWidth: size,
        maxWidth: size,
        minHeight: size,
        maxHeight: size,
        child: RtlIcon(_row.icon, size: size),
      ),
    );
  }

  String? _subtitle(BuildContext context) {
    if (!widget.showDefault) return _row.subtitle;
    final combo = ShortcutTable.defaultOf(_row.id);
    return context.settingsText(
      'ברירת המחדל: {keys}',
      args: {
        'keys': combo.isEmpty
            ? context.settingsText('בלי קיצור')
            : isolatedShortcut(combo),
      },
    );
  }

  Widget? _conflictText(BuildContext context) {
    final names = widget.model.conflictNames(_row);
    if (names.isEmpty) return null;
    final color = Theme.of(context).colorScheme.error;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          FluentIcons.warning_16_regular,
          size: AppTokens.iconSM,
          color: color,
        ),
        const SizedBox(width: AppTokens.spaceXS),
        Flexible(
          child: Text(
            context.settingsText(
              'אותו צירוף משמש גם: {actions}',
              args: {'actions': names.join(', ')},
            ),
            style: AppTextStyles.settingSubtitle.copyWith(color: color),
          ),
        ),
      ],
    );
  }

  Widget _resetButton(BuildContext context) {
    final combo = ShortcutTable.defaultOf(_row.id);
    // השורה מסמנת את עצמה גם כשהפוקוס על משהו בתוכה, ולכן בעץ הפוקוס הכפתור
    // יושב לצדה ולא מתחתיה.
    return Focus(
      parentNode: Focus.maybeOf(
        this.context,
        scopeOk: true,
        createDependency: false,
      ),
      canRequestFocus: false,
      skipTraversal: true,
      child: AppIconButton(
        size: AppIconButtonSize.small,
        icon: const Icon(FluentIcons.arrow_reset_24_regular),
        tooltip: context.settingsText(
          'החזר לברירת המחדל ({keys})',
          args: {
            'keys': combo.isEmpty
                ? context.settingsText('בלי קיצור')
                : isolatedShortcut(combo),
          },
        ),
        onPressed: _reset,
      ),
    );
  }

  /// השורה כולה היא הכפתור, ולכן כאן יש רק מראה: בלי תחנת Tab ובלי הכרזה
  /// נוספת לקורא מסך. מתחת לשם ([stacked]) הכפתור מתרחב לפי הצירוף.
  Widget _keyButton(
    BuildContext context,
    double width, {
    required bool stacked,
  }) {
    final hasShortcut = _row.combo.isNotEmpty;
    final button = hasShortcut
        ? _ltr(
            _withPadding(
              context,
              AppTokens.spaceSM,
              ActionButton.neutral(
                text: shortcutLabel(_row.combo),
                textAlign: TextAlign.center,
                onPressed: _record,
              ),
            ),
          )
        : _withPadding(
            context,
            // מתחת לשם הטקסט מתחיל בקו שלו.
            stacked ? 0 : AppTokens.spaceSM,
            ActionButton.ghost(
              text: context.settingsText('הוסף קיצור'),
              textAlign: stacked ? TextAlign.start : TextAlign.center,
              onPressed: _record,
            ),
          );
    return Semantics(
      label: hasShortcut
          ? context.settingsText(
              'הקיצור: {keys}. לחץ לשינוי',
              args: {'keys': isolatedShortcut(_row.combo)},
            )
          : context.settingsText('הוסף קיצור'),
      child: ExcludeSemantics(
        child: ExcludeFocus(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: stacked && !hasShortcut ? 0 : width,
              maxWidth: stacked ? double.infinity : width,
            ),
            child: button,
          ),
        ),
      ),
    );
  }

  /// ריפוד צר, כדי שצירוף של שלושה מקשים ייכנס בשורה אחת ברוחב האחיד.
  static Widget _withPadding(
    BuildContext context,
    double horizontal,
    Widget button,
  ) {
    final style = ButtonStyle(
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: horizontal),
      ),
      minimumSize: horizontal == 0
          ? const WidgetStatePropertyAll(Size(0, AppTokens.spaceXL))
          : null,
    );
    return FilledButtonTheme(
      data: FilledButtonThemeData(
        style: style.merge(FilledButtonTheme.of(context).style),
      ),
      child: TextButtonTheme(
        data: TextButtonThemeData(
          style: style.merge(TextButtonTheme.of(context).style),
        ),
        child: button,
      ),
    );
  }

  static Widget _ltr(Widget child) =>
      Directionality(textDirection: TextDirection.ltr, child: child);
}
