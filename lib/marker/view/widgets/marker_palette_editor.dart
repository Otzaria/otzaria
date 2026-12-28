import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/settings/l10n/settings_dialog_scope.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/marker_colors.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/app_color_swatch.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

/// נפתח מההגדרות, ולכן בשפה ובכיווניות שלהן; התוכן נגלל בחלון נמוך.
Future<void> showMarkerPaletteEditor(BuildContext context) =>
    showDialogUntilTornDown<void>(
      context: context,
      builder: settingsDialogBuilder(
        context,
        (dialogContext) => AppDialogFrame(
          title: dialogContext.settingsText('צבעי המרקר'),
          icon: FluentIcons.color_24_regular,
          scrollable: true,
          actions: [
            ActionButton.neutral(
              text: dialogContext.settingsText('סגור'),
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ],
          child: const MarkerPaletteEditor(),
        ),
      ),
    );

/// עריכת פלטת המרקר. כל שינוי נשמר מיד; הסדר כאן הוא סדר התפריט בקורא.
/// שינוי צבע חל מיד גם על כל הסימונים שכבר צוירו בו.
class MarkerPaletteEditor extends StatelessWidget {
  const MarkerPaletteEditor({super.key});

  static const List<double> _opacities = [0.35, 0.5, 0.65, 0.8, 1];

  @override
  Widget build(BuildContext context) {
    final settings = MarkerSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final palette = settings.palette;
        void save(List<MarkerColor> colors, {String? defaultColorId}) =>
            settings.setPalette(
              MarkerPalette(
                colors: colors,
                defaultColorId: defaultColorId ?? palette.defaultColorId,
              ),
            );
        void replace(int index, MarkerColor color) =>
            save([...palette.colors]..[index] = color);
        void move(int index, int delta) {
          final colors = [...palette.colors];
          final color = colors.removeAt(index);
          colors.insert(index + delta, color);
          save(colors);
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.settingsText(
                'רק שמונת הצבעים הראשונים שמופעלים מוצגים בתפריט.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppTokens.spaceSM),
            for (var i = 0; i < palette.colors.length; i++)
              _ColorRow(
                key: ValueKey(palette.colors[i].id),
                color: palette.colors[i],
                isDefault: palette.colors[i].id == palette.defaultColorId,
                canMoveUp: i > 0,
                canMoveDown: i < palette.colors.length - 1,
                canDelete: palette.colors.length > 1,
                opacities: _opacities,
                onChanged: (color) => replace(i, color),
                onMakeDefault: () =>
                    save(palette.colors, defaultColorId: palette.colors[i].id),
                onMoveUp: () => move(i, -1),
                onMoveDown: () => move(i, 1),
                onDelete: () async {
                  final confirmed = await showWarningDialog(
                    context: context,
                    title: context.settingsText('למחוק את הצבע?'),
                    content: context.settingsText(
                      'סימונים בצבע הזה יישמרו בצבע שהיה להם.',
                    ),
                    confirmText: context.settingsText('מחק'),
                    cancelText: context.settingsText('ביטול'),
                  );
                  if (confirmed == true) {
                    save([...palette.colors]..removeAt(i));
                  }
                },
              ),
            const SizedBox(height: AppTokens.spaceSM),
            Wrap(
              spacing: AppTokens.spaceSM,
              runSpacing: AppTokens.spaceSM,
              children: [
                if (palette.colors.length < MarkerPalette.maxColors)
                  ActionButton.recommended(
                    text: context.settingsText('הוספת צבע'),
                    onPressed: () => save([
                      ...palette.colors,
                      MarkerColor(
                        id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
                        label: context.settingsText('צבע חדש'),
                        hex: MarkerColor.hexOf(
                          MarkerColors
                              .presets[palette.colors.length %
                                  MarkerColors.presets.length]
                              .color
                              .toARGB32(),
                        ),
                        enabled:
                            palette.menuColors.length <
                            MarkerPalette.maxMenuColors,
                      ),
                    ]),
                  ),
                ActionButton.ghost(
                  text: context.settingsText('איפוס לברירת המחדל'),
                  onPressed: () async {
                    final confirmed = await showWarningDialog(
                      context: context,
                      title: context.settingsText('לאפס את הצבעים?'),
                      content: context.settingsText(
                        'צבעי ברירת המחדל יחזרו. צבעים שהוספת או ששינית '
                        'יימחקו, והסימונים עצמם יישארו.',
                      ),
                      confirmText: context.settingsText('אפס'),
                      cancelText: context.settingsText('ביטול'),
                    );
                    if (confirmed == true) {
                      await settings.setPalette(MarkerPalette.defaults());
                    }
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _ColorRow extends StatefulWidget {
  final MarkerColor color;
  final bool isDefault;
  final bool canMoveUp;
  final bool canMoveDown;
  final bool canDelete;
  final List<double> opacities;
  final ValueChanged<MarkerColor> onChanged;
  final VoidCallback onMakeDefault;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onDelete;

  const _ColorRow({
    super.key,
    required this.color,
    required this.isDefault,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.canDelete,
    required this.opacities,
    required this.onChanged,
    required this.onMakeDefault,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
  });

  @override
  State<_ColorRow> createState() => _ColorRowState();
}

class _ColorRowState extends State<_ColorRow> {
  late final TextEditingController _label = TextEditingController(
    text: widget.color.label,
  );
  final FocusNode _labelFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _labelFocus.addListener(() {
      if (!_labelFocus.hasFocus) _commitLabel();
    });
  }

  @override
  void didUpdateWidget(covariant _ColorRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // שינוי מחלון אחר אינו דורס הקלדה שבאמצע.
    if (!_labelFocus.hasFocus && widget.color.label != _label.text) {
      _label.text = widget.color.label;
    }
  }

  @override
  void dispose() {
    _labelFocus.dispose();
    _label.dispose();
    super.dispose();
  }

  void _commitLabel() {
    final label = MarkerColor.normalizeLabel(_label.text);
    if (label != widget.color.label) {
      widget.onChanged(widget.color.copyWith(label: label));
    }
  }

  Future<void> _askHex() async {
    final value = await showInputDialog(
      context: context,
      title: context.settingsText('קוד צבע'),
      subtitle: context.settingsText('בתבנית #RRGGBB'),
      labelText: context.settingsText('קוד צבע'),
      initialValue: widget.color.hex,
      confirmText: context.settingsText('שמור'),
      cancelText: context.settingsText('ביטול'),
      icon: FluentIcons.color_24_regular,
    );
    final hex = MarkerColor.normalizeHex(value?.trim());
    if (!mounted || hex == null) return;
    widget.onChanged(widget.color.copyWith(hex: hex));
  }

  /// הגוונים המוכנים בעיגולי צבע, ומהם מעבר לקוד צבע חופשי.
  Future<void> _pickHue() async {
    final current = widget.color.hex;
    final value = await showDialogUntilTornDown<String>(
      context: context,
      builder: settingsDialogBuilder(
        context,
        (dialogContext) => AppDialogFrame(
          title: dialogContext.settingsText('בחירת גוון'),
          icon: FluentIcons.color_24_regular,
          size: AppDialogSize.small,
          actions: [
            ActionButton.neutral(
              text: dialogContext.settingsText('קוד צבע…'),
              onPressed: () => Navigator.of(dialogContext).pop(_customHex),
            ),
            ActionButton.neutral(
              text: dialogContext.settingsText('ביטול'),
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ],
          child: Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final preset in MarkerColors.presets)
                AppColorSwatch(
                  color: preset.color,
                  selected:
                      MarkerColor.hexOf(preset.color.toARGB32()) == current,
                  label: dialogContext.settingsText(preset.name),
                  onTap: () => Navigator.of(
                    dialogContext,
                  ).pop(MarkerColor.hexOf(preset.color.toARGB32())),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || value == null) return;
    if (value == _customHex) return _askHex();
    widget.onChanged(widget.color.copyWith(hex: value));
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    final modeLabels = {
      MarkerStyleMode.background: context.settingsText('רקע לטקסט'),
      MarkerStyleMode.underline: context.settingsText('קו תחתון'),
      MarkerStyleMode.box: context.settingsText('מסגרת'),
      MarkerStyleMode.text: context.settingsText('צבע לטקסט'),
    };
    final swatch = AppColorSwatch(
      color: Color(color.argb),
      selected: false,
      label: context.settingsText('בחירת גוון'),
      onTap: _pickHue,
    );
    final name = SizedBox(
      width: _labelWidth,
      child: RtlTextField(
        controller: _label,
        focusNode: _labelFocus,
        inputFormatters: [
          LengthLimitingTextInputFormatter(MarkerColor.maxLabelLength),
        ],
        decoration: InputDecoration(
          hintText: context.settingsText('שם הצבע'),
          isDense: true,
        ),
        onSubmitted: (_) => _commitLabel(),
      ),
    );
    final controls = <Widget>[
      AppPopupMenuButton<MarkerStyleMode>(
        tooltip: modeLabels[color.mode],
        iconData: FluentIcons.paint_brush_24_regular,
        initialValue: color.mode,
        onSelected: (mode) => widget.onChanged(color.copyWith(mode: mode)),
        entries: [
          for (final mode in MarkerStyleMode.values)
            AppMenuEntry(value: mode, label: modeLabels[mode]!),
        ],
      ),
      AppPopupMenuButton<double>(
        tooltip: context.settingsText('אטימות'),
        iconData: FluentIcons.color_background_24_regular,
        initialValue: color.opacity,
        onSelected: (opacity) =>
            widget.onChanged(color.copyWith(opacity: opacity)),
        entries: [
          for (final opacity in widget.opacities)
            AppMenuEntry(value: opacity, label: '${(opacity * 100).round()}%'),
        ],
      ),
      Tooltip(
        message: context.settingsText('מוצג בתפריט'),
        child: Switch(
          value: color.enabled,
          onChanged: (enabled) =>
              widget.onChanged(color.copyWith(enabled: enabled)),
        ),
      ),
      AppIconButton(
        size: AppIconButtonSize.medium,
        tooltip: widget.isDefault
            ? context.settingsText('צבע ברירת המחדל')
            : context.settingsText('קביעה כברירת מחדל'),
        isSelected: widget.isDefault,
        onPressed: color.enabled && !widget.isDefault
            ? widget.onMakeDefault
            : null,
        icon: const Icon(FluentIcons.star_24_regular),
        selectedIcon: const Icon(FluentIcons.star_24_filled),
      ),
    ];
    // הזזה ומחיקה בתפריט ⋯ של השורה, כמו ברשימת המסדים המצורפים.
    final more = AppPopupMenuButton<_RowAction>(
      tooltip: context.settingsText('אפשרויות'),
      iconData: FluentIcons.more_vertical_24_regular,
      onSelected: (action) => switch (action) {
        _RowAction.moveUp => widget.onMoveUp(),
        _RowAction.moveDown => widget.onMoveDown(),
        _RowAction.delete => widget.onDelete(),
      },
      entries: [
        AppMenuEntry(
          value: _RowAction.moveUp,
          label: context.settingsText('הזז למעלה'),
          icon: FluentIcons.arrow_up_24_regular,
          enabled: widget.canMoveUp,
        ),
        AppMenuEntry(
          value: _RowAction.moveDown,
          label: context.settingsText('הזז למטה'),
          icon: FluentIcons.arrow_down_24_regular,
          enabled: widget.canMoveDown,
        ),
        AppMenuEntry(
          value: _RowAction.delete,
          label: context.settingsText('מחיקת הצבע'),
          icon: FluentIcons.delete_24_regular,
          enabled: widget.canDelete,
          isDestructive: true,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceXS),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // בחלון צר הפקדים יורדים לשורה שנייה, והשם מקבל את כל הרוחב.
          final wide = constraints.maxWidth >= _singleRowWidth;
          final first = Row(
            children: [
              swatch,
              const SizedBox(width: AppTokens.spaceSM),
              wide ? Flexible(child: name) : Expanded(child: name),
              const SizedBox(width: AppTokens.spaceSM),
              if (wide) ...controls,
              more,
            ],
          );
          if (wide) return first;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              first,
              Row(children: controls),
            ],
          );
        },
      ),
    );
  }

  /// הכפתור "קוד צבע…" בבחירת הגוון; אינו קוד צבע תקין.
  static const String _customHex = 'custom';

  /// רוחב שדה השם: מספיק ל-[MarkerColor.maxLabelLength] אותיות בערך.
  static const double _labelWidth = 160;

  /// מתחת לרוחב הזה שורת הצבע מתפצלת לשתיים.
  static const double _singleRowWidth = 440;
}

enum _RowAction { moveUp, moveDown, delete }
