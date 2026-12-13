import 'dart:async';
import 'dart:convert';

import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart' show Delta;
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_link_detection.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_link_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_styles.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/feedback/app_scrollbar.dart';
import 'package:otzaria/widgets/layout/panel_scrollable_content.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

// LEFT/RIGHT swapped (flutter_quill doesn't flip them for RTL). UP/DOWN use
// Quill's adjacentLineAction: Windows input can't find lines across blocks.
// Word jumps use Option on macOS/iOS and Ctrl elsewhere, like the book text
// (RtlSelectionShortcuts): Ctrl+arrow belongs to the system on macOS.
Map<ShortcutActivator, Intent> personalNoteArrowShortcuts([
  TargetPlatform? platform,
]) {
  final alt = usesAltForWordNavigation(platform);
  SingleActivator word(LogicalKeyboardKey key, {bool shift = false}) =>
      SingleActivator(key, alt: alt, control: !alt, shift: shift);
  return <ShortcutActivator, Intent>{
    // Horizontal navigation (RTL-swapped)
    const SingleActivator(
      LogicalKeyboardKey.arrowRight,
    ): const ExtendSelectionByCharacterIntent(
      forward: false,
      collapseSelection: true,
    ),
    const SingleActivator(
      LogicalKeyboardKey.arrowLeft,
    ): const ExtendSelectionByCharacterIntent(
      forward: true,
      collapseSelection: true,
    ),
    const SingleActivator(
      LogicalKeyboardKey.arrowRight,
      shift: true,
    ): const ExtendSelectionByCharacterIntent(
      forward: false,
      collapseSelection: false,
    ),
    const SingleActivator(
      LogicalKeyboardKey.arrowLeft,
      shift: true,
    ): const ExtendSelectionByCharacterIntent(
      forward: true,
      collapseSelection: false,
    ),
    word(
      LogicalKeyboardKey.arrowRight,
    ): const ExtendSelectionToNextWordBoundaryIntent(
      forward: false,
      collapseSelection: true,
    ),
    word(
      LogicalKeyboardKey.arrowLeft,
    ): const ExtendSelectionToNextWordBoundaryIntent(
      forward: true,
      collapseSelection: true,
    ),
    word(
      LogicalKeyboardKey.arrowRight,
      shift: true,
    ): const ExtendSelectionToNextWordBoundaryIntent(
      forward: false,
      collapseSelection: false,
    ),
    word(
      LogicalKeyboardKey.arrowLeft,
      shift: true,
    ): const ExtendSelectionToNextWordBoundaryIntent(
      forward: true,
      collapseSelection: false,
    ),
    // Vertical navigation (routed through Quill's adjacentLineAction)
    const SingleActivator(
      LogicalKeyboardKey.arrowUp,
    ): const ExtendSelectionVerticallyToAdjacentLineIntent(
      forward: false,
      collapseSelection: true,
    ),
    const SingleActivator(
      LogicalKeyboardKey.arrowDown,
    ): const ExtendSelectionVerticallyToAdjacentLineIntent(
      forward: true,
      collapseSelection: true,
    ),
    const SingleActivator(
      LogicalKeyboardKey.arrowUp,
      shift: true,
    ): const ExtendSelectionVerticallyToAdjacentLineIntent(
      forward: false,
      collapseSelection: false,
    ),
    const SingleActivator(
      LogicalKeyboardKey.arrowDown,
      shift: true,
    ): const ExtendSelectionVerticallyToAdjacentLineIntent(
      forward: true,
      collapseSelection: false,
    ),
  };
}

class PersonalNoteEditorResult {
  final String content;
  final String contentPlain;
  final PersonalNoteContentFormat contentFormat;
  final List<String> tags;

  const PersonalNoteEditorResult({
    required this.content,
    required this.contentPlain,
    required this.contentFormat,
    this.tags = const [],
  });
}

/// ההשלמה מציינת שהכתיבה הצליחה; כשל משאיר את העורך פתוח עם הטיוטה.
typedef PersonalNoteSaveCallback = FutureOr<void> Function(
  PersonalNoteEditorResult result,
);

/// בעל בקר Quill והמסמך שלו; יוצר העורך משחרר אותם ב-[dispose].
class PersonalNoteEditorController {
  final quill.QuillController quillController;
  final ValueNotifier<List<String>> tags;
  final TextEditingController tagInputController = TextEditingController();
  final FocusNode tagFocusNode = FocusNode(debugLabel: 'PersonalNoteTag');
  final PersonalNoteEditorResult _initialResult;
  final String _initialDeltaJson;

  PersonalNoteEditorController({
    required this.quillController,
    required String initialContent,
    required PersonalNoteContentFormat initialFormat,
    String? initialContentPlain,
    List<String> initialTags = const [],
  }) : tags = ValueNotifier(normalizePersonalNoteTags(initialTags)),
       _initialResult = PersonalNoteEditorResult(
         content: initialContent,
         contentPlain:
             initialContentPlain ??
             (initialFormat == PersonalNoteContentFormat.plain
                 ? initialContent
                 : quillController.document.toPlainText().trimRight()),
         contentFormat: initialFormat,
       ),
       _initialDeltaJson = jsonEncode(
         quillController.document.toDelta().toJson(),
       );

  PersonalNoteEditorResult buildResult() {
    final deltaJson = jsonEncode(quillController.document.toDelta().toJson());
    // Opening a plain note (or an older Delta representation) is not an edit.
    // Undo to the original document must restore the stored representation.
    final unchanged = deltaJson == _initialDeltaJson;
    return PersonalNoteEditorResult(
      content: unchanged ? _initialResult.content : deltaJson,
      contentPlain: unchanged
          ? _initialResult.contentPlain
          : quillController.document.toPlainText().trimRight(),
      contentFormat: unchanged
          ? _initialResult.contentFormat
          : PersonalNoteContentFormat.quillDelta,
      // שמירה/טיוטה כוללות גם תגית שהוקלדה בלי לחיצה על הוספה.
      tags: normalizePersonalNoteTags([...tags.value, tagInputController.text]),
    );
  }

  void addTag() {
    final next = normalizePersonalNoteTags([
      ...tags.value,
      tagInputController.text,
    ]);
    if (!listEquals(next, tags.value)) tags.value = next;
    tagInputController.clear();
  }

  void removeTag(String tag) {
    tags.value = List.unmodifiable(
      tags.value.where(
        (value) => personalNoteTagKey(value) != personalNoteTagKey(tag),
      ),
    );
  }

  void dispose() {
    quillController.dispose();
    tags.dispose();
    tagInputController.dispose();
    tagFocusNode.dispose();
  }
}

class PersonalNoteEditorBody extends StatefulWidget {
  final PersonalNoteEditorController controller;
  final GlobalKey<quill.EditorState>? editorKey;
  final FocusNode focusNode;
  final ScrollController scrollController;
  final bool autofocus;
  final String? referenceText;
  final String? hintText;
  final List<PersonalNote> linkableNotes;
  final String? bookId;
  final VoidCallback? onSaveShortcut;
  final VoidCallback? onCancelShortcut;

  /// בדיאלוג: Escape בשדה סוגר את הדיאלוג, כמו מחוץ לשדה.
  final bool escapeDismisses;

  /// בדיאלוג: מתכווץ עד לגובה שימושי וגולל כשאין מקום. בפאנל, שגולל בעצמו — כבוי.
  final bool fitToAvailableHeight;

  const PersonalNoteEditorBody({
    super.key,
    required this.controller,
    this.editorKey,
    required this.focusNode,
    required this.scrollController,
    required this.autofocus,
    required this.linkableNotes,
    this.referenceText,
    this.hintText,
    this.bookId,
    this.onSaveShortcut,
    this.onCancelShortcut,
    this.escapeDismisses = false,
    this.fitToAvailableHeight = false,
  });

  @override
  State<PersonalNoteEditorBody> createState() => _PersonalNoteEditorBodyState();
}

class _PersonalNoteEditorBodyState extends State<PersonalNoteEditorBody>
    with WidgetsBindingObserver {
  static const _minimumFittedHeight = 160.0;
  final _editMenuKey = GlobalKey<AppContextMenuRegionState>();
  PointerDeviceKind? _lastPointerKind;
  bool _tagsVisible = false;

  // עוטף את אזור הכתיבה כדי לגלול אותו לתוך התצוגה כשהוא יורד מתחת לחלון.
  final GlobalKey _editorAreaKey = GlobalKey();
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_handleFocusChange);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() => _handleFocusChange();

  @override
  void didUpdateWidget(covariant PersonalNoteEditorBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_handleFocusChange);
      widget.focusNode.addListener(_handleFocusChange);
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.focusNode.removeListener(_handleFocusChange);
    super.dispose();
  }

  /// Quill בולע Escape (הסתרת סרגל הבחירה); בדיאלוג הוא מגיע לסגירה (DD-08).
  KeyEventResult? _dismissOnEscape(KeyEvent event, quill.Node? node) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return null;
    }
    Actions.maybeInvoke(context, const DismissIntent());
    return KeyEventResult.handled;
  }

  void _handleFocusChange() {
    if (!widget.focusNode.hasFocus) return;
    // הפוקוס קודם לסוף אנימציית פתיחת הכרטיס והגלילה: גלילה ב-post-frame,
    // ושוב אחרי שהאנימציה (~200ms) מתייצבת, כדי לתפוס את המיקום הסופי.
    _scrollEditorIntoView();
    _settleTimer?.cancel();
    _settleTimer = Timer(
      const Duration(milliseconds: 250),
      _scrollEditorIntoView,
    );
  }

  void _toggleTags() {
    setState(() => _tagsVisible = !_tagsVisible);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      (_tagsVisible ? widget.controller.tagFocusNode : widget.focusNode)
          .requestFocus();
    });
  }

  void _scrollEditorIntoView() {
    if (!mounted || !widget.focusNode.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.focusNode.hasFocus) return;
      final ctx = _editorAreaKey.currentContext;
      if (ctx == null) return;
      // keepVisibleAtEnd גולל רק כשתחתית אזור הכתיבה מוסתרת; רק הרשימה העוטפת,
      // לא ה-PageView של כרטיסייה מוסתרת.
      Scrollable.maybeOf(ctx)?.position.ensureVisible(
        ctx.findRenderObject()!,
        duration: AppMotion.duration(ctx, AppTokens.animPanelOpacity),
        curve: Curves.easeInOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  KeyEventResult? _handleEmptyLineBackspace(KeyEvent event, quill.Node? node) {
    final controller = widget.controller.quillController;
    if (controller.readOnly ||
        !controller.selection.isCollapsed ||
        node is! quill.Line ||
        node.length != 1) {
      return null;
    }
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.windows &&
        const SingleActivator(
          LogicalKeyboardKey.backspace,
          alt: true,
        ).accepts(event, HardwareKeyboard.instance)) {
      // מחיקה עד תחילת שורה ריקה היא טווח ריק. Quill מנסה לקרוא תיבת
      // טקסט שאינה קיימת; בתחילת המסמך נשמר ניקוי עיצוב הבלוק שלו.
      if (controller.selection.start == 0) {
        final style = controller.document.collectStyle(0, 0);
        final blockAttributes = controller
            .getSelectionStyle()
            .values
            .where((attribute) => attribute.scope == quill.AttributeScope.block)
            .toList();
        for (final attribute in blockAttributes) {
          controller.formatSelection(quill.Attribute.clone(attribute, null));
          style.attributes.remove(attribute.key);
        }
        controller.forceToggledStyle(style);
      }
      return KeyEventResult.handled;
    }
    if (!const SingleActivator(
      LogicalKeyboardKey.backspace,
    ).accepts(event, HardwareKeyboard.instance)) {
      return null;
    }
    final attributes = node.toDelta().last.attributes;
    if (attributes?[quill.Attribute.list.key] == null) return null;
    final indent = attributes?[quill.Attribute.indent.key] as int? ?? 0;
    if (indent > 0) {
      controller.indentSelection(false);
    } else {
      controller.formatSelection(
        quill.Attribute.clone(quill.Attribute.list, null),
      );
    }
    return KeyEventResult.handled;
  }

  /// Quill מבקש תפריט גם בסיום גרירה בעכבר, ושם לא מציגים כלום; לחיצה ימנית
  /// פותחת את התפריט מהאזור.
  Widget _touchContextMenu(
    BuildContext context,
    quill.QuillRawEditorState editorState,
  ) {
    if (_lastPointerKind
        case PointerDeviceKind.touch ||
            PointerDeviceKind.stylus ||
            PointerDeviceKind.invertedStylus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        editorState.hideToolbar(false);
        _editMenuKey.currentState?.openMenuAt(
          editorState.contextMenuAnchors.primaryAnchor,
          kind: _lastPointerKind,
        );
      });
    }
    return const SizedBox.shrink();
  }

  List<AppContextMenuEntry> _buildEditMenu() {
    final controller = widget.controller.quillController;
    final hasSelection = !controller.selection.isCollapsed;
    final hasText = controller.document.length > 1;
    return [
      AppContextMenuEntry(
        label: 'גזור',
        icon: FluentIcons.cut_24_regular,
        enabled: hasSelection,
        // ignore: experimental_member_use
        onTap: () => controller.clipboardSelection(false),
      ),
      AppContextMenuEntry(
        label: 'העתק',
        icon: FluentIcons.copy_24_regular,
        enabled: hasSelection,
        // ignore: experimental_member_use
        onTap: () => controller.clipboardSelection(true),
      ),
      AppContextMenuEntry(
        label: 'הדבק',
        icon: FluentIcons.clipboard_paste_24_regular,
        // ignore: experimental_member_use
        onTap: controller.clipboardPaste,
      ),
      AppContextMenuEntry(
        label: 'בחר הכל',
        icon: FluentIcons.select_all_on_24_regular,
        enabled: hasText,
        onTap: () => controller.updateSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: controller.document.length - 1,
          ),
          quill.ChangeSource.local,
        ),
      ),
    ];
  }

  Future<void> _insertLink() async {
    final result = await showDialogUntilTornDown<PersonalNoteLinkTarget>(
      context: context,
      builder: (context) => PersonalNoteLinkDialog(
        bookId: widget.bookId,
        notes: widget.linkableNotes,
      ),
    );
    if (!mounted || result == null) return;

    final controller = widget.controller.quillController;
    final selection = controller.selection;

    if (!selection.isCollapsed) {
      controller.formatSelection(quill.LinkAttribute(result.url));
      return;
    }

    final insertText = result.label.isNotEmpty ? result.label : result.url;
    final index = selection.baseOffset;
    final lengthBefore = controller.document.length;
    controller.replaceText(
      index,
      0,
      insertText,
      TextSelection.collapsed(offset: index + insertText.length),
    );
    // ההכנסה נדחתה בתקרת האורך; אין טקסט חדש לעצב.
    if (controller.document.length == lengthBefore) return;
    controller.formatText(
      index,
      insertText.length,
      quill.LinkAttribute(result.url),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final referenceBackground = colorScheme.surfaceContainerHighest.withValues(
      alpha: 0.5,
    );
    final editorOutline = colorScheme.outline.withValues(alpha: 0.6);
    Widget body(double availableHeight) => _buildBody(
      context,
      availableHeight: availableHeight,
      referenceBackground: referenceBackground,
      editorOutline: editorOutline,
    );
    return widget.fitToAvailableHeight
        ? LayoutBuilder(
            builder: (context, constraints) => body(constraints.maxHeight),
          )
        : body(double.infinity);
  }

  Widget _buildBody(
    BuildContext context, {
    required double availableHeight,
    required Color referenceBackground,
    required Color editorOutline,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final referenceStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w500,
      color: colorScheme.onSurfaceVariant,
    );
    // טקסט ההקשר מוגבל לשתי שורות ושלוש נקודות, כדי שטקסט נבחר ארוך לא
    // ידחוף את אזור הכתיבה מטה ומחוץ למסך.
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.referenceText != null &&
            widget.referenceText!.trim().isNotEmpty)
          _flexibleIfFitting(
            flex: 1,
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: referenceBackground,
                borderRadius: AppTokens.borderRadiusAll,
              ),
              // הטקסט המלא בריחוף.
              child: Tooltip(
                message: widget.referenceText!,
                waitDuration: const Duration(milliseconds: 500),
                child: SizedBox(
                  width: double.infinity,
                  child: Text(
                    widget.referenceText!,
                    style: referenceStyle,
                    textAlign: TextAlign.start,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
        // אזור הכתיבה במילוי של שדה בדיאלוג (כמו filledOnDialog), וסרגל הכלים
        // כהה ממנו. המסגרת מצוירת מעל, כדי ששני המילויים לא יכסו אותה.
        // בחלון נמוך טקסט ההקשר מקבל עד רבע מהמקום, ואזור הכתיבה את השאר.
        _flexibleIfFitting(
          flex: 3,
          Container(
            key: _editorAreaKey,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppSurfaces.card(context),
              borderRadius: AppTokens.borderRadiusAll,
            ),
            foregroundDecoration: BoxDecoration(
              border: Border.all(
                color: editorOutline,
                width: 1.2,
              ),
              borderRadius: AppTokens.borderRadiusAll,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ColoredBox(
                  color: colorScheme.surfaceContainerHighest,
                  child: _PersonalNoteToolbar(
                    controller: widget.controller.quillController,
                    editorFocusNode: widget.focusNode,
                    onInsertLink: _insertLink,
                    onToggleTags: _toggleTags,
                    tagsVisible: _tagsVisible,
                  ),
                ),
                const Divider(height: 1),
                _flexibleIfFitting(
                  SizedBox(
                    // בדיאלוג מתכווץ לפי הגוף; בפאנל לפי הגובה שמעל המקלדת.
                    height: widget.fitToAvailableHeight
                        ? availableHeight.clamp(0.0, 220.0)
                        : () {
                            final media = MediaQuery.of(context);
                            final available =
                                media.size.height - media.viewInsets.bottom;
                            return (available * 0.35).clamp(120.0, 220.0);
                          }(),
                    // תופס גרירה אנכית לפני ה-ListView של הפאנל, שאחרת גובר
                    // על גרירת הסימון של Quill; הגלגלת (PointerSignal) עדיין גוללת.
                    child: RawGestureDetector(
                      behavior: HitTestBehavior.translucent,
                      gestures: <Type, GestureRecognizerFactory>{
                        VerticalDragGestureRecognizer:
                            GestureRecognizerFactoryWithHandlers<
                              VerticalDragGestureRecognizer
                            >(
                              () => VerticalDragGestureRecognizer(
                                supportedDevices: const <PointerDeviceKind>{
                                  PointerDeviceKind.mouse,
                                },
                              ),
                              (instance) {},
                            ),
                      },
                      child: CallbackShortcuts(
                        bindings: {
                          if (widget.onSaveShortcut != null) ...{
                            // Ctrl+Enter (במק Cmd+Enter) — קיצור השמירה המומלץ.
                            ShortcutHelper.activatorFromShortcut('ctrl+enter')!:
                                widget.onSaveShortcut!,
                            // Alt+Enter — לתאימות לאחור.
                            const SingleActivator(
                              LogicalKeyboardKey.enter,
                              alt: true,
                            ): widget.onSaveShortcut!,
                          },
                        },
                        child: AppContextMenuRegion(
                          key: _editMenuKey,
                          // לחיצה ארוכה של Quill גוברת על זו של האזור; במגע התפריט
                          // נפתח מ-contextMenuBuilder.
                          openOnLongPress: false,
                          menuBuilder: (_, _) => _buildEditMenu(),
                          child: Listener(
                            onPointerDown: (event) =>
                                _lastPointerKind = event.kind,
                            // Quill לא מבקש פוקוס בגרירת בחירה בעכבר, ובלעדיו
                            // מחיקה והעתקה של הבחירה לא מגיעות לעורך.
                            onPointerUp: (event) {
                              if (event.kind == PointerDeviceKind.mouse &&
                                  !widget.focusNode.hasFocus) {
                                widget.focusNode.requestFocus();
                              }
                            },
                            // פס גלילה דק בצד ימין כשההערה ארוכה מהאזור.
                            child: AppScrollbar(
                              controller: widget.scrollController,
                              thumbVisibility: true,
                              contentInset: AppTokens.spaceSMD,
                              child: quill.QuillEditor(
                                controller: widget.controller.quillController,
                                focusNode: widget.focusNode,
                                scrollController: widget.scrollController,
                                config: quill.QuillEditorConfig(
                                  editorKey: widget.editorKey,
                                  // כמו שאר שדות הטקסט באפליקציה; ברירת המחדל של Quill היא 2.
                                  cursorWidth: 1,
                                  customStyles: personalNoteStyles(context),
                                  textSpanBuilder: personalNoteSpanBuilder(
                                    AppSurfaces.card(context),
                                  ),
                                  autoFocus: widget.autofocus,
                                  customLinkPrefixes: personalNoteLinkPrefixes,
                                  expands: false,
                                  padding: const EdgeInsets.all(
                                    AppTokens.spaceSMD,
                                  ),
                                  placeholder:
                                      widget.hintText ??
                                      'כתוב כאן... (${ShortcutHelper.formatShortcutForDisplay('ctrl+enter')} לשמירה)',
                                  customShortcuts:
                                      widget.onCancelShortcut == null
                                      ? personalNoteArrowShortcuts()
                                      : {
                                          ...personalNoteArrowShortcuts(),
                                          // Quill דורס התאמת SingleActivator בקיצור המובנה.
                                          // LogicalKeySet משמר את קדימות קיצור הסגירה.
                                          LogicalKeySet(
                                            LogicalKeyboardKey.escape,
                                          ): VoidCallbackIntent(
                                            widget.onCancelShortcut!,
                                          ),
                                        },
                                  // ignore: experimental_member_use
                                  onKeyPressed: (event, node) =>
                                      (widget.escapeDismisses
                                          ? _dismissOnEscape(event, node)
                                          : null) ??
                                      _handleEmptyLineBackspace(event, node),
                                  contextMenuBuilder: _touchContextMenu,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    // התגיות גוללות לפני העורך, ואינן חולקות איתו את גובה המינימום.
    // כך מקלדת פתוחה עדיין משאירה שורת כתיבה גלויה, גם עם תגיות רבות.
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_tagsVisible)
          CallbackShortcuts(
            bindings: {
              if (widget.onSaveShortcut != null) ...{
                ShortcutHelper.activatorFromShortcut('ctrl+enter')!:
                    widget.onSaveShortcut!,
                const SingleActivator(LogicalKeyboardKey.enter, alt: true):
                    widget.onSaveShortcut!,
              },
              if (widget.onCancelShortcut != null)
                const SingleActivator(LogicalKeyboardKey.escape):
                    widget.onCancelShortcut!,
            },
            child: _PersonalNoteTagsEditor(controller: widget.controller),
          ),
        if (_tagsVisible) const SizedBox(height: AppTokens.spaceSM),
        if (widget.fitToAvailableHeight)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: availableHeight.clamp(
                MediaQuery.textScalerOf(context).scale(_minimumFittedHeight),
                double.infinity,
              ),
            ),
            child: body,
          ),
        if (!widget.fitToAvailableHeight) body,
      ],
    );
    if (!widget.fitToAvailableHeight) return content;
    return PanelScrollableContent(
      padding: EdgeInsets.zero,
      thumbVisibility: true,
      child: content,
    );
  }

  /// Flexible (loose) רק בדיאלוג: הילד שומר על גובהו כשיש מקום ומתכווץ
  /// בחלון נמוך. בפאנל אין גבול גובה, ושם Flexible היה שובר את הפריסה.
  Widget _flexibleIfFitting(Widget child, {int flex = 1}) =>
      widget.fitToAvailableHeight ? Flexible(flex: flex, child: child) : child;
}

// בלי ביטול הדבקת Rich-Text, ה-HTML שהעתקת אוצריא שמה בלוח גורר את עיצוב
// הספר לתוך ההערה ולטקסט שיוקלד אחריו.
// ignore: experimental_member_use
const _noteClipboardConfig = quill.QuillClipboardConfig(
  // ignore: experimental_member_use
  enableExternalRichPaste: false,
);
const _noteControllerConfig = quill.QuillControllerConfig(
  // ignore: experimental_member_use
  clipboardConfig: _noteClipboardConfig,
);

class _PersonalNoteQuillController extends quill.QuillController {
  _PersonalNoteQuillController(quill.Document document)
    : super(
        document: document,
        selection: const TextSelection.collapsed(offset: 0),
        config: _noteControllerConfig,
      ) {
    // קריאת הלוח יכולה להסתיים אחרי סגירת העורך והמסמך שלו.
    onReplaceText = (_, len, data) => !_disposed && _allowsLength(len, data);
  }

  bool _disposed = false;

  bool _allowsLength(int len, Object? data) {
    final inserted = switch (data) {
      String text => text.length,
      Delta delta =>
        delta.operations
            .where((op) => op.isInsert)
            .fold(0, (sum, op) => sum + (op.length ?? 0)),
      _ => 1,
    };
    // הערה קיימת שכבר חורגת נפתחת ונערכת; רק גדילה נחסמת.
    if (inserted <= len ||
        document.length - 1 - len + inserted <= personalNoteMaxLength) {
      return true;
    }
    UiSnack.showError(NotesMessages.noteTooLong(personalNoteMaxLength));
    // מחזיר את שדה הקלט של מערכת ההפעלה לטקסט שלא השתנה.
    notifyListeners();
    return false;
  }

  @override
  Future<bool> clipboardPaste({VoidCallback? updateEditor}) async {
    if (_disposed) return false;
    // ignore: experimental_member_use
    final handled = await super.clipboardPaste(
      updateEditor: () {
        if (!_disposed) updateEditor?.call();
      },
    );
    return !_disposed && handled;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

PersonalNoteEditorController buildPersonalNoteEditorController({
  required String initialContent,
  required PersonalNoteContentFormat initialFormat,
  String? initialContentPlain,
  List<String> initialTags = const [],
}) {
  if (initialFormat == PersonalNoteContentFormat.quillDelta &&
      initialContent.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(initialContent) as List<dynamic>;
      final document = quill.Document.fromJson(decoded);
      return PersonalNoteEditorController(
        quillController: _PersonalNoteQuillController(document),
        initialContent: initialContent,
        initialFormat: initialFormat,
        initialContentPlain: initialContentPlain,
        initialTags: initialTags,
      );
    } catch (_) {}
  }

  // Loading the initial plain note must not create an undoable edit.
  // Document.insert records a change, so the first Ctrl+Z could otherwise
  // erase the original note instead of undoing the user's first action.
  final document = quill.Document.fromJson([
    {'insert': initialContent.trimRight().isEmpty ? '\n' : '$initialContent\n'},
  ]);
  return PersonalNoteEditorController(
    quillController: _PersonalNoteQuillController(document),
    initialContent: initialContent,
    initialFormat: initialFormat,
    initialContentPlain: initialContentPlain,
    initialTags: initialTags,
  );
}

class _PersonalNoteTagsEditor extends StatelessWidget {
  final PersonalNoteEditorController controller;

  const _PersonalNoteTagsEditor({required this.controller});

  void _addTag() {
    controller.addTag();
    controller.tagFocusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<String>>(
    valueListenable: controller.tags,
    builder: (context, tags, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: RtlTextField(
                key: const ValueKey('personal-note-new-tag'),
                controller: controller.tagInputController,
                focusNode: controller.tagFocusNode,
                decoration: InputDecoration(
                  labelText: context.settingsText('תגית חדשה'),
                  prefixIcon: const Icon(FluentIcons.tag_24_regular),
                ),
                onSubmitted: (_) => _addTag(),
              ),
            ),
            const SizedBox(width: AppTokens.spaceXS),
            AppIconButton(
              key: const ValueKey('personal-note-add-tag'),
              icon: const Icon(FluentIcons.add_24_regular),
              tooltip: context.settingsText('הוסף תגית'),
              onPressed: _addTag,
            ),
          ],
        ),
        if (tags.isNotEmpty) ...[
          const SizedBox(height: AppTokens.spaceXS),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.textScalerOf(context).scale(112),
            ),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: AppTokens.spaceXS,
                runSpacing: AppTokens.spaceXS,
                children: [
                  for (final tag in tags)
                    InputChip(
                      label: Text(
                        tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      tooltip: tag,
                      deleteButtonTooltipMessage: context.settingsText(
                        'הסר תגית',
                      ),
                      onDeleted: () => controller.removeTag(tag),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

class _PersonalNoteToolbar extends StatelessWidget {
  final quill.QuillController controller;
  final FocusNode editorFocusNode;
  final VoidCallback onInsertLink;
  final VoidCallback onToggleTags;
  final bool tagsVisible;

  const _PersonalNoteToolbar({
    required this.controller,
    required this.editorFocusNode,
    required this.onInsertLink,
    required this.onToggleTags,
    required this.tagsVisible,
  });

  static const double _minFontSize = 12;
  static const double _maxFontSize = 32;
  static const double _defaultFontSize = 16;
  static const double _fontSizeStep = 2;

  void _toggleAttribute(quill.Attribute attribute) {
    final selectedAttributes = controller.getSelectionStyle().attributes;
    final isActive = _isAttributeActive(attribute, selectedAttributes);
    controller
      ..skipRequestKeyboard = !attribute.isInline
      ..formatSelection(
        isActive ? quill.Attribute.clone(attribute, null) : attribute,
      );
    // הכפתור גוזל את הפוקוס, ו-Quill בדסקטופ אינו מחזיר אותו; בלעדיו הסמן
    // נעלם וטקסט שיוקלד לא יקבל את ה-toggledStyle.
    editorFocusNode.requestFocus();
  }

  double _currentFontSize() {
    final value = controller
        .getSelectionStyle()
        .attributes[quill.Attribute.size.key]
        ?.value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? _defaultFontSize;
    return _defaultFontSize;
  }

  void _adjustFontSize(double delta) {
    final newSize = (_currentFontSize() + delta).clamp(
      _minFontSize,
      _maxFontSize,
    );
    controller.formatSelection(
      quill.Attribute.fromKeyValue(quill.Attribute.size.key, newSize),
    );
    editorFocusNode.requestFocus();
  }

  bool _isAttributeActive(
    quill.Attribute attribute,
    Map<String, quill.Attribute> selectedAttributes,
  ) {
    if (attribute.key == quill.Attribute.list.key ||
        attribute.key == quill.Attribute.header.key ||
        attribute.key == quill.Attribute.script.key ||
        attribute.key == quill.Attribute.align.key ||
        attribute.key == quill.Attribute.background.key) {
      final selectedAttribute = selectedAttributes[attribute.key];
      return selectedAttribute?.value == attribute.value;
    }

    return selectedAttributes.containsKey(attribute.key);
  }

  @override
  Widget build(BuildContext context) {
    final compact = AppDensity.of(context).isCompact;
    // נבנה מחדש בכל שינוי בחירה, כדי שכפתורי העיצוב יראו מה פעיל בה.
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final selected = controller.getSelectionStyle().attributes;
        ActionButtonData tool({
          required ToolbarActionId id,
          required String tooltip,
          required IconData icon,
          quill.Attribute? attribute,
          VoidCallback? onPressed,
          bool isSelected = false,
        }) {
          final action =
              onPressed ??
              (attribute == null ? null : () => _toggleAttribute(attribute));
          return ActionButtonData(
            widget: BarButton.icon(
              tooltip: tooltip,
              icon: icon,
              iconSize: AppTokens.iconSM,
              compact: compact,
              selected:
                  isSelected ||
                  (attribute != null &&
                      _isAttributeActive(attribute, selected)),
              onPressed: action,
            ),
            icon: icon,
            tooltip: tooltip,
            onPressed: action,
            toolbarWidth: BarButton.toolbarWidth(compact),
            actionId: id,
          );
        }

        // שורה אחת תמיד (q12 Q6): מה שלא נכנס עובר ל"עוד פעולות", מהנדיר
        // לנפוץ לפי toolbarOverflowOrder.
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: ResponsiveActionBar(
            alwaysInMenu: const [],
            actions: [
              tool(
                id: ToolbarActionId.noteBold,
                tooltip: 'מודגש',
                icon: FluentIcons.text_bold_24_regular,
                attribute: quill.Attribute.bold,
              ),
              tool(
                id: ToolbarActionId.noteItalic,
                tooltip: 'נטוי',
                icon: FluentIcons.text_italic_24_regular,
                attribute: quill.Attribute.italic,
              ),
              tool(
                id: ToolbarActionId.noteUnderline,
                tooltip: 'קו תחתי',
                icon: FluentIcons.text_underline_24_regular,
                attribute: quill.Attribute.underline,
              ),
              tool(
                id: ToolbarActionId.noteStrikethrough,
                tooltip: 'קו חוצה',
                icon: FluentIcons.text_strikethrough_24_regular,
                attribute: quill.Attribute.strikeThrough,
              ),
              tool(
                id: ToolbarActionId.noteHighlight,
                tooltip: 'הדגשה',
                icon: FluentIcons.circle_highlight_24_regular,
                attribute: const quill.BackgroundAttribute(
                  personalNoteHighlightBackground,
                ),
              ),
              tool(
                id: ToolbarActionId.noteFontIncrease,
                tooltip: 'הגדל כתב',
                icon: FluentIcons.font_increase_24_regular,
                onPressed: () => _adjustFontSize(_fontSizeStep),
              ),
              tool(
                id: ToolbarActionId.noteFontDecrease,
                tooltip: 'הקטן כתב',
                icon: FluentIcons.font_decrease_24_regular,
                onPressed: () => _adjustFontSize(-_fontSizeStep),
              ),
              tool(
                id: ToolbarActionId.noteHeader,
                tooltip: 'כותרת',
                icon: FluentIcons.text_header_2_24_regular,
                attribute: quill.Attribute.h2,
              ),
              tool(
                id: ToolbarActionId.noteBulletList,
                tooltip: 'רשימה',
                icon: OtzariaIcons.text_bullet_list_24_regular,
                attribute: quill.Attribute.ul,
              ),
              tool(
                id: ToolbarActionId.noteNumberList,
                tooltip: 'רשימה ממוספרת',
                icon: OtzariaIcons.text_number_list_24_regular,
                attribute: quill.Attribute.ol,
              ),
              tool(
                id: ToolbarActionId.noteQuote,
                tooltip: 'ציטוט',
                icon: FluentIcons.text_quote_24_regular,
                attribute: quill.Attribute.blockQuote,
              ),
              tool(
                id: ToolbarActionId.noteLink,
                tooltip: 'הוסף קישור',
                icon: OtzariaIcons.link_24_regular,
                onPressed: onInsertLink,
              ),
              tool(
                id: ToolbarActionId.noteTags,
                tooltip: context.settingsText('תגיות'),
                icon: FluentIcons.tag_24_regular,
                onPressed: onToggleTags,
                isSelected: tagsVisible,
              ),
            ],
          ),
        );
      },
    );
  }
}
