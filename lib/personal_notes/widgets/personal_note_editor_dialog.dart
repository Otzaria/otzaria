import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/models/personal_note_edit.dart'
    show NoteSaveCancelled;
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/widgets/note_draft_decision_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';

/// רמזי כפתורי המעבר בין העורך הצף לעורך שבחלונית ההערות (#7662).
const personalNoteMoveToSidePanelTooltip = 'העבר לחלונית ההערות';
const personalNoteMoveToDialogTooltip = 'העבר לחלון צף';

/// מקבל עריכה שהועברה מהדיאלוג. false: היעד אינו מקבל אותה (למשל החלונית
/// עברה לספר או לקטגוריה אחרים), והעריכה נשארת בדיאלוג.
typedef PersonalNoteMoveCallback = Future<bool> Function(
  PersonalNoteEditorResult,
);

class PersonalNoteEditorDialog extends StatefulWidget {
  final String initialContent;
  final String? initialContentPlain;
  final PersonalNoteContentFormat initialContentFormat;
  final List<String> initialTags;
  final String title;
  final String? referenceText;
  final IconData? icon;
  final String? bookId;
  final int? categoryId;
  final List<PersonalNote> linkableNotes;
  final int? draftLineNumber;
  final String? draftNoteId;
  final PdfNoteAnchor? pdfAnchor;
  final Future<void> Function(PersonalNoteEditorResult)? onSave;

  /// מצב "נקי" להשוואה בסגירה, כשהדיאלוג נפתח עם עריכה שלא נשמרה (למשל
  /// הערה קיימת שהועברה מחלונית ההערות). null = התוכן ההתחלתי.
  final PersonalNoteEditorResult? savedResult;

  /// כשקיים: כפתור שמעביר את העריכה הנוכחית לעורך שבחלונית ההערות (#7662).
  /// הדיאלוג נסגר בלי שאלה רק אחרי שהיעד קיבל את העריכה.
  final PersonalNoteMoveCallback? onMoveToSidePanel;

  const PersonalNoteEditorDialog({
    super.key,
    this.initialContent = '',
    this.initialContentPlain,
    this.initialContentFormat = PersonalNoteContentFormat.plain,
    this.initialTags = const [],
    this.title = 'הערה חדשה',
    this.referenceText,
    this.icon,
    this.bookId,
    this.categoryId,
    this.linkableNotes = const [],
    this.draftLineNumber,
    this.draftNoteId,
    this.pdfAnchor,
    this.onSave,
    this.savedResult,
    this.onMoveToSidePanel,
  });

  @override
  State<PersonalNoteEditorDialog> createState() =>
      _PersonalNoteEditorDialogState();
}

class _PersonalNoteEditorDialogState extends State<PersonalNoteEditorDialog>
    with DialogFocusRestorerMixin<PersonalNoteEditorDialog> {
  final FocusNode _textFieldFocusNode = FocusNode();
  final FocusNode _cancelFocusNode = FocusNode();
  final FocusNode _saveFocusNode = FocusNode();
  late final PersonalNoteEditorController _editorController;
  late final ScrollController _scrollController;
  late final PersonalNoteEditorResult _initialResult;
  final PersonalNoteDraftService _draftService = PersonalNoteDraftService();
  Object? _draftVersion;
  bool _isSaving = false;
  bool _isClosing = false;

  @override
  void initState() {
    super.initState();
    _draftVersion = _currentDraftVersion();
    _scrollController = ScrollController();
    _editorController = buildPersonalNoteEditorController(
      initialContent: widget.initialContent,
      initialFormat: widget.initialContentFormat,
      initialContentPlain: widget.initialContentPlain,
      initialTags: widget.initialTags,
    );
    _initialResult = widget.savedResult ?? _editorController.buildResult();
    registerDialogFocusRestorer(_textFieldFocusNode);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _textFieldFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _editorController.dispose();
    _textFieldFocusNode.dispose();
    _cancelFocusNode.dispose();
    _saveFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<bool> _confirmClose() async {
    final current = _editorController.buildResult();
    if ((current.content == _initialResult.content &&
            listEquals(current.tags, _initialResult.tags)) ||
        (current.contentPlain.trim().isEmpty && current.tags.isEmpty)) {
      // עריכה שהועברה מהכרטיס שמרה טיוטה; כמו בכרטיס, אין מה לשמור ממנה.
      if (widget.savedResult != null) await _clearDraftIfPossible();
      return true;
    }

    final result = await showNoteDraftDecisionDialog(context);
    if (!mounted) return false;

    if (result == NoteDraftDecision.saveDraft) {
      await _saveDraftIfPossible();
      return true;
    }

    if (result == NoteDraftDecision.discard) {
      await _clearDraftIfPossible();
      return true;
    }

    return false;
  }

  Future<void> _handleCancel() async {
    if (_isSaving || _isClosing) return;
    _isClosing = true;
    try {
      if (await _confirmClose() && mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) UiSnack.showError(NotesMessages.noteDraftUpdateError(error));
    } finally {
      _isClosing = false;
    }
  }

  /// שומר גיבוי של העריכה ומעביר אותה רק לאחר אישור העורך בחלונית.
  Future<void> _moveToSidePanel() async {
    final move = widget.onMoveToSidePanel;
    if (move == null || _isSaving || _isClosing) return;
    setState(() {
      _isClosing = true;
      _editorController.quillController.readOnly = true;
    });
    var moved = false;
    try {
      final result = _editorController.buildResult();
      if (result.contentPlain.trim().isEmpty && result.tags.isEmpty) {
        await _clearDraftIfPossible();
      } else {
        await _saveDraftIfPossible(result);
      }
      if (!mounted) return;
      final current = _editorController.buildResult();
      if (current.content != result.content ||
          !listEquals(current.tags, result.tags)) {
        return;
      }
      final route = ModalRoute.of(context);
      if (route?.isCurrent != true) return;
      if (!await move(result)) {
        if (mounted) UiSnack.showWarning(NotesMessages.noteMoveNotAccepted);
        return;
      }
      if (mounted && route?.isCurrent == true) {
        moved = true;
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) UiSnack.showError(NotesMessages.noteDraftUpdateError(error));
    } finally {
      if (mounted && !moved) {
        setState(() {
          _isClosing = false;
          _editorController.quillController.readOnly = false;
        });
      }
    }
  }

  Future<void> _submit() async {
    if (_isSaving || _isClosing) return;
    final result = _editorController.buildResult();
    if (result.contentPlain.trim().isEmpty) return;
    setState(() {
      _isSaving = true;
      _editorController.quillController.readOnly = true;
    });
    var completed = false;
    try {
      if (!await verifySaferModePassword(context) || !mounted) return;
      await widget.onSave?.call(result);
      if (widget.onSave == null) {
        await _clearDraftIfPossible();
      } else {
        // ההערה כבר נכתבה. כשל בניקוי טיוטה אינו כשל שמירה, ואסור
        // להשאיר כפתור שמירה פעיל שייצור עותק נוסף של אותה הערה.
        try {
          await _clearDraftIfPossible();
          if (mounted) UiSnack.showSuccess(NotesMessages.noteSaved);
        } catch (_) {
          if (mounted) {
            UiSnack.showWarning(NotesMessages.noteSavedDraftCleanupFailed);
          }
        }
      }
      completed = true;
      if (mounted) Navigator.of(context).pop(result);
    } on NoteSaveCancelled {
      // העורך נשאר פתוח עם מה שנכתב.
    } catch (error) {
      if (mounted) {
        UiSnack.showError(TextBookMessages.noteSaveError(error));
      }
    } finally {
      if (mounted && !completed) {
        setState(() {
          _isSaving = false;
          _editorController.quillController.readOnly = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _textFieldFocusNode.requestFocus();
        });
      }
    }
  }

  Future<void> _saveDraftIfPossible([PersonalNoteEditorResult? edit]) async {
    final bookId = widget.bookId;
    final noteId = widget.draftNoteId;
    final lineNumber = noteId == null ? widget.draftLineNumber : null;
    if (bookId == null) return;
    final result = edit ?? _editorController.buildResult();
    if (result.contentPlain.trim().isEmpty && result.tags.isEmpty) return;
    final write = _draftService.saveDraft(
      bookId: bookId,
      categoryId: widget.categoryId,
      lineNumber: lineNumber,
      noteId: noteId,
      draft: PersonalNoteDraft(
        content: result.content,
        contentPlain: result.contentPlain,
        contentFormat: result.contentFormat,
        tags: result.tags,
        updatedAt: DateTime.now(),
        referenceText: widget.referenceText,
        pdfAnchor: widget.pdfAnchor,
      ),
    );
    _draftVersion = _currentDraftVersion();
    await write;
  }

  Future<void> _clearDraftIfPossible() async {
    final bookId = widget.bookId;
    final noteId = widget.draftNoteId;
    final lineNumber = noteId == null ? widget.draftLineNumber : null;
    if (bookId == null) return;
    await _draftService.clearDraft(
      bookId: bookId,
      categoryId: widget.categoryId,
      lineNumber: lineNumber,
      noteId: noteId,
      pdfAnchor: widget.pdfAnchor,
      expectedVersion: _draftVersion,
    );
  }

  Object? _currentDraftVersion() {
    final bookId = widget.bookId;
    final noteId = widget.draftNoteId;
    final lineNumber = noteId == null ? widget.draftLineNumber : null;
    if (bookId == null) return null;
    return _draftService.draftVersion(
      bookId: bookId,
      categoryId: widget.categoryId,
      lineNumber: lineNumber,
      noteId: noteId,
      pdfAnchor: widget.pdfAnchor,
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final short =
        media.size.height - media.viewInsets.bottom <
        LayoutBreakpoints.compactHeight;
    final saveButton = ActionButton.recommended(
      focusNode: _saveFocusNode,
      text: 'שמור',
      onPressed: _isSaving ? null : _submit,
    );
    final moveButton = widget.onMoveToSidePanel == null
        ? null
        : AppIconButton(
            icon: const Icon(FluentIcons.panel_left_24_regular),
            tooltip: personalNoteMoveToSidePanelTooltip,
            onPressed: _isSaving ? null : _moveToSidePanel,
          );
    final trailing = short
        ? (moveButton == null
              ? saveButton
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [moveButton, saveButton],
                ))
        : moveButton;
    return Focus(
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }

        if (event.logicalKey == LogicalKeyboardKey.escape) {
          _handleCancel();
          return KeyEventResult.handled;
        }

        // Ctrl+Enter (במק Cmd+Enter) / Alt+Enter (תאימות לאחור) -
        // שליחת הטופס מכל מקום
        if (ShortcutHelper.matchesShortcut(event, 'ctrl+enter') ||
            (event.logicalKey == LogicalKeyboardKey.enter &&
                HardwareKeyboard.instance.isAltPressed)) {
          _submit();
          return KeyEventResult.handled;
        }

        // אם הפוקוס בשדה הטקסט, אנטר רגיל עושה ירידת שורה
        if (_textFieldFocusNode.hasFocus) {
          return KeyEventResult.ignored;
        }

        // חיצים ואנטר שייכים לכפתור שבפוקוס, לא לפקדי הכותרת והעורך.
        if (_saveFocusNode.hasFocus || _cancelFocusNode.hasFocus) {
          if (!short &&
              (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                  event.logicalKey == LogicalKeyboardKey.arrowRight)) {
            (_saveFocusNode.hasFocus ? _cancelFocusNode : _saveFocusNode)
                .requestFocus();
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.enter) {
            if (_saveFocusNode.hasFocus) {
              _submit();
            } else {
              _handleCancel();
            }
            return KeyEventResult.handled;
          }
        }

        return KeyEventResult.ignored;
      },
      // היציאה שואלת על טיוטה ב-_handleCancel, לא בשאלת הסגירה הכללית.
      child: AppDialogFrame(
        size: AppDialogSize.medium,
        // העורך לא מצטמצם: 13 כלי העיצוב (40 כל אחד) והריפוד תופסים 552, וכך
        // הם נשארים בשורה אחת בצפיפות מצומצמת (q12 Q6).
        minWidth: AppDialogSize.medium.width,
        padding: short
            ? AppDensity.of(context).dialogPadding.copyWith(
                top: AppTokens.spaceSM,
                bottom: AppTokens.spaceSM,
              )
            : AppTokens.dialogPadding,
        icon: widget.icon ?? FluentIcons.note_edit_24_regular,
        title: widget.title,
        titleMaxLines: 1,
        trailing: trailing,
        closeEnabled: !_isSaving,
        onDismissRequest: _handleCancel,
        actions: short
            ? null
            : [
                ActionButton.neutral(
                  focusNode: _cancelFocusNode,
                  text: 'ביטול',
                  onPressed: _isSaving ? null : _handleCancel,
                ),
                saveButton,
              ],
        child: ExcludeFocus(
          excluding: _editorController.quillController.readOnly,
          child: AbsorbPointer(
            absorbing: _editorController.quillController.readOnly,
            child: PersonalNoteEditorBody(
              controller: _editorController,
              focusNode: _textFieldFocusNode,
              scrollController: _scrollController,
              autofocus: true,
              referenceText: widget.referenceText,
              bookId: widget.bookId,
              linkableNotes: widget.linkableNotes,
              onSaveShortcut: _submit,
              onCancelShortcut: _handleCancel,
              escapeDismisses: true,
              fitToAvailableHeight: true,
            ),
          ),
        ),
      ),
    );
  }
}
