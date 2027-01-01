part of 'personal_note_editor.dart';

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
