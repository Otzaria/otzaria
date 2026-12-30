import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/services.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/share/shared_selection.dart';
import 'package:otzaria/core/share/text_share_service.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/book_common/selection/selection_hit_test.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/selection/pen_selection_gestures.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';
import 'package:otzaria/widgets/text/selection_copy_shortcuts.dart';

/// פעולה נוספת על הבחירה, באותו תפריט במחשב ובמגע.
typedef AppSelectionAction = ({
  String label,
  IconData? icon,
  VoidCallback onPressed,
});

typedef AppSelectionActionsBuilder = List<AppSelectionAction> Function(
  BuildContext context,
  String? selectedText,
);

typedef DeferredAppSelectionActionBuilder =
    Future<AppSelectionAction?> Function(
      BuildContext context,
      String? selectedText,
    );

/// טווח בחירה שנלכד סינכרונית וניתן לבדוק את הגבלתו גם אחרי סגירת התפריט.
typedef AppSelectionProtectionGuard =
    Future<({BookProtection protection, int segmentCount})> Function();

/// אזור בחירת טקסט שמציג בלחיצה ימנית את תפריט ההקשר של אוצריא
/// (במקום תפריט ברירת המחדל של Flutter). לתוכן קריא כללי —
/// דיאלוגים, חלוניות וכותרות.
class AppSelectionArea extends StatefulWidget {
  const AppSelectionArea({
    super.key,
    required this.child,
    this.protection,
    this.additionalActionsBuilder,
    this.deferredActionBuilder,
    this.extraMenuEntries,
  });

  final Widget child;

  /// פעולות של האזור עצמו שמופיעות בתפריט ההקשר לפני "העתק" (לחיצה ימנית,
  /// לחיצה ארוכה, או Shift+F10). הפרמטר השני הוא נקודת הלחיצה הגלובלית.
  final List<AppContextMenuEntry> Function(BuildContext, Offset)?
  extraMenuEntries;

  /// הגבלת המו"ל של הטקסט שבאזור, כשהוא תוכן ספר.
  final Future<BookProtection> Function()? protection;

  /// הבחירה נלכדת בעת פתיחת התפריט; null מאפשר פעולה על הקטע כולו.
  final AppSelectionActionsBuilder? additionalActionsBuilder;

  /// פעולה שתוצג בתפריט הפתוח לאחר בירור זמינותה.
  final DeferredAppSelectionActionBuilder? deferredActionBuilder;

  @override
  State<AppSelectionArea> createState() => AppSelectionAreaState();

  static AppSelectionAreaState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<AppSelectionAreaState>();
}

class AppSelectionAreaState extends State<AppSelectionArea> {
  String? _selectedText;
  final _selectionSources = <String Function(), bool Function(Offset)>{};

  /// מקור בחירה נוסף עם בדיקת מיקום בקואורדינטות גלובליות.
  void addSelectionSource(
    String Function() source, {
    required bool Function(Offset) containsPosition,
  }) => _selectionSources[source] = containsPosition;

  void removeSelectionSource(String Function() source) =>
      _selectionSources.remove(source);

  final _protectionSources = <Future<BookProtection> Function(), Object?>{};
  final _protectionScopes = <Object, AppSelectionProtectionGuard? Function()>{};

  /// מקור בלי ספירת שורות מדויקת כפוף להגבלה על כלל הטקסט הנבחר.
  void addProtectionSource(
    Future<BookProtection> Function() source, {
    Object? scope,
  }) => _protectionSources[source] = scope;

  void removeProtectionSource(Future<BookProtection> Function() source) =>
      _protectionSources.remove(source);

  /// [capture] לוכד את הבחירה בתחומו. null משאיר את הגנת ברירת המחדל.
  void addProtectionScope(
    Object scope,
    AppSelectionProtectionGuard? Function() capture,
  ) => _protectionScopes[scope] = capture;

  void removeProtectionScope(Object scope) => _protectionScopes.remove(scope);

  bool get _isGuarded =>
      widget.protection != null ||
      _protectionSources.isNotEmpty ||
      _protectionScopes.isNotEmpty;

  AppSelectionProtectionGuard _captureProtection(String text) {
    final guards = {
      for (final entry in _protectionScopes.entries) entry.key: ?entry.value(),
    };
    final sources = [
      ?widget.protection,
      for (final entry in _protectionSources.entries)
        if (!guards.containsKey(entry.value)) entry.key,
    ];
    return () async {
      var protection = BookProtection.none;
      for (final source in sources) {
        protection = protection.strictest(await source());
      }
      var segmentCount = protection.isProtected ? countTextSegments(text) : 0;
      for (final guard in guards.values) {
        final result = await guard();
        protection = protection.strictest(result.protection);
        segmentCount = math.max(segmentCount, result.segmentCount);
      }
      return (protection: protection, segmentCount: segmentCount);
    };
  }

  bool get _hasSelection =>
      _selectedText != null && _selectedText!.trim().isNotEmpty;

  String? _textToCopyAt(Offset position) {
    for (final entry in _selectionSources.entries) {
      if (entry.value(position)) {
        final text = entry.key();
        return text.trim().isEmpty ? null : text;
      }
    }
    return _hasSelection ? _selectedText : null;
  }

  /// Ctrl+C באזור עם תוכן ספר מוגן; false משאיר את העתקת ברירת המחדל.
  bool _copyGuardedSelection() {
    final text = _selectedText;
    if (!_isGuarded || text == null || text.trim().isEmpty) return false;
    _copy(text);
    return true;
  }

  /// סרגל המגע של המערכת; כפתור ההעתקה שלו עובר דרך מגבלת ההעתקה, ואחרי
  /// הכפתורים של המערכת מתווסף "שתף" שפותח את גיליון השיתוף של המערכת.
  Widget _buildTouchToolbar(BuildContext context, SelectableRegionState state) {
    final additionalActions =
        widget.additionalActionsBuilder?.call(this.context, _selectedText) ??
        const <AppSelectionAction>[];
    final pending = widget.deferredActionBuilder?.call(
      this.context,
      _selectedText,
    );
    if (pending == null) {
      return _touchToolbar(context, state, additionalActions);
    }
    return FutureBuilder<AppSelectionAction?>(
      future: pending,
      builder: (context, snapshot) => _touchToolbar(
        context,
        state,
        [...additionalActions, ?snapshot.data],
      ),
    );
  }

  Widget _touchToolbar(
    BuildContext context,
    SelectableRegionState state,
    List<AppSelectionAction> additionalActions,
  ) {
    final shareLabel = context.settingsText('שתף');
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: [
        // "שתף" של Flutter קיים ב-Android בלבד ועוקף את מגבלת ההעתקה;
        // מוחלף ב"שתף" שלנו, שקיים גם ב-iOS ועובר דרכה.
        for (final item in state.contextMenuButtonItems.where(
          (item) => item.type != ContextMenuButtonType.share,
        ))
          if (_isGuarded && item.type == ContextMenuButtonType.copy)
            item.copyWith(
              onPressed: () {
                state.hideToolbar();
                final text = _selectedText;
                if (text != null && text.trim().isNotEmpty) _copy(text);
              },
            )
          else
            item,
        // "העתק" קיים רק כשיש בחירה; _selectedText מתעדכן בדיליי אחרי שהסרגל
        // נפתח ב-Android, ולכן לא נשען עליו כאן.
        if (state.contextMenuButtonItems.any(
              (item) => item.type == ContextMenuButtonType.copy,
            ) &&
            TextShareService.isAvailableOn(Theme.of(context).platform))
          ContextMenuButtonItem(
            label: shareLabel,
            onPressed: () {
              final anchor = state.contextMenuAnchors.primaryAnchor;
              state.hideToolbar();
              final text = _selectedText;
              if (text == null || text.trim().isEmpty) return;
              _share(
                text,
                Rect.fromCenter(center: anchor, width: 1, height: 1),
              );
            },
          ),
        for (final action in additionalActions)
          ContextMenuButtonItem(
            label: action.label,
            onPressed: () {
              state.hideToolbar();
              action.onPressed();
            },
          ),
      ],
    );
  }

  Future<void> _copy(String text, {AppSelectionProtectionGuard? guard}) async {
    final copiedMessage = context.settingsText(CommonMessages.textCopiedShort);
    final result = await (guard ?? _captureProtection(text))();
    if (!ensureCopyAllowed(result.protection, result.segmentCount)) return;
    await Clipboard.setData(
      ClipboardData(text: withoutDivineNameJoiners(text)),
    );
    UiSnack.show(copiedMessage);
  }

  Future<void> _share(String text, Rect origin) async {
    final result = await _captureProtection(text)();
    await shareSelectedText(
      text,
      protection: result.protection,
      segmentCount: result.segmentCount,
      origin: origin,
    );
  }

  /// גרירת הבחירה החוצה כפופה לאותה מגבלת העתקה כמו "העתק".
  SelectedTextDragPreparation _captureDrag(String text) {
    final guard = _captureProtection(text);
    final content = plainSelectedTextDragContent(context, text);
    return () async {
      final result = await guard();
      return ensureCopyAllowed(result.protection, result.segmentCount)
          ? content
          : null;
    };
  }

  void _handleSelectionChanged(SelectedContent? selection) {
    trackRtlSelection(selection?.plainText);
    // שינוי בחירה זמני בזמן priming (קיצורי RTL) — לא לעבד.
    if (rtlSelectionPriming) return;
    _selectedText = selection?.plainText;
  }

  AppContextMenuEntry _menuEntryForAction(AppSelectionAction action) =>
      AppContextMenuEntry(
        label: action.label,
        icon: action.icon,
        onTap: action.onPressed,
      );

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final useNativeTouchMenu =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final selectionArea = !kIsWeb && platform == TargetPlatform.windows
        ? DragPreservingSelectionArea.new
        : SelectionArea.new;
    return SelectionCutFallthrough(
      copyOverride: _copyGuardedSelection,
      child: RtlSelectionShortcuts(
        child: SelectedTextDragRegion(
          selectedText: () => _selectedText,
          captureContent: _captureDrag,
          child: selectionArea(
            contextMenuBuilder: useNativeTouchMenu
                ? _buildTouchToolbar
                : (context, _) => const SizedBox.shrink(),
            onSelectionChanged: _handleSelectionChanged,
            // עט בוחר בגרירה כמו עכבר (SelectableRegion מתייחס אליו כאל אצבע).
            child: PenSelectionGestures(
              onSelectionChanged: _handleSelectionChanged,
              child: AppContextMenuRegion(
                // פעולות כרטיס ודיווח על הערה שלמה זמינים גם ללא בחירת טקסט.
                touchLongPressBehavior:
                    platform == TargetPlatform.windows &&
                        widget.extraMenuEntries == null &&
                        widget.additionalActionsBuilder == null &&
                        widget.deferredActionBuilder == null
                    ? TouchLongPressBehavior.selectText
                    : TouchLongPressBehavior.openMenu,
                openOnLongPress: !useNativeTouchMenu,
                // לחיצה ימנית על הטקסט המסומן לא תשחרר את הבחירה (ברירת המחדל של
                // SelectableRegion ב-Windows); לחיצה מחוץ לבחירה מבטלת כרגיל.
                shouldPreserveSelectionOnSecondaryTap: (globalPosition) {
                  if (!_hasSelection) return false;
                  final root = context.findRenderObject();
                  if (root == null) return true;
                  return clickIsOnSelectionWithinArea(
                        root: root,
                        globalPosition: globalPosition,
                        selectedText: _selectedText!,
                      ) ??
                      true;
                },
                menuBuilder: (menuContext, position) {
                  final text = _textToCopyAt(position);
                  final pending = widget.deferredActionBuilder?.call(
                    context,
                    text,
                  );
                  final extras =
                      widget.extraMenuEntries?.call(menuContext, position) ??
                      const <AppContextMenuEntry>[];
                  final guard = text == null ? null : _captureProtection(text);
                  final copyEntry = AppContextMenuEntry(
                    label: context.settingsText('העתק'),
                    icon: FluentIcons.copy_24_regular,
                    enabled: text != null,
                    onTap: () => _copy(text!, guard: guard),
                  );
                  // פעולות האזור הן העיקר; "העתק" של בחירה רק כשיש מה להעתיק.
                  return [
                    ...extras,
                    if (extras.isEmpty || text != null) ...[
                      if (extras.isNotEmpty)
                        const AppContextMenuEntry.divider(),
                      copyEntry,
                    ],
                    for (final action
                        in widget.additionalActionsBuilder?.call(
                              context,
                              text,
                            ) ??
                            const <AppSelectionAction>[])
                      _menuEntryForAction(action),
                    if (pending != null)
                      AppContextMenuEntry(
                        label: null,
                        enabled: false,
                        deferredEntry: pending.then(
                          (action) => action == null
                              ? null
                              : _menuEntryForAction(action),
                        ),
                      ),
                  ];
                },
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
