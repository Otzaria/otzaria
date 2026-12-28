import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/range_edit/text_range_editor.dart';
import 'package:otzaria/core/messages/marker_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_range_edit.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/search_result_book_display.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/marker_colors.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';
import 'package:pdfrx/pdfrx.dart';

/// הזזת גבולות הסימון במילים שלמות. [firstSource]/[lastSource] — טקסט המקור;
/// [display] מציג אותו כמו בקורא (שמות קודש, ניקוד) לתצוגה ולטקסט שנשמר.
Future<void> editMarkerRange(
  BuildContext context,
  MarkerHighlight mark, {
  required String firstSource,
  required String lastSource,
  String Function(String source) display = _same,
}) async {
  final edit = MarkerRangeEdit.of(
    mark,
    firstSource: firstSource,
    lastSource: lastSource,
  );
  if (edit == null) {
    UiSnack.show(MarkerMessages.rangeOutdated);
    return;
  }
  final palette = MarkerSettings.instance.palette;
  final color = palette.colorById(mark.colorId);
  final highlight = MarkerColors.fill(
    Color(color?.argb ?? MarkerColor.argbOf(mark.colorHex)),
    color?.opacity ?? MarkerColors.defaultOpacity,
    Theme.of(context).brightness,
  );
  String sectionLabel(int index) {
    final section = index == 0
        ? mark.segments.first.sectionIndex
        : mark.segments.last.sectionIndex;
    // עמודי PDF ממוספרים מ-1, ושורות הספר מ-0.
    return mark.pdf ? 'עמוד $section' : 'פסקה ${section + 1}';
  }

  final confirmed = await showTwoActionsDialog(
    context: context,
    title: 'שינוי מיקום הסימון',
    icon: FluentIcons.arrow_autofit_width_24_regular,
    confirmText: context.settingsText('שמור'),
    size: AppDialogSize.medium,
    scrollable: true,
    customContent: TextRangeEditor(
      edit: edit.range,
      display: display,
      paragraphName: mark.pdf ? 'עמוד' : 'פסקה',
      paragraphsName: mark.pdf ? 'עמודים' : 'פסקאות',
      paragraphLabel: sectionLabel,
      highlight: highlight,
    ),
  );
  if (confirmed != true || !edit.changed) return;
  final segments = edit.buildSegments();
  if (segments == null) {
    UiSnack.show(MarkerMessages.rangeOutdated);
    return;
  }
  await MarkerActions.instance.setRange(
    mark,
    segments,
    display(MarkerRangeEdit.textOf(segments)),
  );
}

/// הזזת הגבולות כשהספר אינו פתוח (מסך המרקר): טקסט המקור נקרא מקובץ הספר,
/// ומוצג לפי הגדרות התצוגה של הספר.
Future<void> editMarkerRangeFromBook(
  BuildContext context,
  MarkerHighlight mark,
) async {
  // קריאת ספר גדול נמשכת רגע; לחיצה נוספת בינתיים אינה פותחת חלון שני.
  if (_readingSource) return;
  final library = context.read<LibraryBloc>().state.library;
  if (library == null) {
    UiSnack.show(MarkerMessages.libraryNotReady);
    return;
  }
  final book =
      MarkerBookIndex.of(
        library,
      ).find(
        mark.bookTitle,
        mark.bookUid,
        pdf: mark.pdf,
        bookSource: mark.bookSource,
      );
  if (book == null) {
    UiSnack.showError(MarkerMessages.bookNotFound);
    return;
  }
  final settings = context.read<SettingsBloc>().state;
  final first = mark.segments.first.sectionIndex;
  final last = mark.segments.last.sectionIndex;
  ({String first, String last, String Function(String) display})? source;
  _readingSource = true;
  try {
    source = switch (book) {
      PdfBook() => await _pdfSource(book.path, first, last),
      TextBook() => await _textSource(
        book,
        first,
        last,
        await SearchResultBookDisplay.load(
          book,
          perBookSettingsEnabled: settings.enablePerBookSettings,
        ).then((display) => display.profile(settings.textDisplayPolicy)),
      ),
      _ => null,
    };
  } catch (error) {
    debugPrint('Marker: reading the source of ${mark.id} failed: $error');
  } finally {
    _readingSource = false;
  }
  if (!context.mounted) return;
  if (source == null) {
    UiSnack.showError(MarkerMessages.sourceUnavailable);
    return;
  }
  await editMarkerRange(
    context,
    mark,
    firstSource: source.first,
    lastSource: source.last,
    display: source.display,
  );
}

bool _readingSource = false;

Future<({String first, String last, String Function(String) display})?>
_textSource(
  TextBook book,
  int first,
  int last,
  TextDisplayProfile profile,
) async {
  final lines = await splitContentLines(
    await TextBookRepository(
      fileSystem: FileSystemData.instance,
    ).getBookContent(book),
  );
  if (first < 0 || last >= lines.length) return null;
  final settings = RenderSettings.fromProfile(profile);
  return (
    first: TextRendererService.stripHtml(lines[first]),
    last: TextRendererService.stripHtml(lines[last]),
    display: (String source) => TextRendererService.stripHtml(
      TextRendererService.processText(source, settings),
    ),
  );
}

Future<({String first, String last, String Function(String) display})?>
_pdfSource(String path, int first, int last) async {
  final document = await PdfDocument.openFile(path);
  try {
    final pages = document.pages;
    if (first < 1 || last > pages.length) return null;
    final firstText = (await pages[first - 1].loadStructuredText()).fullText;
    final lastText = first == last
        ? firstText
        : (await pages[last - 1].loadStructuredText()).fullText;
    return (first: firstText, last: lastText, display: _same);
  } finally {
    await document.dispose();
  }
}

String _same(String text) => text;
