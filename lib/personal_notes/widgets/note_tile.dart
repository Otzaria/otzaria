import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';

import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/inline_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';

class NoteTile extends StatefulWidget {
  final PersonalNote note;
  final VoidCallback? onTap;
  final PersonalNoteSaveCallback onSave;
  final VoidCallback onDelete;
  final ValueChanged<String> onLinkTap;
  final bool defaultExpanded;
  final String bookId;
  final int? categoryId;
  final List<PersonalNote> linkableNotes;
  final Widget? extraAction;
  final Color? backgroundColor;
  final Widget? subtitle;

  /// טוקן בקשת הרחבה. כשמשתנה לערך לא-null (לחיצה על סימון inline של שורה זו)
  /// ההערה נפתחת גם אם [defaultExpanded] הוא false.
  final int? expandToken;

  const NoteTile({
    super.key,
    required this.note,
    this.onTap,
    required this.onSave,
    required this.onDelete,
    required this.onLinkTap,
    required this.defaultExpanded,
    required this.bookId,
    this.categoryId,
    required this.linkableNotes,
    this.extraAction,
    this.backgroundColor,
    this.subtitle,
    this.expandToken,
  });

  @override
  State<NoteTile> createState() => _NoteTileState();
}

class _NoteTileState extends State<NoteTile> {
  late bool _isExpanded;
  bool _isInlineEditing = false;

  /// העריכה הועברה לדיאלוג צף (#7662); הטיוטה שלה לא נפתחת שוב בכרטיס.
  bool _isEditingInDialog = false;
  String? _draftContent;
  PersonalNoteContentFormat? _draftFormat;
  List<String>? _draftTags;
  final PersonalNoteDraftService _draftService = PersonalNoteDraftService();
  final ValueNotifier<int> _cancelRequest = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    // נפתח לפי ברירת המחדל, או בכפייה אם הגענו דרך לחיצה על סימון inline.
    _isExpanded = widget.defaultExpanded || widget.expandToken != null;
    _restoreDraftIfExists();
  }

  @override
  void didUpdateWidget(covariant NoteTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // בקשת הרחבה חדשה (לחיצה על סימון inline) — פותחים את ההערה.
    if (widget.expandToken != null &&
        widget.expandToken != oldWidget.expandToken &&
        !_isExpanded) {
      setState(() => _isExpanded = true);
    }
    if (oldWidget.note.id != widget.note.id ||
        oldWidget.bookId != widget.bookId ||
        oldWidget.note.updatedAt != widget.note.updatedAt) {
      _draftContent = null;
      _draftFormat = null;
      _draftTags = null;
      _restoreDraftIfExists();
    }
  }

  Future<void> _restoreDraftIfExists() async {
    final draft = await _draftService.loadDraft(
      bookId: widget.bookId,
      categoryId: widget.categoryId,
      noteId: widget.note.id,
    );
    if (!mounted || draft == null || _isEditingInDialog) {
      return;
    }

    setState(() {
      _draftContent = draft.content;
      _draftFormat = draft.contentFormat;
      _draftTags = draft.tags;
      _isExpanded = true;
      _isInlineEditing = true;
    });
  }

  Future<void> _startInlineEdit() async {
    final draft = await _draftService.loadDraft(
      bookId: widget.bookId,
      categoryId: widget.categoryId,
      noteId: widget.note.id,
    );
    if (!mounted) return;
    setState(() {
      _draftContent = draft?.content;
      _draftFormat = draft?.contentFormat;
      _draftTags = draft?.tags;
      _isExpanded = true;
      _isInlineEditing = true;
    });
  }

  /// מעביר את העריכה לדיאלוג צף, וחזרה לכרטיס (#7662). הסגירה משווה לתוכן
  /// השמור של ההערה, ולכן שינוי שלא נשמר עדיין שואל על טיוטה. היעד המלא
  /// (ספר, קטגוריה, הערה והשמירה שלה) נלכד כאן, כך שהדיאלוג נשמר אליו גם אם
  /// הכרטיס הוסר או החלונית עברה לקטגוריה אחרת.
  Future<void> _moveEditToDialog(PersonalNoteEditorResult current) async {
    final note = widget.note;
    final bookId = widget.bookId;
    final categoryId = widget.categoryId;
    final onSave = widget.onSave;
    final linkableNotes = widget.linkableNotes;
    final title = _editTitle;
    setState(() {
      _isInlineEditing = false;
      _isEditingInDialog = true;
    });
    // הכרטיס מקבל את העריכה מהדיאלוג כמות שהיא, רק לאותו יעד.
    Future<bool> backToTile(PersonalNoteEditorResult edit) async {
      if (!mounted ||
          widget.bookId != bookId ||
          widget.categoryId != categoryId ||
          widget.note.id != note.id) {
        return false;
      }
      setState(() {
        _draftContent = edit.content;
        _draftFormat = edit.contentFormat;
        _draftTags = edit.tags;
        _isExpanded = true;
        _isInlineEditing = true;
      });
      return true;
    }

    try {
      await showDialogUntilTornDown<PersonalNoteEditorResult>(
        context: context,
        builder: (_) => PersonalNoteEditorDialog(
          title: title,
          icon: FluentIcons.note_edit_24_regular,
          initialContent: current.content,
          initialContentPlain: current.contentPlain,
          initialContentFormat: current.contentFormat,
          initialTags: current.tags,
          savedResult: PersonalNoteEditorResult(
            content: note.content,
            contentPlain: note.contentPlain,
            contentFormat: note.contentFormat,
            tags: note.tags,
          ),
          referenceText: note.displayTitle,
          bookId: bookId,
          categoryId: categoryId,
          draftNoteId: note.id,
          linkableNotes: linkableNotes,
          onSave: (result) async => onSave(result),
          onMoveToSidePanel: backToTile,
        ),
      );
    } finally {
      if (mounted) _isEditingInDialog = false;
    }
  }

  String get _editTitle =>
      widget.note.displayTitle != null && widget.note.displayTitle!.isNotEmpty
      ? 'עריכת הערה - ${widget.note.displayTitle}'
      : (widget.note.lineNumber != null
            ? 'עריכת הערה - שורה ${widget.note.lineNumber}'
            : 'עריכת הערה');

  void _cancelInlineEdit() {
    setState(() {
      _isInlineEditing = false;
    });
  }

  void _requestInlineEditCancellation() {
    _cancelRequest.value++;
  }

  void _finishSave() {
    if (!mounted) return;
    setState(() {
      _draftContent = null;
      _draftFormat = null;
      _draftTags = null;
      _isInlineEditing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isInlineEditing) {
      return InlineNoteEditorCard(
        icon: FluentIcons.note_edit_24_regular,
        title: _editTitle,
        onCancelPressed: _requestInlineEditCancellation,
        editor: InlineNoteEditor(
          note: widget.note,
          referenceText: widget.note.displayTitle,
          bookId: widget.bookId,
          categoryId: widget.categoryId,
          initialContent: _draftContent ?? widget.note.content,
          initialFormat: _draftFormat ?? widget.note.contentFormat,
          initialTags: _draftTags ?? widget.note.tags,
          draftNoteId: widget.note.id,
          linkableNotes: widget.linkableNotes,
          onSave: widget.onSave,
          onSaved: _finishSave,
          onCancel: _cancelInlineEdit,
          cancelRequest: _cancelRequest,
          onMoveToDialog: (result) => unawaited(_moveEditToDialog(result)),
        ),
      );
    }

    // כרטיס מעוגל, מוזח פנימה מקצות החלונית, ברקע [backgroundColor] (בלעדיו
    // שקוף); כותרת ותוכן הם יחידה אחת, והריחוף והלחיצה נצבעים עליו. בין
    // כרטיסים אין קו: הריפוד האנכי (spaceXS מכל צד) נותן רווח של spaceSM.
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceSM,
        vertical: AppTokens.spaceXS,
      ),
      // Material לכל שורה ולא Ink: ה-ink נצבע על ה-Material הקרוב, ובחלונית
      // זה ה-Material שמחוץ לרשימה, שלא נצבע מחדש כשהשורה זזה.
      child: Material(
        type: widget.backgroundColor == null
            ? MaterialType.transparency
            : MaterialType.canvas,
        color: widget.backgroundColor,
        borderRadius: AppTokens.borderRadiusAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: AppTokens.borderRadiusAll,
          child: Column(
            children: [
              _buildHeader(context),
              AnimatedSize(
                duration: AppMotion.duration(
                  context,
                  AppTokens.animPanelOpacity,
                ),
                curve: Curves.easeInOut,
                child: _isExpanded
                    ? Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          AppTokens.spaceSM,
                          0,
                          AppTokens.spaceSM,
                          AppTokens.spaceSM,
                        ),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: PersonalNoteContentView(
                            note: widget.note,
                            textStyle: Theme.of(
                              context,
                            ).textTheme.bodyMedium?.copyWith(height: 1.5),
                            onLinkTap: widget.onLinkTap,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppTokens.spaceSM),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.note.title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (widget.subtitle != null) ...[
                  const SizedBox(height: 4),
                  widget.subtitle!,
                ],
                if (widget.note.tags.isNotEmpty) ...[
                  const SizedBox(height: AppTokens.spaceXS),
                  MetaChip(
                    label: widget.note.tags.join(' · '),
                    tooltip: widget.note.tags.join(' · '),
                    icon: FluentIcons.tag_24_regular,
                    size: MetaChipSize.small,
                  ),
                ],
              ],
            ),
          ),
          _NoteActions(
            onEdit: _startInlineEdit,
            onDelete: widget.onDelete,
            isExpanded: _isExpanded,
            onToggleExpansion: () {
              setState(() {
                _isExpanded = !_isExpanded;
              });
            },
            extraAction: widget.extraAction,
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _cancelRequest.dispose();
    super.dispose();
  }
}

class _NoteActions extends StatelessWidget {
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final bool isExpanded;
  final VoidCallback onToggleExpansion;
  final Widget? extraAction;

  const _NoteActions({
    required this.onEdit,
    required this.onDelete,
    required this.isExpanded,
    required this.onToggleExpansion,
    this.extraAction,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIconButton(
          size: AppIconButtonSize.small,
          tooltip: 'עריכה',
          icon: const Icon(FluentIcons.edit_24_regular),
          onPressed: onEdit,
        ),
        ?extraAction,
        AppIconButton(
          size: AppIconButtonSize.small,
          tooltip: 'מחיקה',
          icon: const Icon(FluentIcons.delete_24_regular),
          onPressed: onDelete,
        ),
        AppIconButton(
          size: AppIconButtonSize.small,
          tooltip: isExpanded ? 'סגור' : 'פתח',
          icon: AnimatedRotation(
            turns: isExpanded ? 0.5 : 0.0,
            duration: AppMotion.duration(context, AppTokens.animPanelOpacity),
            child: const Icon(FluentIcons.chevron_down_24_regular),
          ),
          onPressed: onToggleExpansion,
        ),
      ],
    );
  }
}
