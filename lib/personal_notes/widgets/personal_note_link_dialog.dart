import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/settings/dialogs/list_dialog_frame.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_link_detection.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/widgets/layout/app_card.dart';

class PersonalNoteLinkTarget {
  final String label;
  final String url;

  const PersonalNoteLinkTarget({required this.label, required this.url});
}

/// קיצור ההוספה, כמו בעורך ההערות ובדיווח על תקלה.
const String _submitShortcut = 'ctrl+enter';

class PersonalNoteLinkDialog extends StatefulWidget {
  final String? bookId;
  final List<PersonalNote> notes;

  const PersonalNoteLinkDialog({
    super.key,
    required this.notes,
    this.bookId,
  });

  @override
  State<PersonalNoteLinkDialog> createState() => _PersonalNoteLinkDialogState();
}

class _PersonalNoteLinkDialogState extends State<PersonalNoteLinkDialog> {
  final TextEditingController _lineController = TextEditingController();
  final TextEditingController _labelController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();
  // להערה כללית אין ספר לקשר אליו.
  late final bool _hasBookTab = widget.bookId != PersonalNote.generalBookId;
  // הדבקת קישור היא הלשונית הראשונה, ולכן נבחרת בפתיחה (#6978).
  int _selectedTab = 2;
  PersonalNote? _selectedNote;
  String? _urlError;
  String? _lineError;

  @override
  void dispose() {
    _lineController.dispose();
    _labelController.dispose();
    _searchController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  static Uri? _parsePastedLink(String input) {
    final uri = Uri.tryParse(input);
    if (uri == null) return null;
    final scheme = uri.scheme;
    // zayit:// נפתח באפליקציית זית ולא באוצריא (#7316).
    if (scheme == 'http' || scheme == 'https' || scheme == 'zayit') {
      return uri.host.isNotEmpty ? uri : null;
    }
    if (scheme != 'otzaria') return null;
    try {
      return ExternalUriRouter.parseUri(uri) != null ? uri : null;
    } on FormatException {
      // פענוח מקטעי הנתיב עדיין יכול להיכשל אחרי Uri.tryParse.
      return null;
    }
  }

  /// טקסט הקישור שהוקלד, או [fallback] כשהשדה ריק.
  String _labelOr(String fallback) {
    final label = _labelController.text.trim();
    return label.isEmpty ? fallback : label;
  }

  Widget _buildLabelField() => RtlTextField(
    controller: _labelController,
    decoration: const InputDecoration(
      labelText: 'טקסט לקישור (אופציונלי)',
      isDense: true,
    ),
  );

  void _submit() {
    if (_selectedTab == 0) {
      final input = _lineController.text.trim();
      final lineNumber = int.tryParse(input);
      if (lineNumber == null || lineNumber <= 0) {
        // קישור שהודבק כאן במקום בלשונית "הדבקת קישור" (#7254).
        final uri = _parsePastedLink(input);
        if (uri != null) {
          Navigator.of(
            context,
          ).pop(
            PersonalNoteLinkTarget(label: _labelOr(input), url: uri.toString()),
          );
        } else {
          setState(() => _lineError = 'יש להזין מספר שורה או קישור');
        }
        return;
      }
      final bookId = widget.bookId ?? '';
      final label = _labelOr('שורה $lineNumber');
      final url = Uri(
        scheme: 'otzaria',
        host: 'book',
        queryParameters: {'bookId': bookId, 'line': '$lineNumber'},
      ).toString();
      Navigator.of(context).pop(
        PersonalNoteLinkTarget(label: label, url: url),
      );
      return;
    }

    if (_selectedTab == 2) {
      final url = _urlController.text.trim();
      final uri = _parsePastedLink(url);
      if (uri == null) {
        setState(() => _urlError = 'קישור לא תקין או לא נתמך');
        return;
      }
      final label = _labelOr(url);
      Navigator.of(context).pop(
        PersonalNoteLinkTarget(label: label, url: uri.toString()),
      );
      return;
    }

    final note = _selectedNote;
    if (note == null) return;
    final title = note.title.trim();
    final label = _labelOr(title.isNotEmpty ? title : 'הערה');
    final url = personalNoteLinkUrl(note.id);
    Navigator.of(context).pop(PersonalNoteLinkTarget(label: label, url: url));
  }

  @override
  Widget build(BuildContext context) {
    // Ctrl+Enter (במק Cmd+Enter) עושה מה שכפתור "הוסף" עושה, מכל שדה ולשונית
    // (#8478). ה-FocusScope שומר את הפוקוס בתוך הדיאלוג גם כשהשדה שבפוקוס
    // נעלם במעבר לשונית, כדי שהקיצור יגיע לכאן.
    return CallbackShortcuts(
      bindings: {
        for (final activator in ShortcutHelper.activatorsFromShortcut(
          _submitShortcut,
        ))
          activator: _submit,
      },
      child: FocusScope(
        autofocus: true,
        child: _buildDialog(context),
      ),
    );
  }

  Widget _buildDialog(BuildContext context) {
    final filteredNotes = widget.notes.where((note) {
      final query = _searchController.text.trim().toLowerCase();
      if (query.isEmpty) return true;
      return note.contentPlain.toLowerCase().contains(query) ||
          (note.displayTitle?.toLowerCase().contains(query) ?? false) ||
          note.id.toLowerCase().contains(query);
    }).toList();

    return AppDialogFrame(
      title: 'הוסף קישור',
      icon: FluentIcons.link_24_regular,
      size: AppDialogSize.medium,
      onConfirm: _submit,
      actions: [
        ActionButton.neutral(
          text: 'ביטול',
          onPressed: () => Navigator.of(context).pop(),
        ),
        ActionButton.recommended(
          text: 'הוסף',
          onPressed: _submit,
        ),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppSegmentedControl<int>(
              options: [
                const SegmentOption(value: 2, label: 'הדבקת קישור'),
                const SegmentOption(value: 1, label: 'קישור להערה'),
                if (_hasBookTab)
                  const SegmentOption(value: 0, label: 'קישור לספר'),
              ],
              currentValue: _selectedTab,
              expandToFillWidth: true,
              onChanged: (index) {
                setState(() {
                  _selectedTab = index;
                  _labelController.clear();
                  _urlError = null;
                  _lineError = null;
                });
              },
            ),
            const SizedBox(height: AppTokens.spaceMD),
            if (_selectedTab == 2)
              Column(
                children: [
                  RtlTextField(
                    controller: _urlController,
                    autofocus: true,
                    // ui-lint: allow UIL-040 — כתובת אינטרנט היא LTR תמיד (JX-09)
                    textAlign: TextAlign.left,
                    decoration: InputDecoration(
                      labelText: 'כתובת הקישור',
                      hintText: 'otzaria://open/book/2156 או https://...',
                      isDense: true,
                      errorText: _urlError,
                    ),
                    onChanged: (_) {
                      if (_urlError != null) setState(() => _urlError = null);
                    },
                    onSubmitted: (_) => _submit(),
                  ),
                  const SizedBox(height: AppTokens.spaceMD),
                  _buildLabelField(),
                ],
              )
            else if (_selectedTab == 0)
              Column(
                children: [
                  RtlTextField(
                    controller: _lineController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'מספר שורה',
                      isDense: true,
                      errorText: _lineError,
                    ),
                    onChanged: (_) {
                      if (_lineError != null) setState(() => _lineError = null);
                    },
                  ),
                  const SizedBox(height: AppTokens.spaceMD),
                  _buildLabelField(),
                ],
              )
            else
              Column(
                children: [
                  RtlTextField(
                    controller: _searchController,
                    decoration: const InputDecoration(
                      labelText: 'חיפוש הערה',
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: AppTokens.spaceMD),
                  SizedBox(
                    height: 220,
                    child: AppCard(
                      child: ListView.builder(
                        itemCount: filteredNotes.length,
                        itemBuilder: (context, index) {
                          final note = filteredNotes[index];
                          final selected = note.id == _selectedNote?.id;
                          return ListTile(
                            shape: Border(
                              bottom: listDialogRowDivider(context),
                            ),
                            title: Text(
                              note.displayTitle?.trim().isNotEmpty == true
                                  ? note.displayTitle!
                                  : note.contentPlain,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              note.contentPlain,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            selected: selected,
                            onTap: () => setState(() => _selectedNote = note),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: AppTokens.spaceMD),
                  _buildLabelField(),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
