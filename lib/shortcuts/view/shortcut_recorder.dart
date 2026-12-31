import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_action.dart';
import 'package:otzaria/shortcuts/shortcut_assessment.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_recording.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/view/shortcut_explanations.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/misc/keyboard_dialog_navigation.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

/// מה המשתמש בחר בהקלטה.
sealed class ShortcutChoice {
  const ShortcutChoice();
}

/// הצירוף [combo], שיילקח מהפעולות [takenFrom] באישור המשתמש.
class ShortcutChosen extends ShortcutChoice {
  const ShortcutChosen(this.combo, {this.takenFrom = const []});

  final String combo;
  final List<String> takenFrom;
}

class ShortcutCleared extends ShortcutChoice {
  const ShortcutCleared();
}

/// הקלטת צירוף בתוך השורה: מקליט מיד, מסיים עם צירוף פנוי, ושואל כשהצירוף
/// תפוס או מסוכן. לחיצה או מעבר פוקוס אל מחוץ לשורה מבטלים. השמירה בידי מי
/// שמציג אותו.
class ShortcutRecorder extends StatefulWidget {
  const ShortcutRecorder({
    super.key,
    required this.settingKey,
    required this.actionName,
    required this.onDone,
    required this.onLeave,
    required this.builder,
    this.currentShortcut = '',
    this.candidate,
  });

  /// המפתח שלו מוקלט הצירוף, לבדיקת התנגשויות וברירת מחדל.
  final String settingKey;
  final String actionName;
  final String currentShortcut;

  /// צירוף שנבדק כבר בפתיחה, כאילו הוקש.
  final String? candidate;

  /// נבחר צירוף, או null בביטול. הפוקוס אמור לחזור למי שפתח את ההקלטה.
  final ValueChanged<ShortcutChoice?> onDone;

  /// המשתמש עבר למקום אחר, והפוקוס נשאר שם.
  final VoidCallback onLeave;

  /// [keyBox] בא במקום כפתור הקיצור, ו-[details] (ההסבר והכפתורים) מתחתיו.
  final Widget Function(BuildContext context, Widget keyBox, Widget details)
  builder;

  @override
  State<ShortcutRecorder> createState() => _ShortcutRecorderState();
}

class _ShortcutRecorderState extends State<ShortcutRecorder>
    with DialogFocusRestorerMixin<ShortcutRecorder> {
  /// מקשי נעילה נלחצים בטעות ואינם צירוף.
  static final _lockKeys = {
    LogicalKeyboardKey.capsLock,
    LogicalKeyboardKey.numLock,
    LogicalKeyboardKey.scrollLock,
    LogicalKeyboardKey.fn,
  };

  final _areaNode = FocusNode(debugLabel: 'shortcut_recorder');
  final _boxNode = FocusNode(debugLabel: 'shortcut_recorder_box');
  final _confirmNode = FocusNode(debugLabel: 'shortcut_recorder_confirm');

  /// מקשי הצירוף שמוחזקים עכשיו, לפני שהוקש המקש הראשי.
  Set<LogicalKeyboardKey> _held = const {};

  /// צירוף שהוקש ומחכה להחלטה. null = עדיין מקליטים.
  ShortcutAssessment? _pending;
  bool _isDone = false;
  bool _hadFocus = false;

  @override
  void initState() {
    super.initState();
    ShortcutRecording.begin();
    FocusManager.instance.addListener(_onPrimaryFocusChange);
    registerDialogFocusRestorer(_boxNode);
    if (widget.candidate case final candidate?) _pending = _assess(candidate);
    _focusAndReveal();
  }

  @override
  void dispose() {
    ShortcutRecording.end();
    FocusManager.instance.removeListener(_onPrimaryFocusChange);
    _confirmNode.dispose();
    _boxNode.dispose();
    _areaNode.dispose();
    super.dispose();
  }

  ShortcutAssessment _assess(String combo) => assessShortcut(
    combo,
    key: widget.settingKey,
    table: ShortcutTable.read(),
  );

  void _finish(ShortcutChoice? choice) {
    if (_isDone) return;
    _isDone = true;
    widget.onDone(choice);
  }

  void _leave() {
    if (_isDone) return;
    _isDone = true;
    widget.onLeave();
  }

  void _submit(String combo) {
    final assessment = _assess(combo);
    final unchanged =
        combo == widget.currentShortcut && assessment.holders.isEmpty;
    if (assessment.isFree || unchanged) {
      _finish(ShortcutChosen(combo));
      return;
    }
    setState(() {
      _held = const {};
      _pending = assessment;
    });
    _focusAndReveal();
  }

  /// הקשה על אות מתוך הרגל לא תאושר ברווח שאחריה, ולכן שם הפוקוס נשאר בתיבה.
  void _focusAndReveal() {
    final pending = _pending;
    final confirms =
        pending != null &&
        !pending.isBlocked &&
        (pending.holders.isNotEmpty || pending.risk != ShortcutRisk.typing);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      (confirms ? _confirmNode : _boxNode).requestFocus();
      await _reveal();
      // בסוף הרשימה אפשר לגלול עד הסוף רק אחרי שהשורה גדלה.
      if (mounted) await _reveal();
    });
  }

  /// זז רק כשתחתית השורה מחוץ למסך.
  Future<void> _reveal() => Scrollable.ensureVisible(
    context,
    duration: AppMotion.duration(context, AppTokens.animFast),
    curve: AppTokens.curveStandard,
    alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
  );

  /// מאזין ל-FocusManager ולא לאזור עצמו: כשהחלון מאבד את הפוקוס ההקלטה
  /// נמשכת, אבל אם הוא נוחת אחר כך בחלון אחר של התוכנה היא נסגרת.
  void _onPrimaryFocusChange() {
    if (_areaNode.hasFocus) _hadFocus = true;
    if (_areaNode.hasFocus || !_hadFocus) return;
    // כפתור שנעלם מעביר את הפוקוס לתיבה רק בפריים הבא.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || _areaNode.hasFocus) return;
        final manager = FocusManager.instance;
        if (manager.primaryFocus == manager.rootScope) {
          if (_held.isNotEmpty) setState(() => _held = const {});
          return;
        }
        _leave();
      })
      ..ensureVisualUpdate();
  }

  KeyEventResult _onKeyEvent(FocusNode _, KeyEvent event) {
    final held = ShortcutHelper.pressedModifiers;
    if (event is KeyUpEvent) {
      if (_held.isNotEmpty) setState(() => _held = held);
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    final isEnter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    final hasShiftOnly = held.isNotEmpty && held.every(_isShift);
    if (key == LogicalKeyboardKey.tab && (held.isEmpty || hasShiftOnly)) {
      return KeyEventResult.ignored;
    }
    // החזקת המקש שפתח את ההקלטה לא תפעיל כפתור ולא תוקלט.
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    if (held.isEmpty && key == LogicalKeyboardKey.escape) {
      _finish(null);
      return KeyEventResult.handled;
    }
    if (held.isEmpty && (isEnter || key == LogicalKeyboardKey.space)) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (!_boxNode.hasPrimaryFocus &&
          focused != null &&
          DialogKeyboardNavigator.focusedControlOwnsEnter(focused)) {
        return KeyEventResult.ignored;
      }
      if (isEnter) return KeyEventResult.handled;
    }
    if (ShortcutHelper.isModifierKey(key)) {
      setState(() => _held = held);
      return KeyEventResult.handled;
    }
    if (_lockKeys.contains(key)) return KeyEventResult.ignored;

    _submit(ShortcutHelper.shortcutFromEvent(event));
    return KeyEventResult.handled;
  }

  static bool _isShift(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.shift ||
      key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight;

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    return TapRegion(
      onTapOutside: (_) => _leave(),
      child: Focus(
        focusNode: _areaNode,
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _onKeyEvent,
        child: FocusTraversalGroup(
          child: widget.builder(
            context,
            _RecorderBox(
              focusNode: _boxNode,
              text: _boxText(context),
              isShortcut:
                  _held.isNotEmpty || (pending != null && pending.supported),
              tone: _held.isNotEmpty || pending == null
                  ? null
                  : pending.isBlocked
                  ? AppInfoBannerTone.error
                  : AppInfoBannerTone.warning,
              label: context.settingsText(
                'הקש את הצירוף החדש ל"{action}". Esc לביטול',
                args: {'action': widget.actionName},
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: pending != null
                  ? _pendingDetails(context, pending)
                  : _recordingDetails(context),
            ),
          ),
        ),
      ),
    );
  }

  String _boxText(BuildContext context) {
    if (_held.isNotEmpty) {
      final held = ShortcutHelper.formatKeysToShortcut(_held);
      return '${shortcutLabel('$held+')}…';
    }
    final pending = _pending;
    return pending != null && pending.supported
        ? shortcutLabel(pending.combo)
        : context.settingsText('הקש קיצור');
  }

  List<Widget> _recordingDetails(BuildContext context) {
    final current = widget.currentShortcut;
    final isDynamic = ShortcutTable.isDynamic(widget.settingKey);
    final defaultCombo = ShortcutTable.defaultOf(widget.settingKey);
    final canClear = current.isNotEmpty && !isDynamic;
    final canReset =
        !isDynamic && defaultCombo.isNotEmpty && defaultCombo != current;
    return [
      _line(
        Text(
          howToPressShortcut(context),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        [
          if (canClear)
            ActionButton.ghost(
              text: context.settingsText('ללא קיצור'),
              onPressed: () => _finish(const ShortcutCleared()),
            ),
          if (canReset)
            ActionButton.ghost(
              text: context.settingsText(
                'ברירת המחדל ({keys})',
                args: {'keys': isolatedShortcut(defaultCombo)},
              ),
              onPressed: () => _submit(defaultCombo),
            ),
          _cancelButton(context),
        ],
      ),
      if (current.isEmpty) ...[
        const SizedBox(height: AppTokens.spaceXS),
        _suggestions(
          context,
          context.settingsText('צירופים פנויים:'),
          freeShortcutsFor(
                widget.settingKey,
                ShortcutTable.read(),
              )
              .where((combo) => !canReset || combo != defaultCombo)
              .take(3)
              .toList(),
        ),
      ],
    ];
  }

  List<Widget> _pendingDetails(
    BuildContext context,
    ShortcutAssessment pending,
  ) => [
    Semantics(
      container: true,
      liveRegion: true,
      child: AppInfoBanner(
        tone: pending.isBlocked
            ? AppInfoBannerTone.error
            : AppInfoBannerTone.warning,
        message: _explain(context, pending),
      ),
    ),
    const SizedBox(height: AppTokens.spaceSM),
    _line(
      _suggestions(
        context,
        context.settingsText('פנוי וקרוב:'),
        pending.suggestions,
      ),
      [
        if (!pending.isBlocked) _confirmButton(context, pending),
        _cancelButton(context),
      ],
    ),
  ];

  /// [start] בתחילת השורה והכפתורים בסופה; כשאין מקום הם יורדים מתחתיו.
  static Widget _line(Widget start, List<Widget> buttons) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: AppTokens.spaceMD,
    runSpacing: AppTokens.spaceXS,
    children: [
      start,
      Wrap(
        spacing: AppTokens.spaceSM,
        runSpacing: AppTokens.spaceXS,
        children: buttons,
      ),
    ],
  );

  Widget _cancelButton(BuildContext context) => ActionButton.neutral(
    text: context.settingsText('ביטול'),
    onPressed: () => _finish(null),
  );

  /// מקש לבד הוא בדרך כלל טעות, ולכן שם השמירה אינה הפעולה המומלצת.
  Widget _confirmButton(BuildContext context, ShortcutAssessment pending) {
    void confirm() =>
        _finish(ShortcutChosen(pending.combo, takenFrom: pending.holders));
    final moves = pending.holders.isNotEmpty;
    final text = context.settingsText(moves ? 'העבר לכאן' : 'שמור בכל זאת');
    return !moves && pending.risk == ShortcutRisk.typing
        ? ActionButton.ghost(
            text: text,
            focusNode: _confirmNode,
            onPressed: confirm,
          )
        : ActionButton.recommended(
            text: text,
            focusNode: _confirmNode,
            onPressed: confirm,
          );
  }

  Widget _suggestions(
    BuildContext context,
    String label,
    List<String> combos,
  ) => combos.isEmpty
      ? const SizedBox.shrink()
      : Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppTokens.spaceSM,
          runSpacing: AppTokens.spaceXS,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodyMedium),
            for (final combo in combos)
              ActionButton.neutral(
                // בלי tooltip: כשהוא מוצג, Esc סוגר אותו ולא את ההקלטה.
                text: suggestedShortcut(combo),
                onPressed: () => _submit(combo),
              ),
          ],
        );

  String _explain(BuildContext context, ShortcutAssessment pending) {
    final use = explainShortcutUse(context, pending);
    if (pending.isBlocked) {
      return [?use, context.settingsText('הקש צירוף אחר.')].join(' ');
    }
    final table = pending.holders.isEmpty ? null : ShortcutTable.read();
    return [
      if (pending.risk == ShortcutRisk.typing)
        '${howToPressShortcut(context)}.',
      ?use,
      if (pending.risk == ShortcutRisk.editing)
        context.settingsText('הקיצור עלול להפריע לה.'),
      if (pending.fixed?.rule == FixedShortcutRule.yields)
        context.settingsText('אם תשמור, הוא יפעיל את הפעולה הזו במקומו.'),
      if (table != null)
        context.settingsText(
          '{keys} כבר מפעיל את {actions}. אם תעביר אותו לכאן, שם לא יישאר קיצור. אפשר גם להקיש צירוף אחר.',
          args: {
            'keys': isolatedShortcut(pending.combo),
            'actions': pending.holders
                .map(
                  (holder) => '"${context.settingsText(table.nameOf(holder))}"',
                )
                .join(', '),
          },
        ),
    ].join(' ');
  }
}

/// התיבה שמציגה את המקשים, במקום ובגודל של כפתור הקיצור.
class _RecorderBox extends StatelessWidget {
  const _RecorderBox({
    required this.focusNode,
    required this.text,
    required this.isShortcut,
    required this.tone,
    required this.label,
  });

  /// גובה הכפתור שהתיבה מחליפה, לפני הצפיפות.
  static const double _height = 40;

  final FocusNode focusNode;
  final String text;
  final bool isShortcut;

  /// null = מקליטים.
  final AppInfoBannerTone? tone;

  /// ההנחיה לקורא מסך.
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (tone) {
      null => theme.colorScheme.primary,
      AppInfoBannerTone.error => theme.colorScheme.error,
      _ => AppSurfaces.warning(context),
    };
    return Semantics(
      container: true,
      label: label,
      value: isShortcut ? text : null,
      child: Focus(
        focusNode: focusNode,
        child: GestureDetector(
          excludeFromSemantics: true,
          onTap: focusNode.requestFocus,
          child: ExcludeSemantics(
            child: Container(
              constraints: theme.visualDensity.effectiveConstraints(
                const BoxConstraints(minHeight: _height),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceSM,
              ),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: AppTokens.borderRadiusAll,
                border: Border.all(color: color, width: 2),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  text,
                  textDirection: isShortcut ? TextDirection.ltr : null,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: tone == null ? color : theme.colorScheme.onSurface,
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
