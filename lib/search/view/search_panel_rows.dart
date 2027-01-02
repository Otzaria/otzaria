import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

/// מקטע בחלונית החיפוש: כותרת קטנה ומתחתיה כרטיס של שורות.
class SearchPanelSection extends StatelessWidget {
  const SearchPanelSection({
    super.key,
    required this.title,
    required this.children,
    this.action,
  });

  final String title;

  /// פעולה בקצה שורת הכותרת.
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final density = AppDensity.of(context);
    return Padding(
      padding: EdgeInsets.only(top: density.spacing(AppTokens.spaceMD)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: SearchPanelHeading(title)),
              ?action,
            ],
          ),
          SizedBox(height: density.spacing(AppTokens.spaceXS)),
          AppCard.section(children: children),
        ],
      ),
    );
  }
}

/// הכותרת הקטנה שמעל כרטיס (DD-14: בחלונית החיפוש הכותרות קטנות).
class SearchPanelHeading extends StatelessWidget {
  const SearchPanelHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

/// שורה אחידה בכרטיס: אייקון, שם והסבר, ופקד או ערך בסוף.
class SearchPanelRow extends StatelessWidget {
  const SearchPanelRow({
    super.key,
    required this.title,
    this.icon,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  static const double _minHeight = 44;

  /// 44, ובמצומצם 40, יעד הלחיצה בדסקטופ (סעיף 2.5.6).
  static double minHeight(BuildContext context) =>
      AppDensity.of(context).isCompact ? 40 : _minHeight;

  /// גובה שורה שנלחצת: במגע לפחות יעד מגע מלא.
  static double tapHeight(BuildContext context) =>
      AppDensity.minTapTarget(context).clamp(minHeight(context), 48);

  /// החלק המרבי של השורה שהערך או הפקד תופסים, כדי שהשם יישאר קריא.
  static const double _maxTrailingShare = 0.6;

  final String title;
  final IconData? icon;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final density = AppDensity.of(context);
    final trailing = this.trailing;
    final content = LayoutBuilder(
      builder: (context, constraints) => ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: onTap == null ? minHeight(context) : tapHeight(context),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: density.spacing(AppTokens.spaceSMD),
            vertical: density.spacing(AppTokens.spaceXS),
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: AppTokens.iconMD,
                  color: enabled ? cs.primary : theme.disabledColor,
                ),
                const SizedBox(width: AppTokens.spaceSM),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: enabled ? cs.onSurface : theme.disabledColor,
                      ),
                    ),
                    if (subtitle case final subtitle?)
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: enabled
                              ? cs.onSurfaceVariant
                              : theme.disabledColor,
                        ),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: AppTokens.spaceSM),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * _maxTrailingShare,
                  ),
                  child: trailing,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (onTap == null) return content;
    return InkWell(onTap: enabled ? onTap : null, child: content);
  }
}

/// הערך הנוכחי בסוף שורה שפותחת משהו, עם חץ.
class SearchPanelValue extends StatelessWidget {
  const SearchPanelValue(this.value, {super.key});

  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        const SizedBox(width: AppTokens.spaceXS),
        Icon(
          FluentIcons.chevron_down_16_regular,
          size: AppTokens.iconSM,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ],
    );
  }
}

/// שורת כן/לא: לחיצה בכל מקום בשורה מחליפה את המתג.
class SearchSwitchRow extends StatelessWidget {
  const SearchSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: SearchPanelRow(
      title: title,
      subtitle: subtitle,
      enabled: enabled,
      onTap: () => onChanged(!value),
      trailing: ExcludeFocus(
        child: Switch(
          value: value,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onChanged: enabled ? onChanged : null,
        ),
      ),
    ),
  );
}

/// אפשרות בתפריט של [SearchChoiceRow].
class SearchChoice<T> {
  const SearchChoice(this.value, this.label, [this.description]);

  final T value;
  final String label;
  final String? description;
}

/// שורה שמציגה את הבחירה הנוכחית ופותחת תפריט קטן, צמוד לערך וברוחב תוכנו.
class SearchChoiceRow<T> extends StatefulWidget {
  const SearchChoiceRow({
    super.key,
    required this.title,
    required this.value,
    required this.choices,
    required this.onSelected,
  });

  final String title;
  final T value;
  final List<SearchChoice<T>> choices;
  final ValueChanged<T> onSelected;

  @override
  State<SearchChoiceRow<T>> createState() => _SearchChoiceRowState<T>();
}

class _SearchChoiceRowState<T> extends State<SearchChoiceRow<T>> {
  final _valueKey = GlobalKey();

  Future<void> _openMenu() async {
    final selected = await showAnchoredAppMenu<T>(
      context: context,
      anchorContext: _valueKey.currentContext!,
      alignToEnd: true,
      itemsBuilder: (metrics) => [
        for (final choice in widget.choices)
          buildAppPopupMenuItem<T>(
            context,
            AppMenuEntry(
              value: choice.value,
              label: choice.label,
              labelWidget: choice.description == null
                  ? null
                  : _buildChoice(context, choice),
            ),
            metrics,
            widget.value,
          ),
      ],
    );
    if (selected != null && mounted) widget.onSelected(selected);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: SearchPanelRow(
      title: widget.title,
      onTap: _openMenu,
      trailing: SearchPanelValue(
        key: _valueKey,
        widget.choices
            .firstWhere((choice) => choice.value == widget.value)
            .label,
      ),
    ),
  );

  Widget _buildChoice(BuildContext context, SearchChoice<T> choice) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceXS),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(choice.label),
          Text(
            choice.description!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// שורת מספר: כפתורי פחות/יותר ומספר שאפשר גם להקליד.
class SearchStepperRow extends StatefulWidget {
  const SearchStepperRow({
    super.key,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.subtitle,
    this.enabled = true,
    this.onClear,
    this.clearTooltip,
  }) : assert(onClear == null || clearTooltip != null);

  final String title;
  final String? subtitle;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;
  final bool enabled;

  /// מסיר את הערך; מוצג ככפתור לפני המספר.
  final VoidCallback? onClear;
  final String? clearTooltip;

  @override
  State<SearchStepperRow> createState() => _SearchStepperRowState();
}

class _SearchStepperRowState extends State<SearchStepperRow> {
  static const double _numberWidth = 32;

  late final _controller = TextEditingController(text: '${widget.value}');
  final _focusNode = FocusNode();

  /// הערך האחרון שנשלח: כשהוא חוזר מה-bloc באיחור הוא לא דורס הקלדה חדשה.
  late int _sent = widget.value;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(SearchStepperRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value && widget.value != _sent) _show();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) {
      _show();
      return;
    }
    // אחרי הפריים: הלחיצה שנתנה את המיקוד מציבה בו סמן.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focusNode.hasFocus) return;
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
  }

  void _show() {
    _sent = widget.value;
    _setText(widget.value);
  }

  void _setText(int value) {
    final text = '$value';
    if (_controller.text == text) return;
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  int get _current => int.tryParse(_controller.text) ?? widget.value;

  void _send(int value) {
    if (value == _sent) return;
    _sent = value;
    widget.onChanged(value);
  }

  void _step(int delta) {
    final next = (_current + delta).clamp(widget.min, widget.max);
    _setText(next);
    _send(next);
  }

  void _onTyped(String text) {
    final typed = int.tryParse(text);
    if (typed == null) return;
    final value = typed.clamp(widget.min, widget.max);
    if (value != typed) _setText(value);
    _send(value);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        _step(1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        _step(-1);
        return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget button(IconData icon, String tooltip, VoidCallback? onPressed) =>
        AppIconButton(
          size: AppIconButtonSize.small,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          icon: Icon(icon),
          tooltip: tooltip,
          onPressed: onPressed,
        );
    return SearchPanelRow(
      title: widget.title,
      subtitle: widget.subtitle,
      enabled: widget.enabled,
      trailing: ValueListenableBuilder(
        valueListenable: _controller,
        builder: (context, _, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.onClear != null)
              button(
                FluentIcons.dismiss_16_regular,
                widget.clearTooltip!,
                widget.enabled ? widget.onClear : null,
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: AppSurfaces.panelBackground(context),
                borderRadius: AppTokens.borderRadiusAll,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  button(
                    FluentIcons.subtract_16_regular,
                    context.settingsText('פחות'),
                    widget.enabled && _current > widget.min
                        ? () => _step(-1)
                        : null,
                  ),
                  SizedBox(
                    width: MediaQuery.textScalerOf(context).scale(_numberWidth),
                    child: Semantics(
                      label: widget.title,
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: _onKey,
                        child: RtlTextField(
                          controller: _controller,
                          focusNode: _focusNode,
                          enabled: widget.enabled,
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(3),
                          ],
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: widget.enabled
                                ? cs.onSurface
                                : theme.disabledColor,
                          ),
                          decoration: const InputDecoration.collapsed(
                            hintText: null,
                          ),
                          onChanged: _onTyped,
                        ),
                      ),
                    ),
                  ),
                  button(
                    FluentIcons.add_16_regular,
                    context.settingsText('יותר'),
                    widget.enabled && _current < widget.max
                        ? () => _step(1)
                        : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// קבוצת שבבים בכרטיס, עם תווית קטנה מעליהם.
class SearchChipGroup extends StatelessWidget {
  const SearchChipGroup({super.key, this.label, required this.children});

  final String? label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final density = AppDensity.of(context);
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: density.spacing(AppTokens.spaceSMD),
          vertical: density.spacing(AppTokens.spaceSM),
        ),
        child: Column(
          children: [
            if (label case final label?) ...[
              Text(
                label,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppTokens.spaceXS),
            ],
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppTokens.spaceSM,
              runSpacing: AppTokens.spaceXS,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: children,
            ),
          ],
        ),
      ),
    );
  }
}
