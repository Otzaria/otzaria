import 'dart:async';
import 'dart:io';

import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/reports/bloc/book_report_draft_cubit.dart';
import 'package:otzaria/reports/repository/report_draft_store.dart';
import 'package:otzaria/reports/view_scope.dart';

import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/book_common/selection/selection_hit_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/models/link_target_report.dart';
import 'package:otzaria/services/data_collection_service.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/book_details_service.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/widgets/dialogs/error_report_sender_email_dialog.dart';
import 'package:otzaria/reports/view/report_sender_email_field.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/utils/text/ref_helper.dart';

/// נתוני הדיווח שנאספו מתיבת סימון הטקסט + פירוט הטעות שהמשתמש הקליד.
class ReportedErrorData {
  final String selectedText; // הטקסט שסומן ע"י המשתמש
  final String errorDetails; // פירוט הטעות (שדה טקסט נוסף)
  final String? senderEmail;

  /// הצעת תיקון מובנית; null רק בהצעת יעד לקישור.
  final TextCorrection? correction;
  final LinkTargetReportData? linkTarget;

  const ReportedErrorData({
    required this.selectedText,
    required this.errorDetails,
    this.senderEmail,
    this.correction,
    this.linkTarget,
  });
}

/// מה שהתוכנה יודעת בוודאות על השורה המדווחת מתוך seforim.db.
class ReportSourceSnapshot {
  final int bookId;
  final int lineIndex;
  final String? heRef;
  final SeforimRepository? _repository;

  /// `line.content` הגולמי, כפי שהוא ב-DB.
  final String originalLine;

  const ReportSourceSnapshot({
    required this.bookId,
    required this.lineIndex,
    required this.heRef,
    required this.originalLine,
  }) : _repository = null;

  const ReportSourceSnapshot._fromRepository(
    this._repository, {
    required this.bookId,
    required this.lineIndex,
    required this.heRef,
    required this.originalLine,
  });
}

/// פעולה שנבחרה בדיאלוג האישור.
enum ErrorReportAction {
  sendDirect,
  saveForLater,
}

/// מחלקה עזר להחזרת תוצאה מהדיאלוג (פעולה + נתונים)
class ReportDialogResult {
  final ErrorReportAction action;
  final ReportedErrorData data;

  ReportDialogResult(this.action, this.data);
}

/// תוצאת רזולוציית בחירה עבור חישוב הקשר בדיווח שגיאה.
class SelectionContextResolution {
  final String contextText;
  final int selectionStart;
  final int selectionEnd;
  final bool usedLineFallback;

  const SelectionContextResolution({
    required this.contextText,
    required this.selectionStart,
    required this.selectionEnd,
    required this.usedLineFallback,
  });
}

class _DirectReportDetails extends StatelessWidget {
  final DirectErrorReport report;

  const _DirectReportDetails({required this.report});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 560,
      child: AppSelectionArea(
        // דיווח נשלח רק על ספר מהספרייה הרשמית; המזהה מדויק מהכותרת.
        protection: () => switch (report.location?.bookId) {
          final int bookId => BookProtectionRepository.instance.forBookId(
            bookId,
          ),
          null => BookProtectionRepository.instance.forTitle(report.bookTitle),
        },
        child: SingleChildScrollView(
          child: DetailsCard(
            children: [
              if (report.rejectionReason != null)
                _ReportDetailRow(
                  label: 'הדיווח לא נקלט',
                  value: report.rejectionReason!,
                ),
              _ReportDetailRow(label: 'ספר', value: report.bookTitle),
              _ReportDetailRow(label: 'מיקום', value: report.currentRef),
              _ReportDetailRow(
                label: 'שורה',
                value: report.lineNumber.toString(),
              ),
              _ReportDetailRow(label: 'כתובת זיהוי', value: report.senderEmail),
              _ReportDetailRow(label: 'טקסט שנבחר', value: report.selectedText),
              _ReportDetailRow(
                label: 'פירוט הטעות',
                value: report.errorDetails,
              ),
              if (report.linkTarget case final linkTarget?)
                _ReportDetailRow(
                  label: 'היעד המדויק המוצע',
                  value:
                      linkTarget.proposedTarget ??
                      LinkProblem.of(linkTarget).label,
                ),
              if (report.correction case final correction?)
                _ReportDetailRow(
                  label: report.serverAcceptedCorrection == false
                      ? 'הצעת תיקון (נקלטה כטקסט בלבד)'
                      : 'הצעת תיקון',
                  value: correction.fallbackBlock,
                  child: correction.proposedText == null
                      ? null
                      : TextCorrectionDiffView(
                          before: correction.target,
                          after: correction.proposedText!,
                          style:
                              Theme.of(context).textTheme.bodyMedium ??
                              const TextStyle(),
                        ),
                ),
              _ReportDetailRow(label: 'הקשר', value: report.contextText),
              _ReportDetailRow(label: 'נתיב קובץ', value: report.filePath),
              _ReportDetailRow(
                label: 'תיקיית מקור',
                value: report.sourceFolder,
              ),
              _ReportDetailRow(
                label: 'גרסת ספרייה',
                value: report.libraryVersion,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReportDetailRow extends StatelessWidget {
  final String label;
  final String value;

  /// מוצג במקום [value] כשיש תצוגה עשירה יותר לערך.
  final Widget? child;

  const _ReportDetailRow({
    required this.label,
    required this.value,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final displayValue = value.trim().isEmpty
        ? context.settingsText('לא נשלח ערך')
        : value.trim();
    if (child == null) {
      return DetailsInfoSection(
        title: context.settingsText(label),
        value: displayValue,
        // ערך קצר בשורה אחת עם התווית; ארוך או רב־שורות מתחתיה.
        block: displayValue.length > 36 || displayValue.contains('\n'),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSMD),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.settingsText(label),
            style: TextStyle(
              fontSize: AppTokens.fontMD,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppTokens.spaceXS),
          child!,
        ],
      ),
    );
  }
}

/// פרטי הקישור שהמשתמש מציע לו יעד: כרטיס אחד עם עמודת תוויות צרה וערכים
/// צמודים לה, במקום שלוש שורות ברוחב מלא שמפזרות את התווית והערך לשני קצות
/// הדיאלוג.
class _LinkDetailsCard extends StatelessWidget {
  const _LinkDetailsCard({required this.rows});

  final List<(String, String)> rows;

  static const double _labelWidth = 104;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bodyStyle = Theme.of(context).textTheme.bodyMedium;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppSurfaces.card(context),
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceMD,
          vertical: AppTokens.spaceSM,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppTokens.spaceXS,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: _labelWidth,
                      child: Text(
                        context.settingsText(label),
                        style: bodyStyle?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        value.trim().isEmpty
                            ? context.settingsText('לא נשלח ערך')
                            : value.trim(),
                        style: bodyStyle?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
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

/// Helper class for managing error report dialogs and actions
class ErrorReportHelper {
  static const String _otzariaDirectReportTarget = 'אוצריא';
  static const String _sefariaDirectReportTarget = 'ספריא';

  /// עמוד העריכה העצמית של ספרי דיקטה.
  static const String dictaEditUrl = 'https://otzaria.org/library/dicta-edit';

  /// תקרת אורך לקטע שמועבר בקישור — קטע חלקי עדיין מאותר באתר (התאמת
  /// substring), וכך נמנעים מ-URL ארוך מדי.
  static const int _dictaEditTextMaxLength = 300;

  /// בונה קישור עמוק לתיקון עצמי: נתיב `goto` באתר מתרגם את שם הספר למזהה
  /// במרחב העריכה ומפנה לעורך עם הקטע המדווח ממוקד ומסומן (?find=).
  /// כשאין התאמה חד-משמעית האתר נופל לרשימת הספרים מסוננת לפי השם.
  static String dictaEditUrlFor(String bookTitle, {String selectedText = ''}) {
    final trimmed = bookTitle.trim();
    if (trimmed.isEmpty) return dictaEditUrl;

    final params = <String, String>{'title': trimmed};
    var text = selectedText.trim();
    if (text.length > _dictaEditTextMaxLength) {
      text = text.substring(0, _dictaEditTextMaxLength);
      // חיתוך בגבול מילה כדי שההתאמה באתר לא תיפול על מילה קטועה
      final lastSpace = text.lastIndexOf(' ');
      if (lastSpace > 0) text = text.substring(0, lastSpace);
    }
    if (text.isNotEmpty) params['text'] = text;

    return Uri.parse(
      '$dictaEditUrl/goto',
    ).replace(queryParameters: params).toString();
  }

  /// [state] הוא null בדיווח ממשטח ללא `TextBookBloc` (חלונית ה-PDF); אז
  /// [reportContent] חייב להיות מסופק, והוא מקור התוכן היחיד.
  static List<String> resolveReportContent({
    required TextBookLoaded? state,
    List<String>? reportContent,
  }) {
    return reportContent ?? state?.content ?? const [];
  }

  /// [reportBook] נדרש כשאין [state] — ראה [resolveReportContent].
  static TextBook? resolveReportBook({
    required TextBookLoaded? state,
    TextBook? reportBook,
  }) {
    return reportBook ?? state?.book;
  }

  /// קורא את השורה הגולמית מ-seforim.db. null כשאין מקור מוסמך: ספר אישי,
  /// מהדורה חלופית, ספר מקובץ, או שורה שאינה זהה למה שהוצג למשתמש.
  static Future<ReportSourceSnapshot?> resolveReportSource({
    required TextBook book,
    required int lineIndex,
    required List<String> content,
    String? reportLine,
  }) async {
    if (!book.isOfficialLibraryBook || book.versionTitle != null) return null;
    try {
      final resolved = await BookDatabaseResolver.resolveBook(
        title: book.title,
        categoryId: book.categoryId,
        fileType: book.fileType,
        filePath: book.filePath,
        officialOnly: true,
      );
      if (resolved == null ||
          !resolved.source.isOfficial ||
          resolved.book.isFileBacked) {
        return null;
      }
      final provider = SqliteDataProvider.instance;
      if (!identical(provider.repository, resolved.repository)) return null;
      final line = (await DbReadWorker.lines(
        provider.dbPath,
        resolved.book.id,
        lineIndex,
        lineIndex,
      )).firstOrNull;
      if (line == null ||
          !identical(provider.repository, resolved.repository)) {
        return null;
      }
      final snapshot = ReportSourceSnapshot._fromRepository(
        resolved.repository,
        bookId: resolved.book.id,
        lineIndex: lineIndex,
        heRef: line.heRef,
        originalLine: line.content,
      );
      return isSourceConsistentWithContent(
            snapshot,
            content,
            reportLine: reportLine,
          )
          ? snapshot
          : null;
    } catch (e) {
      debugPrint('Resolving report source failed: $e');
      return null;
    }
  }

  /// כתובת השורה מאותו מסד ואותו ספר שבהם אומתה, בשאילתה אחת במקום עץ הכותרות
  /// כולו. שורה בלי מיפוי כותרת — מהעץ, כמו קודם.
  static Future<String> resolveReportRef(
    ReportSourceSnapshot source,
    TextBook book,
  ) async {
    final provider = SqliteDataProvider.instance;
    final repository = source._repository;
    // בהחלפת הספרייה הנתיב יכול להישאר זהה, אבל מזהי הספרים עשויים להשתנות.
    if (repository != null && identical(provider.repository, repository)) {
      try {
        final ref = await DbReadWorker.batched('breadcrumb', {
          'dbPath': provider.dbPath,
          'bookId': source.bookId,
          'lineIndex': source.lineIndex,
        });
        if (ref is String && identical(provider.repository, repository)) {
          return ref;
        }
      } catch (e) {
        debugPrint('Report ref from DB failed: $e');
      }
    }
    return refFromIndex(source.lineIndex, book.tableOfContents);
  }

  /// השורה מה-DB חייבת להיות זהה לשורה שהוצגה, אחרת המשתמש סימן במקום אחר.
  /// [reportLine] — השורה שהוצגה כש-[content] אינו מסודר לפי אינדקס השורה (מפרש).
  static bool isSourceConsistentWithContent(
    ReportSourceSnapshot snapshot,
    List<String> content, {
    String? reportLine,
  }) {
    if (reportLine != null) return reportLine == snapshot.originalLine;
    final index = snapshot.lineIndex;
    return index >= 0 &&
        index < content.length &&
        content[index] == snapshot.originalLine;
  }

  static String resolveReportTargetText({
    required List<String> content,
    required String selectedText,
    int? preferredLineNumber,
    String? reportNote,
  }) {
    // Notes are already decoded by the renderer. Literal markup in their
    // visible text (for example &lt;b&gt;) must not be parsed a second time.
    if (reportNote != null) {
      return selectedText.trim().isEmpty ? reportNote.trim() : selectedText;
    }
    if (selectedText.trim().isNotEmpty) {
      return sanitizeReportText(selectedText);
    }

    final hasValidPreferredLine =
        preferredLineNumber != null &&
        preferredLineNumber >= 0 &&
        preferredLineNumber < content.length;
    if (!hasValidPreferredLine) {
      return sanitizeReportText(selectedText);
    }

    return sanitizeReportText(content[preferredLineNumber]);
  }

  static bool isSefariaSourceFolder(String? sourceFolder) {
    final normalizedSource = sourceFolder?.trim().toLowerCase() ?? '';
    return normalizedSource.contains('sefariatootzaria') ||
        normalizedSource.contains('sefaria');
  }

  static bool isDictaSourceFolder(String? sourceFolder) {
    final normalizedSource = sourceFolder?.trim().toLowerCase() ?? '';
    return normalizedSource.contains('dicta');
  }

  /// תיקון עצמי באתר זמין לספרי דיקטה, ורק במצב מחובר.
  static bool offersDictaSelfEdit(String? sourceFolder) =>
      isDictaSourceFolder(sourceFolder) && !isOffline;

  static bool get isOffline =>
      Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;

  @visibleForTesting
  static Future<String?> Function(Book)? debugReadBookSourceName;

  static Future<String?> readBookSourceName(Book book) =>
      debugReadBookSourceName?.call(book) ??
      BookDetailsService().getBookSourceName(book);

  static String resolveDirectReportTargetLabel(String? sourceFolder) {
    return isSefariaSourceFolder(sourceFolder)
        ? _sefariaDirectReportTarget
        : _otzariaDirectReportTarget;
  }

  /// מנקה טקסט לדיווח: מסיר תגיות HTML ומפענח ישויות HTML נפוצות.
  static String sanitizeReportText(String text) {
    if (text.trim().isEmpty) {
      return '';
    }

    final decoded = html_parser.parseFragment(text).text ?? '';
    return decoded.replaceAll('\u00A0', ' ').trim();
  }

  /// Build 4+4 words context around a selection range within fullText
  static String buildContextAroundSelection(
    String fullText,
    int selectionStart,
    int selectionEnd, {
    int wordsBefore = 4,
    int wordsAfter = 4,
  }) {
    if (selectionStart < 0 || selectionEnd <= selectionStart) {
      return fullText;
    }
    final wordRegex = RegExp("\\S+", multiLine: true);
    // סריקת ספר שלם תוקעת את הממשק (#3727), לכן סורקים חלון סביב הבחירה.
    // מילה בקצה חתוך עלולה להיות חלקית: כשההקשר מגיע אליה מרחיבים את החלון.
    for (var radius = 1024; ; radius *= 4) {
      final lo = math.max(
        0,
        math.min(selectionStart - radius, fullText.length),
      );
      final hi = math.max(lo, math.min(selectionEnd + radius, fullText.length));
      final isWholeText = lo == 0 && hi == fullText.length;
      final matches = wordRegex.allMatches(fullText.substring(lo, hi)).toList();
      if (matches.isEmpty) {
        if (isWholeText) return fullText;
        continue;
      }
      final windowStart = selectionStart - lo;
      final windowEnd = selectionEnd - lo;

      int? startWordIndex;
      int? endWordIndex;

      for (int i = 0; i < matches.length; i++) {
        final m = matches[i];
        if (windowStart >= m.start && windowStart < m.end) {
          startWordIndex = i;
          break;
        }
        if (windowStart < m.start) {
          startWordIndex = i;
          break;
        }
      }

      for (int i = matches.length - 1; i >= 0; i--) {
        final m = matches[i];
        final selEndMinusOne = windowEnd - 1;
        if (selEndMinusOne >= m.start && selEndMinusOne < m.end) {
          endWordIndex = i;
          break;
        }
        if (selEndMinusOne > m.end) {
          endWordIndex = i;
          break;
        }
      }

      // "לא נמצאה מילה" מוכרע רק כשהחלון מגיע לקצה הטקסט באותו צד.
      if ((startWordIndex == null && hi < fullText.length) ||
          (endWordIndex == null && lo > 0)) {
        continue;
      }
      startWordIndex ??= 0;
      endWordIndex ??= matches.length - 1;

      final ctxStart = (startWordIndex - wordsBefore) < 0
          ? 0
          : (startWordIndex - wordsBefore);
      final ctxEnd = (endWordIndex + wordsAfter) >= matches.length
          ? matches.length - 1
          : (endWordIndex + wordsAfter);

      if ((lo > 0 && ctxStart == 0) ||
          (hi < fullText.length && ctxEnd == matches.length - 1)) {
        continue;
      }

      final from = lo + matches[ctxStart].start;
      final to = lo + matches[ctxEnd].end;
      if (from < 0 || to <= from || to > fullText.length) return fullText;
      return fullText.substring(from, to);
    }
  }

  /// פותר את מיקום הבחירה והקשר סביבה בצורה יציבה.
  ///
  /// נותן עדיפות לשורה שנבחרה. אם יש בשורה כמה מופעים של אותו טקסט (עמימות),
  /// לא בוחרים מופע שרירותי אלא מבצעים fallback בטוח להקשר ברמת השורה.
  static SelectionContextResolution resolveSelectionContext({
    required List<String> content,
    required String selectedText,
    int? preferredLineNumber,
    int wordsBefore = 4,
    int wordsAfter = 4,
  }) {
    final allText = content.join('\n');
    if (allText.isEmpty) {
      return const SelectionContextResolution(
        contextText: '',
        selectionStart: -1,
        selectionEnd: -1,
        usedLineFallback: false,
      );
    }

    final hasValidPreferredLine =
        preferredLineNumber != null &&
        preferredLineNumber >= 0 &&
        preferredLineNumber < content.length;

    final int? lineNumber = hasValidPreferredLine ? preferredLineNumber : null;
    final lineStart = lineNumber != null
        ? _lineStartOffset(content, lineNumber)
        : 0;
    final lineEnd = lineNumber != null
        ? lineStart + content[lineNumber].length
        : 0;

    int selectionStart = -1;
    bool usedLineFallback = false;

    if (selectedText.isNotEmpty) {
      if (lineNumber != null) {
        final lineText = content[lineNumber];
        final occurrencesInLine = _findAllOccurrences(lineText, selectedText);

        if (occurrencesInLine.length == 1) {
          // מופע יחיד בשורה — חד-משמעי
          selectionStart = lineStart + occurrencesInLine.first;
        } else if (occurrencesInLine.length > 1) {
          // בבחירה בלי טווח מאומת, כל השורה משמשת כהקשר למופעים החוזרים.
          usedLineFallback = true;
          final contextText = buildContextAroundSelection(
            allText,
            lineStart,
            lineEnd,
            wordsBefore: wordsBefore,
            wordsAfter: wordsAfter,
          );
          return SelectionContextResolution(
            contextText: contextText,
            selectionStart: lineStart,
            selectionEnd: lineEnd,
            usedLineFallback: usedLineFallback,
          );
        } else {
          // הטקסט לא נמצא בשורה המועדפת — מחפשים מהשורה ואילך
          selectionStart = allText.indexOf(selectedText, lineStart);
        }
      } else {
        selectionStart = allText.indexOf(selectedText);
      }

      if (selectionStart < 0) {
        selectionStart = allText.indexOf(selectedText);
      }
    }

    if (selectionStart >= 0 && selectedText.isNotEmpty) {
      final selectionEnd = selectionStart + selectedText.length;
      final contextText = buildContextAroundSelection(
        allText,
        selectionStart,
        selectionEnd,
        wordsBefore: wordsBefore,
        wordsAfter: wordsAfter,
      );
      return SelectionContextResolution(
        contextText: contextText,
        selectionStart: selectionStart,
        selectionEnd: selectionEnd,
        usedLineFallback: usedLineFallback,
      );
    }

    if (lineNumber != null) {
      final contextText = buildContextAroundSelection(
        allText,
        lineStart,
        lineEnd,
        wordsBefore: wordsBefore,
        wordsAfter: wordsAfter,
      );
      return SelectionContextResolution(
        contextText: contextText,
        selectionStart: lineStart,
        selectionEnd: lineEnd,
        usedLineFallback: true,
      );
    }

    return SelectionContextResolution(
      contextText: allText,
      selectionStart: 0,
      selectionEnd: allText.length,
      usedLineFallback: usedLineFallback,
    );
  }

  static int _lineStartOffset(List<String> content, int lineNumber) {
    int offset = 0;
    for (int i = 0; i < lineNumber; i++) {
      offset += content[i].length + 1; // +1 עבור \n
    }
    return offset;
  }

  static List<int> _findAllOccurrences(String text, String pattern) {
    final indices = <int>[];
    if (text.isEmpty || pattern.isEmpty) return indices;

    int searchFrom = 0;
    while (searchFrom <= text.length - pattern.length) {
      final found = text.indexOf(pattern, searchFrom);
      if (found < 0) break;
      indices.add(found);
      searchFrom = found + pattern.length;
    }
    return indices;
  }

  static Future<String?> ensureSenderEmail(BuildContext context) async {
    final reportService = DirectErrorReportService();
    final currentEmail = reportService.senderEmail;

    if (DirectErrorReportService.isValidSenderEmail(currentEmail)) {
      return currentEmail;
    }

    final enteredEmail = await showErrorReportSenderEmailDialog(
      context: context,
      initialValue: currentEmail,
      validator: (email) => DirectErrorReportService.isValidSenderEmail(email)
          ? null
          : 'יש להזין כתובת דוא"ל תקינה.',
    );

    if (enteredEmail == null || enteredEmail.isEmpty) {
      return null;
    }

    await reportService.saveSenderEmail(enteredEmail);
    if (context.mounted) {
      UiSnack.showSuccess(reportText(context, ReportMessages.senderEmailSaved));
    }
    return enteredEmail.trim();
  }

  static DirectErrorReport buildDirectReport({
    required String senderEmail,
    required ReportedErrorData reportData,
    required String bookTitle,
    required String currentRef,
    required Map<String, String> bookDetails,
    required int lineNumber,
    required String contextText,
    required String libraryVersion,
    ReportSourceSnapshot? source,
    DateTime? createdAt,
  }) {
    final normalizedLibraryVersion = libraryVersion.trim().isEmpty
        ? 'unknown'
        : libraryVersion.trim();
    final correction = reportData.correction;
    final linkTarget = reportData.linkTarget;
    if (linkTarget != null && correction != null) {
      throw ArgumentError('A link proposal cannot contain a text correction');
    }
    // דיווח על ספר הוא הצעת תיקון מלאה על שורת מקור.
    if (linkTarget == null &&
        (source == null || correction?.proposedText == null)) {
      throw ArgumentError('A book report needs a text correction');
    }
    const fit = DirectErrorReport.fitDisplayField;
    return DirectErrorReport(
      schemaVersion: DirectErrorReport.currentSchemaVersion,
      reportKind: linkTarget != null
          ? DirectErrorReportKind.linkTarget
          : DirectErrorReportKind.textCorrection,
      correction: correction,
      linkTarget: linkTarget,
      location: ReportLocation(
        lineIndex: linkTarget != null
            ? ((linkTarget.context['sourceLines'] as Map)['first'] as int) - 1
            : source?.lineIndex,
        bookId: linkTarget != null
            ? (linkTarget.context['sourceBook'] as Map)['id'] as int?
            : source?.bookId,
        libraryBuildId: normalizedLibraryVersion == 'unknown'
            ? null
            : normalizedLibraryVersion,
        heRef: linkTarget != null
            ? linkTarget.context['sourceReference'] as String?
            : source?.heRef,
      ),
      client: ReportClientInfo(
        appVersion: ErrorLogFile.appVersion,
        platform: Platform.operatingSystem,
      ),
      id: '${DateTime.now().microsecondsSinceEpoch}-${widgetHash(bookTitle, currentRef, reportData.selectedText)}',
      senderEmail: senderEmail,
      // שדות התצוגה מקוצרים כאן, לפני ה-digest: האתר דוחה חריגה ב-v2.
      subject: fit(
        ReportMessages.reportSubject(bookTitle),
        DirectErrorReport.maxSubjectLength,
      ),
      bookTitle: fit(bookTitle, DirectErrorReport.maxTitleOrRefLength),
      currentRef: fit(currentRef, DirectErrorReport.maxTitleOrRefLength),
      lineNumber: lineNumber,
      // שדות חופשיים; surrogate בודד היה פוסל את ה-digest של הדיווח כולו.
      selectedText: fit(
        replaceLoneSurrogates(reportData.selectedText),
        DirectErrorReport.maxSelectedTextLength,
      ),
      errorDetails: replaceLoneSurrogates(reportData.errorDetails),
      contextText: fit(
        replaceLoneSurrogates(contextText),
        DirectErrorReport.maxContextTextLength,
      ),
      filePath: bookDetails['נתיב הקובץ'] ?? '',
      sourceFolder: bookDetails['תיקיית המקור'] ?? '',
      libraryVersion: normalizedLibraryVersion,
      createdAt: createdAt ?? DateTime.now().toUtc(),
    );
  }

  static Future<void> showDirectReportDetailsDialog(
    BuildContext context, {
    required String title,
    required DirectErrorReport report,
  }) async {
    await showSingleActionDialog(
      context: context,
      title: reportText(context, title),
      icon: FluentIcons.document_text_24_regular,
      size: AppDialogSize.medium,
      confirmText: reportText(context, 'סגור'),
      customContent: reportDialogBuilder(
        context,
        (_) => _DirectReportDetails(report: report),
      )(context),
    );
  }

  static Future<bool> handleDirectReport(
    BuildContext context,
    DirectErrorReport reportData,
  ) async {
    try {
      final reportService = DirectErrorReportService();
      final result = await runWithBlockingProgress(
        context: context,
        title: reportText(context, ReportMessages.sendingTitle),
        message: reportText(context, ReportMessages.sending),
        task: () => reportService.submitReport(reportData),
      );

      if (!context.mounted) {
        return result.isSent || result.isQueued;
      }

      if (result.isSent) {
        if (result.isDuplicate || result.correctionNotSupported) {
          UiSnack.show(reportFeedbackText(context, result.message));
        } else {
          await showDirectReportDetailsDialog(
            context,
            title: reportText(context, ReportMessages.sentSuccessTitle),
            report: reportData,
          );
        }
      } else if (result.isQueued) {
        UiSnack.show(reportFeedbackText(context, result.message));
      } else {
        UiSnack.showError(reportFeedbackText(context, result.message));
      }
      return result.isSent || result.isQueued;
    } catch (e) {
      debugPrint('Direct report error: $e');
      if (context.mounted) {
        UiSnack.showError(
          reportText(
            context,
            'שגיאה בשליחת הדיווח: {error}',
            args: {'error': e},
          ),
        );
      }
      return false;
    }
  }

  /// שומר את הדיווח בתור לשליחה מאוחרת.
  static Future<bool> queueReportForLater(
    BuildContext context,
    ReportedErrorData reportData,
    String bookTitle,
    String currentRef,
    Map<String, String> bookDetails,
    int lineNumber,
    String contextText,
    String libraryVersion, {
    ReportSourceSnapshot? source,
    String? reportId,
    DateTime? createdAt,
    Future<bool> Function()? verifySource,
  }) async {
    if (verifySource != null && !await verifySource()) {
      throw StateError('The source changed before queueing.');
    }
    if (!context.mounted) return false;
    var senderEmail = reportData.senderEmail;
    if (senderEmail == null) {
      senderEmail = await ensureSenderEmail(context);
      if (senderEmail == null) return false;
      if (verifySource != null && !await verifySource()) {
        throw StateError('The source changed before queueing.');
      }
    }
    final directReport = buildDirectReport(
      senderEmail: senderEmail,
      reportData: reportData,
      bookTitle: bookTitle,
      currentRef: currentRef,
      bookDetails: bookDetails,
      lineNumber: lineNumber,
      contextText: contextText,
      libraryVersion: libraryVersion,
      source: source,
      createdAt: createdAt,
    );

    final reportService = DirectErrorReportService();
    await reportService.queueReport(
      reportId == null ? directReport : directReport.withId(reportId),
      queueType: DirectErrorReportQueueType.manual,
    );
    final count = await reportService.getPendingReportsCount();
    if (context.mounted) {
      UiSnack.show(
        reportText(
          context,
          'הדיווח נשמר להמשך. יש כרגע {count} דיווחים ממתינים בתור, וניתן לנהל את הדיווחים השמורים בהגדרות.',
          args: {'count': count},
        ),
      );
    }
    return true;
  }

  /// Show error report dialog for text book
  ///
  /// This is a shared helper to avoid code duplication across different views.
  ///
  /// Parameters:
  /// - [context]: BuildContext for showing the dialog
  /// - [selectedText]: The text selected by the user
  /// - [state]: מצב הטקסט, או null במשטח ללא `TextBookBloc` (חלונית ה-PDF).
  ///   כשהוא null חובה לספק [reportBook] — הוא מזהה את הספר המדווח.
  /// - [fontSize]: Font size to use in the dialog
  /// - [bookTitle]: Title of the book
  /// - [savedSelectedIndex]: Optional saved selected index (can be int or ValueNotifier of int)
  /// - [reportContent]: Optional content override for reports that target a secondary text
  /// - [reportBook]: Optional book override for reports that target a secondary text
  /// - [reportLine]: השורה הגולמית ב-[savedSelectedIndex] כש-[reportContent] אינו
  ///   הספר כולו (מפרש); בלעדיה אין מסלול הצעת תיקון.
  /// - [reportNote]: טקסט תצוגה של הערת שוליים ומיקומה. הצעת תיקון לא תחול
  ///   בטעות על שורת האב, ולכן אין לה טופס דיווח.
  /// - [renderedSelection]: טווח פעיל בתצוגה לאימות מול מקור של ספריא.
  static Future<void> showErrorReportDialog({
    required BuildContext context,
    required String selectedText,
    required TextBookLoaded? state,
    required double fontSize,
    required String bookTitle,
    int? savedSelectedIndex,
    List<String>? reportContent,
    TextBook? reportBook,
    String? reportLine,
    String? reportNote,
    ({RenderedLineSelection selection, RenderSettings settings})?
    renderedSelection,
  }) async {
    final effectiveContent = resolveReportContent(
      state: state,
      reportContent: reportContent,
    );
    final effectiveBook = resolveReportBook(
      state: state,
      reportBook: reportBook,
    );
    if (effectiveBook == null) {
      UiSnack.showError(
        reportText(context, ReportMessages.cannotIdentifyReportedBook),
      );
      return;
    }

    // קבלת מספר השורה הנוכחי
    int? currentLineNumber;

    // אם יש savedSelectedIndex, נשתמש בו
    currentLineNumber = savedSelectedIndex;

    // אם אין savedSelectedIndex, נשתמש ב-state
    currentLineNumber ??=
        state?.selectedIndex ??
        (state != null && state.visibleIndices.isNotEmpty
            ? state.visibleIndices.first
            : 0);

    final resolvedSelectedText = resolveReportTargetText(
      content: effectiveContent,
      selectedText: selectedText,
      preferredLineNumber: currentLineNumber,
      reportNote: reportNote,
    );
    // הצעת תיקון נבנית רק על השורה הגולמית מה-DB, לא על הטקסט המעובד שהוצג.
    // הערת שוליים אינה שורה במאגר, ואסור שתהפוך לתיקון של שורת האב.
    final source = reportNote != null
        ? null
        : await resolveReportSource(
            book: effectiveBook,
            lineIndex: currentLineNumber,
            content: effectiveContent,
            reportLine: reportLine,
          );
    if (!context.mounted) return;
    // בלי שורת מקור אין טופס. לתיקון עצמי באתר מספיק לדעת את מקור הספר.
    if (source == null) {
      final sourceName = isOffline
          ? null
          : await BookDetailsService().getBookSourceName(effectiveBook);
      if (!context.mounted) return;
      final message = reportText(
        context,
        ReportMessages.correctionUnavailable,
      );
      final window = AppWindowKeys.of(context);
      if (offersDictaSelfEdit(sourceName)) {
        final cannotOpen = reportText(
          context,
          ReportMessages.cannotOpenEditPage,
        );
        UiSnack.showWithAction(
          message: message,
          actionLabel: reportText(
            context,
            'לחץ כאן על מנת לתקן את הספר בעצמך',
          ),
          onAction: () async {
            final opened = await launchDictaEditPage(
              bookTitle,
              selectedText: resolvedSelectedText,
            );
            if (!opened) UiSnack.showError(cannotOpen, window: window);
          },
          window: window,
          actionPlacement: UiSnackActionPlacement.belowMessage,
          duration: const Duration(seconds: 10),
          icon: FluentIcons.edit_24_regular,
        );
      } else {
        UiSnack.showError(message, window: window);
      }
      return;
    }
    final bookDetails = await BookDetailsService().getBookDetails(
      effectiveBook,
    );
    if (!context.mounted) return;
    final directReportTargetLabel = resolveDirectReportTargetLabel(
      bookDetails['תיקיית המקור'],
    );
    final isDictaSource = isDictaSourceFolder(bookDetails['תיקיית המקור']);
    final isSefariaSource = isSefariaSourceFolder(bookDetails['תיקיית המקור']);

    final lineIndex = currentLineNumber;

    // Freeze all routing and source data before opening the form. A draft must
    // not pick up a different open book or a new library build on restoration.
    final exact = isSefariaSource && renderedSelection != null
        ? projectCorrectionSelection(
            originalLine: source.originalLine,
            selection: renderedSelection.selection,
            settings: renderedSelection.settings,
          )
        : null;
    final correctionTemplate = isSefariaSource && renderedSelection != null
        ? exact?.correction ??
              TextCorrection.wholeLine(originalLine: source.originalLine)
        : buildCorrectionTemplate(source.originalLine, selectedText);
    final display = exact?.display;
    final displayedText = display == null
        ? resolvedSelectedText
        : display.text.substring(display.start, display.end);
    final contextText = !isSefariaSource
        ? sanitizeReportText(
            resolveSelectionContext(
              content: effectiveContent,
              selectedText: displayedText,
              preferredLineNumber: lineIndex,
            ).contextText,
          )
        : display == null
        ? sanitizeReportText(source.originalLine)
        : buildContextAroundSelection(display.text, display.start, display.end);
    final target = <String, dynamic>{
      'bookTitle': bookTitle,
      'selectedText': displayedText,
      'fontSize': fontSize,
      'lineNumber': lineIndex + 1,
      'directReportTargetLabel': directReportTargetLabel,
      'isDictaSource': isDictaSource,
      'isSefariaSource': isSefariaSource,
      'correctionTemplate': correctionTemplate.toJson(),
      'contextText': contextText,
      'currentRef': await resolveReportRef(source, effectiveBook),
      'libraryVersion': await DataCollectionService().readLibraryVersion(),
      'bookDetails': bookDetails,
      'source': {
        'bookId': source.bookId,
        'lineIndex': source.lineIndex,
        'heRef': source.heRef,
        'originalLine': source.originalLine,
      },
    };
    if (context.mounted) await _showFrozenReportDialog(context, target);
  }

  /// A link proposal has its own transport kind and goes to Otzaria review.
  /// The source book's origin remains unchanged, including Sefaria/Dicta.
  static Future<void> showLinkTargetReportDialog({
    required BuildContext context,
    required LinkTargetReportContext linkContext,
    required double fontSize,
  }) async {
    final capturedAt = DateTime.now().toUtc();
    final sourceLabel = reportText(context, 'מקור הקישור');
    final linkedTextLabel = reportText(context, 'תווית הקישור');
    final targetLabel = reportText(context, 'היעד הנוכחי');
    final readerLabel = reportText(context, 'הקורא שממנו נפתח הדיווח');
    final book = linkContext.sourceBook;
    final attachedPath = AttachedLibraryRegistry.instance.pathFor(book.source);
    final version = book.source.isOfficial || attachedPath != null
        ? DataCollectionService().readLibraryVersion(databasePath: attachedPath)
        : Future.value('unknown');
    final id = book.id;
    ResolvedDbBookRecord? resolvedBook;
    if (id != null) {
      try {
        resolvedBook = await BookDatabaseResolver.resolveBookById(
          id,
          source: book.source,
        );
      } catch (error) {
        debugPrint('Link report source metadata unavailable: $error');
      }
    }
    final matches =
        resolvedBook != null &&
        resolvedBook.book.title == book.title &&
        (book.categoryId == null ||
            resolvedBook.book.categoryId == book.categoryId);
    var currentRef = linkContext.sourceReference;
    if (currentRef.isEmpty && matches && book.versionTitle == null) {
      try {
        final toc = await readBookTocTree(resolvedBook);
        final first = refFromTocList(linkContext.sourceLineIndex, toc);
        final last = refFromTocList(linkContext.sourceLastLineIndex, toc);
        currentRef = first == last ? first : '$first — $last';
      } catch (error) {
        // The captured book identity and exact text-line range are still
        // available. Do not guess a reference from another open book.
        debugPrint('Link report source reference unavailable: $error');
      }
    }
    final bookDetails = book.source.isOfficial && matches
        ? await BookDetailsService().getBookDetails(book)
        : <String, String>{
            'נתיב הקובץ': book.filePath ?? '',
            'תיקיית המקור': book.source.wireKey,
          };
    final line = linkContext.sourceLine;
    final resolvedSource = line == null
        ? null
        : await resolveReportSource(
            book: book,
            lineIndex: linkContext.sourceLineIndex,
            content: const [],
            reportLine: line,
          );
    final source = book.id == null || resolvedSource?.bookId == book.id
        ? resolvedSource
        : null;
    final libraryVersion = await version;
    final captured = linkContext.data;
    // בקישור חסר (#7372) אין ספר יעד, והדיווח נשאר אצל אוצריא.
    final targetBook = captured['targetBook'] as Map<String, dynamic>?;
    final targetFolder = targetBook == null
        ? null
        : await resolveLinkTargetSourceFolder(targetBook);
    if (!context.mounted) return;
    final sourceDescription = [
      book.title,
      if (currentRef.isNotEmpty) currentRef,
    ].join(', ');
    final missing = linkContext.isMissingLink;
    final details = [
      '$sourceLabel: $sourceDescription',
      if (missing)
        '${reportText(context, 'הטקסט שסומן')}: ${linkContext.linkedText}'
      else ...[
        '$linkedTextLabel: ${linkContext.linkedText}',
        '$targetLabel: ${linkContext.targetReference}',
      ],
    ].join('\n');
    final target = <String, dynamic>{
      'capturedAt': capturedAt.toIso8601String(),
      'bookTitle': book.title,
      'selectedText': linkContext.linkedText,
      'fontSize': fontSize,
      'lineNumber': linkContext.sourceLineIndex + 1,
      'directReportTargetLabel': _otzariaDirectReportTarget,
      'isDictaSource': isDictaSourceFolder(bookDetails['תיקיית המקור']),
      'isSefariaSource': isSefariaSourceFolder(bookDetails['תיקיית המקור']),
      'correctionTemplate': null,
      'initialDetails': details,
      'reportKind': DirectErrorReportKind.linkTarget.apiName,
      'linkContext': {
        ...captured,
        'sourceReference': currentRef,
        if (targetBook != null && targetFolder != null)
          'targetBook': {...targetBook, 'sourceFolder': targetFolder},
      },
      'contextText': [
        '$sourceLabel: $sourceDescription',
        if (!missing) '$targetLabel: ${linkContext.targetReference}',
        if (linkContext.readerReference case final reader?)
          '$readerLabel: $reader',
        if (line != null) sanitizeReportText(line),
      ].join('\n\n'),
      'currentRef': currentRef,
      'libraryVersion': libraryVersion,
      'bookDetails': bookDetails,
      'source': source == null
          ? null
          : {
              'bookId': source.bookId,
              'lineIndex': source.lineIndex,
              'heRef': source.heRef,
              'originalLine': source.originalLine,
            },
    };
    await _showFrozenReportDialog(context, target);
  }

  /// The text provider of the target book, in the form of the source's
  /// 'תיקיית המקור', so the website can send a link of Sefaria to Sefaria
  /// (#8507). Only an official library book; unknown stays null (Otzaria).
  static Future<String?> resolveLinkTargetSourceFolder(
    Map<String, dynamic> targetBook,
  ) async {
    final id = targetBook['id'];
    final title = targetBook['title'];
    if (targetBook['source'] != BookSource.official.wireKey ||
        id is! int ||
        title is! String) {
      return null;
    }
    final ResolvedDbBookRecord? resolved;
    try {
      resolved = await BookDatabaseResolver.resolveBookById(id);
    } catch (error) {
      debugPrint('Link report target metadata unavailable: $error');
      return null;
    }
    if (resolved == null || resolved.book.title != title) return null;
    final name = (await readBookSourceName(
      TextBook(id: id, title: title, categoryId: resolved.book.categoryId),
    ))?.trim();
    return name == null || name.isEmpty || name.length > 200 ? null : name;
  }

  static Future<void> resumeDraft(
    BuildContext context,
    ReportDraftRecord summary,
  ) async {
    final record = await ReportDraftStore.instance.read(summary.id);
    if (record == null || !context.mounted) return;
    final target = Map<String, dynamic>.from(record.payload['target'] as Map);
    await _showFrozenReportDialog(context, target, restored: record);
  }

  /// Only a single row is read, when resuming/submitting a structured draft.
  /// Unknown or changed source identity blocks submission; no retargeting.
  static Future<bool> draftSourceMatches(Map<String, dynamic> target) async {
    final source = target['source'];
    if (source is! Map) return false;
    try {
      final libraryVersion = await DataCollectionService().readLibraryVersion();
      if (libraryVersion != target['libraryVersion']) return false;
      final resolved = await BookDatabaseResolver.resolveBook(
        title: target['bookTitle'] as String,
        officialOnly: true,
      );
      if (resolved == null ||
          resolved.book.id != source['bookId'] ||
          resolved.book.isFileBacked) {
        return false;
      }
      final line = (await DbReadWorker.lines(
        SqliteDataProvider.instance.dbPath,
        source['bookId'] as int,
        source['lineIndex'] as int,
        source['lineIndex'] as int,
      )).firstOrNull;
      return line != null &&
          line.content == source['originalLine'] &&
          line.heRef == source['heRef'];
    } catch (error) {
      debugPrint('Draft source verification failed: $error');
      return false;
    }
  }

  static Future<void> _showFrozenReportDialog(
    BuildContext context,
    Map<String, dynamic> target, {
    ReportDraftRecord? restored,
  }) async {
    Map<String, dynamic>? linkContext;
    if (target.containsKey('linkContext') ||
        target['reportKind'] == DirectErrorReportKind.linkTarget.apiName) {
      try {
        linkContext = LinkTargetReportContext.restoreDraftContext(target);
        target = {
          ...target,
          'reportKind': DirectErrorReportKind.linkTarget.apiName,
          'linkContext': linkContext,
          'directReportTargetLabel': _otzariaDirectReportTarget,
          'correctionTemplate': null,
        };
      } catch (error) {
        debugPrint('Invalid saved link context: $error');
        UiSnack.showError(
          reportText(
            context,
            restored == null
                ? ReportMessages.linkContextUnavailable
                : ReportMessages.linkDraftInvalid,
          ),
        );
        return;
      }
    } else if (target['reportKind'] != null) {
      UiSnack.showError(reportText(context, ReportMessages.linkDraftInvalid));
      return;
    }
    final restoredForm = restored?.payload['form'] as Map?;
    // מצב דיווח חופשי נשמר גם אם הייתה תבנית או הצעה שלא נבחרה לשליחה.
    final template = restoredForm?['mode'] == 'freeText'
        ? null
        : TextCorrection.fromJson(target['correctionTemplate']);
    var selectedText = target['selectedText'] as String;
    if (restoredForm != null && template == null && linkContext == null) {
      final quote = target['selectionSource'] as String? ?? selectedText;
      final start = restoredForm['selectionStart'];
      final end = restoredForm['selectionEnd'];
      if (start is int &&
          end is int &&
          start >= 0 &&
          start < end &&
          end <= quote.length) {
        final passage = quote.substring(start, end);
        if (!hasLoneSurrogate(passage)) selectedText = passage;
      }
    }
    final initialForm = <String, dynamic>{
      'mode': linkContext != null ? 'linkTarget' : 'correction',
      if (linkContext != null) 'proposedTarget': '',
      'details': '',
      'proposedText': template?.target ?? '',
      'proposalMode': 'replace',
    };
    final draft = BookReportDraftCubit(
      target: target,
      initialForm: initialForm,
      restored: restored,
    );
    // A seed is an edit of the empty form, so closing the dialog saves it.
    // A restored draft (including empty details) always wins in full.
    if (restored == null) {
      final details = target['initialDetails'];
      if (details is String) {
        draft.updateForm({...initialForm, 'details': details});
      }
    }
    final rawSource = target['source'] as Map?;
    final source = rawSource == null
        ? null
        : ReportSourceSnapshot(
            bookId: rawSource['bookId'] as int,
            lineIndex: rawSource['lineIndex'] as int,
            heRef: rawSource['heRef'] as String?,
            originalLine: rawSource['originalLine'] as String,
          );
    final createdAt = linkContext == null
        ? null
        : DateTime.tryParse(target['capturedAt'] as String? ?? '') ??
              restored?.createdAt.toUtc();
    final sourceChanged =
        restored != null &&
        template != null &&
        !await draftSourceMatches(target);
    DirectErrorReport build(ReportedErrorData data) => buildDirectReport(
      senderEmail: data.senderEmail!,
      reportData: data,
      bookTitle: target['bookTitle'] as String,
      currentRef: target['currentRef'] as String,
      bookDetails: Map<String, String>.from(target['bookDetails'] as Map),
      lineNumber: target['lineNumber'] as int,
      contextText: target['contextText'] as String,
      libraryVersion: target['libraryVersion'] as String,
      source: source,
      createdAt: createdAt,
    ).withId(draft.reportId);
    if (!context.mounted) {
      await draft.close();
      return;
    }
    try {
      final result = await showDialogUntilTornDown<ReportDialogResult>(
        context: context,
        builder: reportDialogBuilder(
          context,
          (_) => TabbedReportDialog(
            selectedText: selectedText,
            fontSize: (target['fontSize'] as num).toDouble(),
            bookTitle: target['bookTitle'] as String,
            currentLineNumber: target['lineNumber'] as int,
            directReportTargetLabel:
                target['directReportTargetLabel'] as String,
            isDictaSource: target['isDictaSource'] == true,
            isSefariaSource: target['isSefariaSource'] == true,
            correctionTemplate: template,
            linkContext: linkContext,
            draft: draft,
            sourceChanged: sourceChanged,
            validateBeforeSubmit: (data) async {
              final unavailableMessage = reportText(
                context,
                'מקור הספר השתנה או אינו זמין. אפשר לשמור את הטיוטה ולהתחיל דיווח חדש מהספר המעודכן.',
              );
              final tooLargeMessage = reportText(
                context,
                'הדיווח גדול מדי לשליחה. יש לקצר את הפירוט או את ההצעה; הטקסט לא ייחתך.',
              );
              if (data.correction != null &&
                  !await draftSourceMatches(target)) {
                return unavailableMessage;
              }
              return build(data).exceedsApiBodyLimit ? tooLargeMessage : null;
            },
          ),
        ),
      );
      if (result == null || !context.mounted) return;
      final data = result.data;
      // הטופס נשמר כטיוטה לפני השליחה כדי שיהיה אפשר לחזור אליו אם היא נכשלה.
      bool completed;
      if (result.action == ErrorReportAction.sendDirect) {
        if (data.correction != null && !await draftSourceMatches(target)) {
          throw StateError('The source changed before delivery.');
        }
        if (!context.mounted) return;
        completed = await handleDirectReport(context, build(data));
      } else {
        completed = await queueReportForLater(
          context,
          data,
          target['bookTitle'] as String,
          target['currentRef'] as String,
          Map<String, String>.from(target['bookDetails'] as Map),
          target['lineNumber'] as int,
          target['contextText'] as String,
          target['libraryVersion'] as String,
          source: source,
          reportId: draft.reportId,
          createdAt: createdAt,
          verifySource: data.correction == null
              ? null
              : () => draftSourceMatches(target),
        );
      }
      if (completed) await draft.complete();
    } catch (error, stack) {
      debugPrint('Book report failed: $error\n$stack');
      if (context.mounted) {
        UiSnack.showError(
          reportText(
            context,
            'הפעולה לא הושלמה. הטיוטה נשמרה וניתן לפתוח אותה בהגדרות.',
          ),
        );
      }
    } finally {
      await draft.close();
    }
  }
}

String widgetHash(String bookTitle, String currentRef, String selectedText) {
  final normalized = '$bookTitle|$currentRef|$selectedText';
  return normalized.hashCode.abs().toString();
}

/// טופס דיווח על טעות בספר.
class TabbedReportDialog extends StatefulWidget {
  final String selectedText;
  final double fontSize;
  final String bookTitle;
  final int currentLineNumber;
  final String directReportTargetLabel;
  final bool isDictaSource;
  final bool isSefariaSource;
  final TextCorrection? correctionTemplate;
  final Map<String, dynamic>? linkContext;
  final BookReportDraftCubit? draft;
  final bool sourceChanged;
  final Future<String?> Function(ReportedErrorData data)? validateBeforeSubmit;

  const TabbedReportDialog({
    super.key,
    required this.selectedText,
    required this.fontSize,
    required this.bookTitle,
    required this.currentLineNumber,
    required this.directReportTargetLabel,
    this.isDictaSource = false,
    this.isSefariaSource = false,
    this.correctionTemplate,
    this.linkContext,
    this.draft,
    this.sourceChanged = false,
    this.validateBeforeSubmit,
  });

  @override
  State<TabbedReportDialog> createState() => _TabbedReportDialogState();
}

/// הגובה שבו טופס הצעת התיקון נכנס כמעט בלי גלילה.
const double _comfortableReportDialogHeight = 660;

/// טופס בלי עורך תיקון (הצעת יעד לקישור, או טיוטה ישנה בלי הצעת תיקון) קצר;
/// הגובה קבוע כדי שלא ישתנה בזמן הקלדה.
const double _compactReportDialogHeight = 600;

/// הצעת יעד לקישור כוללת גם שדה הסבר ושדה אימייל חובה; בגובה הקומפקטי שדה
/// האימייל נשאר מתחת לקפל ונראה כאילו חסר בטופס.
const double _linkTargetReportDialogHeight = 720;

const _linkReportRecipientNotice =
    'דיווח על קישור עשוי להישלח לספריא לפי מקורות הקישור. בשליחה לספריא תועבר גם כתובת השולח.';

class _TabbedReportDialogState extends State<TabbedReportDialog> {
  bool _leaving = false;
  final ValueNotifier<bool> _regularTabDirty = ValueNotifier(false);

  @override
  void dispose() {
    _regularTabDirty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // חישוב גובה זמין בפועל (ללא שורת המשימות ואזורים מוגנים אחרים)
    final mediaQuery = MediaQuery.of(context);
    final availableHeight =
        mediaQuery.size.height -
        mediaQuery.padding.top -
        mediaQuery.padding.bottom;

    // בחלון צר הדיאלוג במסך מלא (DD-16), והגובה כאן חל רק בחלון רחב.
    final height = widget.linkContext != null
        ? math.min(availableHeight, _linkTargetReportDialogHeight)
        : widget.correctionTemplate == null
        ? math.min(availableHeight, _compactReportDialogHeight)
        // במסך נמוך 70% חותך את הטופס; המסגרת מגבילה לגובה החלון.
        : math.max(
            availableHeight * 0.7,
            math.min(availableHeight, _comfortableReportDialogHeight),
          );

    return AppDialogFrame(
      icon: OtzariaIcons.book_exclamation_24_regular,
      title: context.settingsText(
        widget.linkContext == null
            ? 'דיווח על טעות בספר'
            : _isMissingLinkContext(widget.linkContext!)
            ? 'דיווח על קישור חסר'
            : 'הצעת יעד מדויק לקישור',
      ),
      subtitle: widget.bookTitle,
      subtitleMaxLines: 1,
      size: AppDialogSize.large,
      height: height,
      padding: EdgeInsets.zero,
      closeEnabled: !_leaving,
      isDirty: widget.draft == null ? _regularTabDirty : null,
      confirmDiscard: confirmDiscardChanges,
      onDismissRequest: widget.draft == null ? null : _leave,
      child: AbsorbPointer(
        absorbing: _leaving,
        child: ExcludeFocus(
          excluding: _leaving,
          child: _buildRegularReportTab(),
        ),
      ),
    );
  }

  Widget _buildRegularReportTab() {
    return RegularReportTab(
      selectedText: widget.selectedText,
      fontSize: widget.fontSize,
      directReportTargetLabel: widget.directReportTargetLabel,
      bookTitle: widget.bookTitle,
      isDictaSource: widget.isDictaSource,
      isSefariaSource: widget.isSefariaSource,
      correctionTemplate: widget.correctionTemplate,
      linkContext: widget.linkContext,
      initialForm: widget.draft?.state.form,
      sourceChanged: widget.sourceChanged,
      onDraftChanged: widget.draft?.updateForm,
      onDiscard: widget.draft == null ? null : _discard,
      validateBeforeSubmit: widget.validateBeforeSubmit,
      onActionSelected: (action, reportData) =>
          _leave(ReportDialogResult(action, reportData)),
      onCancel: _requestLeave,
      // מעבר לתיקון עצמי באתר שומר טיוטה ונסגר בלי שאלת השלכה.
      onHandOff: _leave,
      onDirtyChanged: (dirty) => _regularTabDirty.value = dirty,
    );
  }

  void _requestLeave() {
    if (_leaving) return;
    if (widget.draft == null) {
      Navigator.of(context).maybePop();
    } else {
      _leave();
    }
  }

  Future<void> _leave([ReportDialogResult? result]) async {
    if (_leaving) return;
    setState(() => _leaving = true);
    try {
      await widget.draft?.flush();
      if (!mounted) return;
      // טיוטה שנשמרה נפתחת שוב רק מההגדרות; בלי ההודעה אין דרך לדעת שהיא שם.
      final keptDraft = result == null && (widget.draft?.hasContent ?? false);
      final savedText = context.settingsText(
        ReportMessages.bookReportDraftSaved,
      );
      Navigator.of(context).pop(result);
      if (keptDraft) UiSnack.showSuccess(savedText);
    } catch (_) {
      if (mounted) {
        UiSnack.showError(
          context.settingsText(
            'שמירת הטיוטה נכשלה. התוכן עדיין בטופס; נסו שוב.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _discard() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    try {
      await widget.draft?.complete();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        UiSnack.showError(context.settingsText('השלכת הטיוטה נכשלה. נסו שוב.'));
      }
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }
}

/// Regular report tab widget
class RegularReportTab extends StatefulWidget {
  final String selectedText;
  final double fontSize;
  final String directReportTargetLabel;
  final String bookTitle;
  final bool isDictaSource;

  /// ספריא מבקשת טקסט שגוי ומתוקן בלבד; הטופס מציג לה הנחיות דיווח.
  final bool isSefariaSource;

  /// השורה הגולמית (ובחירה אם אותרה). null שלא בהצעת יעד לקישור = טיוטה ישנה
  /// בלי הצעת תיקון, שאי אפשר לשלוח.
  final TextCorrection? correctionTemplate;
  final Map<String, dynamic>? linkContext;

  /// שגיאה חוסמת לפני שמירה/שליחה ישירה; הדיאלוג נשאר פתוח עם מה שהוקלד.
  final Future<String?> Function(ReportedErrorData data)? validateBeforeSubmit;
  final void Function(ErrorReportAction, ReportedErrorData) onActionSelected;
  final VoidCallback onCancel;
  final VoidCallback? onDiscard;
  final Map<String, dynamic>? initialForm;
  final ValueChanged<Map<String, dynamic>>? onDraftChanged;
  final bool sourceChanged;

  /// סוגר את הטופס אחרי שהמשתמש עבר לתקן בעצמו באתר דיקטה, בלי לשאול על
  /// טקסט שהוקלד. null: [onCancel].
  final VoidCallback? onHandOff;

  /// מדווח אם יש בטופס טקסט או הצעת תיקון שיאבדו בסגירה.
  final ValueChanged<bool>? onDirtyChanged;

  const RegularReportTab({
    super.key,
    required this.selectedText,
    required this.fontSize,
    required this.directReportTargetLabel,
    this.bookTitle = '',
    this.isDictaSource = false,
    this.isSefariaSource = false,
    this.correctionTemplate,
    this.linkContext,
    this.validateBeforeSubmit,
    required this.onActionSelected,
    required this.onCancel,
    this.onDiscard,
    this.initialForm,
    this.onDraftChanged,
    this.sourceChanged = false,
    this.onHandOff,
    this.onDirtyChanged,
  });

  @override
  State<RegularReportTab> createState() => _RegularReportTabState();
}

const String _sendShortcut = 'ctrl+enter';

/// "קישור חסר כאן": בהקשר אין קישור קיים (חוזה §2.6.1).
bool _isMissingLinkContext(Map<String, dynamic> context) =>
    !context.containsKey('targetBook');

/// מה המשתמש מדווח על קישור (#7976), כשדה `link_problem` בדיווח (חוזה §2.6.1).
/// רק בהגדרת היעד הנכון נדרש יעד.
enum LinkProblem {
  notALink(LinkTargetReportData.notALink, 'זה לא קישור'),
  wrongTarget(LinkTargetReportData.wrongTarget, 'קישור לא נכון'),
  correctTarget(LinkTargetReportData.target, 'הגדרת היעד הנכון'),

  /// "קישור חסר כאן" (#7372): אין קישור, ולכן אין בחירה; היעד רשות.
  missingLink(LinkTargetReportData.missingLink, 'קישור חסר כאן');

  const LinkProblem(this.apiName, this.label);

  final String apiName;
  final String label;

  /// יש שדה יעד: חובה בהגדרת היעד הנכון, רשות בקישור חסר.
  bool get asksTarget => this == correctTarget || this == missingLink;

  /// הדיווח המובנה: יעד נשלח רק כשיש שדה יעד (בקישור חסר רק אם נכתב).
  LinkTargetReportData data(Map<String, dynamic> context, String typed) =>
      LinkTargetReportData(
        context: context,
        linkProblem: apiName,
        proposedTarget: switch (this) {
          correctTarget => typed,
          missingLink when typed.trim().isNotEmpty => typed,
          _ => null,
        },
      );

  static LinkProblem of(LinkTargetReportData data) => values.firstWhere(
    (problem) => problem.apiName == data.linkProblem,
    orElse: () => correctTarget,
  );
}

/// בורר [LinkProblem], בחלון הדיווח ובעריכת דיווח שמור.
class LinkProblemChoice extends StatelessWidget {
  const LinkProblemChoice({
    super.key = const ValueKey('link-problem-choice'),
    required this.value,
    required this.onChanged,
  });

  final LinkProblem value;
  final ValueChanged<LinkProblem> onChanged;

  @override
  Widget build(BuildContext context) => AppSegmentedControl<LinkProblem>(
    options: [
      SegmentOption(
        value: LinkProblem.notALink,
        label: context.settingsText(LinkProblem.notALink.label),
        icon: FluentIcons.link_dismiss_24_regular,
      ),
      SegmentOption(
        value: LinkProblem.wrongTarget,
        label: context.settingsText(LinkProblem.wrongTarget.label),
        icon: FluentIcons.warning_24_regular,
      ),
      SegmentOption(
        value: LinkProblem.correctTarget,
        label: context.settingsText(LinkProblem.correctTarget.label),
        icon: FluentIcons.link_edit_24_regular,
      ),
    ],
    currentValue: value,
    expandToFillWidth: true,
    twoRowsWhenClipped: true,
    onChanged: onChanged,
  );
}

class _RegularReportTabState extends State<RegularReportTab> {
  bool _isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  final TextEditingController _detailsController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _targetController = TextEditingController();
  final _emailKey = GlobalKey<ReportSenderEmailFieldState>();
  late String _editorText;
  late ProposalMode _proposalMode;
  late LinkProblem _linkProblem;
  TextCorrectionDraft? _draft;
  bool _validating = false;

  bool get _isLinkTarget => widget.linkContext != null;

  bool get _isMissingLink =>
      _isLinkTarget && _isMissingLinkContext(widget.linkContext!);

  bool get _isCorrection => !_isLinkTarget && widget.correctionTemplate != null;

  bool get _validTarget =>
      _targetController.text.trim().isNotEmpty &&
      _targetController.text.length <=
          LinkTargetReportData.maxProposedTargetLength &&
      !hasLoneSurrogate(_targetController.text);

  bool get _hasDetails => _detailsController.text.trim().isNotEmpty;

  bool get _isDirty {
    final draft = _draft;
    final editedProposal =
        _isCorrection &&
        draft != null &&
        draft.correction.proposedText != widget.correctionTemplate?.target;
    return _hasDetails ||
        editedProposal ||
        (_isLinkTarget &&
            (_targetController.text.isNotEmpty ||
                (!_isMissingLink &&
                    _linkProblem != LinkProblem.correctTarget)));
  }

  void _reportDirty() => widget.onDirtyChanged?.call(_isDirty);

  bool get _canSubmit {
    if (_validating) return false;
    if (_isMissingLink) {
      return _targetController.text.length <=
              LinkTargetReportData.maxProposedTargetLength &&
          !hasLoneSurrogate(_targetController.text);
    }
    if (_isLinkTarget) {
      return _linkProblem != LinkProblem.correctTarget || _validTarget;
    }
    if (!_isCorrection || widget.sourceChanged) return false;
    final draft = _draft;
    return draft != null && draft.isValid && draft.hasProposal;
  }

  @override
  void initState() {
    super.initState();
    final form = widget.initialForm;
    _detailsController.text = form?['details'] as String? ?? '';
    _targetController.text = form?['proposedTarget'] as String? ?? '';
    _linkProblem = _isMissingLink
        ? LinkProblem.missingLink
        : LinkProblem.values.firstWhere(
            (problem) => problem.name == form?['linkProblem'],
            orElse: () => LinkProblem.correctTarget,
          );
    // לא נשמרת בטיוטה: טיוטה ישנה לא תדרוס כתובת שהשתנתה מאז בהגדרות.
    _emailController.text = _savedSenderEmail;
    _editorText =
        form?['proposedText'] as String? ??
        widget.correctionTemplate?.target ??
        '';
    _proposalMode = form?['proposalMode'] == 'delete'
        ? ProposalMode.delete
        : ProposalMode.replace;
    if (widget.correctionTemplate case final original?) {
      _draft = evaluateCorrectionDraft(
        original: original,
        mode: _proposalMode,
        editedText: _editorText,
      );
    }
  }

  @override
  void dispose() {
    _detailsController.dispose();
    _targetController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _submitValidated(
    ErrorReportAction action,
    ReportedErrorData data,
  ) async {
    if (_validating || !_canSubmit) return;
    if (!_ensureValidEmail()) return;
    setState(() => _validating = true);
    try {
      final error = await widget.validateBeforeSubmit?.call(data);
      if (!mounted) return;
      if (error != null) {
        UiSnack.showError(error);
        return;
      }
      final email = data.senderEmail!;
      if (email != _savedSenderEmail) {
        await Settings.setValue(
          SettingsRepository.keyErrorReportSenderEmail,
          email,
        );
        if (!mounted) return;
      }
      widget.onActionSelected(action, data);
    } finally {
      if (mounted) setState(() => _validating = false);
    }
  }

  Map<String, dynamic> get _form {
    if (!_isLinkTarget && !_isCorrection) {
      return {...?widget.initialForm, 'details': _detailsController.text};
    }
    return {
      'mode': _isLinkTarget ? 'linkTarget' : 'correction',
      if (_isLinkTarget) ...{
        'proposedTarget': _targetController.text,
        'linkProblem': _linkProblem.name,
      },
      'details': _detailsController.text,
      'proposedText': _editorText,
      'proposalMode': _proposalMode.name,
    };
  }

  void _draftChanged() {
    widget.onDraftChanged?.call(_form);
    _reportDirty();
  }

  void _handleDetailsChanged(String _) {
    if (mounted) {
      setState(() {});
      _draftChanged();
    }
  }

  /// פותח את עמוד התיקון העצמי באתר, ממוקד בקטע שנבחר, וסוגר את טופס הדיווח.
  Future<void> _openDictaSelfEdit() async {
    final opened = await launchDictaEditPage(
      widget.bookTitle,
      selectedText: widget.selectedText,
    );
    if (!mounted) return;
    if (opened) {
      // המשתמש עבר לתקן באתר — אין צורך בטופס הדיווח.
      (widget.onHandOff ?? widget.onCancel)();
    } else {
      UiSnack.showError(
        context.settingsText(ReportMessages.cannotOpenEditPage),
      );
    }
  }

  /// באנר בולט לספרי דיקטה במצב מחובר — תיקון עצמי במקום דיווח.
  Widget _buildDictaSelfEditBanner() {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.primaryContainer,
      borderRadius: AppTokens.borderRadiusAll,
      child: InkWell(
        onTap: _openDictaSelfEdit,
        borderRadius: AppTokens.borderRadiusAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                FluentIcons.edit_24_filled,
                color: colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.settingsText('לחץ כאן על מנת לתקן את הספר בעצמך'),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      context.settingsText(
                        'ספר זה מקורו בדיקטה — התיקון ייפתח באתר אוצריא ישירות בקטע שנבחר. לחילופין, ניתן להמשיך בדיווח רגיל.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                FluentIcons.open_24_regular,
                size: AppTokens.iconSM,
                color: colorScheme.onPrimaryContainer,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOfflineMode =
        Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;
    final showDictaSelfEdit =
        !_isLinkTarget && widget.isDictaSource && !isOfflineMode;

    return CallbackShortcuts(
      bindings: {
        for (final activator in ShortcutHelper.activatorsFromShortcut(
          _sendShortcut,
        ))
          activator: () {
            if (_canSubmit) _confirmAndSendDirect();
          },
      },
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_isLinkTarget || widget.isSefariaSource) ...[
                    Text(
                      context.settingsText(
                        _isLinkTarget ? _linkReportRecipientNotice : 'הדיווח יישלח לספריא. דווחו רק על טעות בטקסט עצמו (כתיב, הקלדה, מילה חסרה או מיותרת) — לא על פתיחת ראשי תיבות, מראי מקומות חסרים או עיצוב.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (widget.sourceChanged) ...[
                    Text(
                      context.settingsText(
                        'מקור הספר השתנה מאז שמירת הטיוטה. הצעת התיקון נשמרה לעיון בלבד; אפשר להתחיל דיווח חדש מהספר המעודכן.',
                      ),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_isLinkTarget)
                    _buildLinkTargetFields()
                  else if (_isCorrection)
                    TextCorrectionEditor(
                      original: widget.correctionTemplate!,
                      fontSize: widget.fontSize,
                      initialText: _editorText,
                      initialMode: _proposalMode,
                      onChanged: (draft) {
                        setState(() {
                          _draft = draft;
                          _editorText = draft.editedText ?? _editorText;
                          _proposalMode = draft.mode ?? _proposalMode;
                        });
                        _draftChanged();
                      },
                    )
                  else ...[
                    Text(
                      context.settingsText(
                        ReportMessages.correctionUnavailableForDraft,
                      ),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    // הקטע שעליו נכתבה הטיוטה, כדי שאפשר יהיה לאתר אותו ולדווח שוב.
                    if (widget.selectedText.trim().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      AppSelectionArea(
                        key: const ValueKey('report-draft-passage'),
                        child: Text(
                          widget.selectedText,
                          style: TextStyle(fontSize: widget.fontSize),
                        ),
                      ),
                    ],
                  ],
                  if (showDictaSelfEdit) ...[
                    const SizedBox(height: 12),
                    _buildDictaSelfEditBanner(),
                  ],
                  const SizedBox(height: 16),
                  RtlTextField(
                    key: const ValueKey('report-details-field'),
                    controller: _detailsController,
                    onChanged: _handleDetailsChanged,
                    minLines: 2,
                    maxLines: 6,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: _isDark(context)
                          ? Theme.of(
                              context,
                            ).colorScheme.surfaceContainerHighest
                          : AppSurfaces.card(context),
                      labelText: context.settingsText(
                        _isLinkTarget
                            ? 'הסבר להצעת היעד (רשות)'
                            : 'הסבר לתיקון (רשות)',
                      ),
                      hintText: context.settingsText(
                        _isLinkTarget
                            ? 'מה בקישור הנוכחי דורש שינוי?'
                            : 'מה לא תקין כאן? בלא פירוט לא נוכל לטפל',
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ReportSenderEmailField(
                    key: _emailKey,
                    controller: _emailController,
                    isRequired: true,
                    enabled: !_validating,
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: _buildActionButtons(),
          ),
        ],
      ),
    );
  }

  Widget _buildLinkTargetFields() {
    if (_isMissingLink) return _buildMissingLinkFields();
    final captured = widget.linkContext!;
    final source = captured['sourceBook'] as Map;
    final target = captured['targetBook'] as Map;
    final lines = captured['targetLines'] as Map;
    final first = lines['heRef'] as String?;
    final last = lines['heRefEnd'] as String?;
    final reference = first == null || first.isEmpty
        ? '${target['title']}, ${lines['first']}–${lines['last']}'
        : last == null || last == first
        ? first
        : '$first — $last';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.settingsText(ReportMessages.linkTargetReview)),
        if (_offline) ...[
          const SizedBox(height: AppTokens.spaceSM),
          Text(context.settingsText(ReportMessages.linkTargetOffline)),
        ],
        const SizedBox(height: AppTokens.spaceSM),
        _LinkDetailsCard(
          rows: [
            (
              'מקור הקישור',
              [
                source['title'] as String,
                if (captured['sourceReference'] case final String ref) ref,
              ].where((part) => part.isNotEmpty).join(', '),
            ),
            ('תווית הקישור', widget.selectedText),
            ('היעד הנוכחי', reference),
          ],
        ),
        const SizedBox(height: AppTokens.spaceMD),
        LinkProblemChoice(
          value: _linkProblem,
          onChanged: (problem) {
            setState(() => _linkProblem = problem);
            _draftChanged();
          },
        ),
        if (_linkProblem == LinkProblem.correctTarget) ...[
          const SizedBox(height: AppTokens.spaceMD),
          RtlTextField(
            key: const ValueKey('link-proposed-target-field'),
            controller: _targetController,
            onChanged: _handleDetailsChanged,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: context.settingsText('היעד המדויק המוצע (חובה)'),
              hintText: context.settingsText(
                'ציינו ספר, פרק או סימן ופסקה, או קישור לקטע המדויק',
              ),
              errorText: _targetController.text.isNotEmpty && !_validTarget
                  ? context.settingsText(ReportMessages.linkTargetRequired)
                  : null,
            ),
          ),
        ],
      ],
    );
  }

  /// "קישור חסר כאן" (#7372): הטקסט שסומן, ויעד מוצע רשות.
  Widget _buildMissingLinkFields() {
    final captured = widget.linkContext!;
    final source = captured['sourceBook'] as Map;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.settingsText(ReportMessages.missingLinkReview)),
        if (_offline) ...[
          const SizedBox(height: AppTokens.spaceSM),
          Text(context.settingsText(ReportMessages.linkTargetOffline)),
        ],
        const SizedBox(height: AppTokens.spaceSM),
        _LinkDetailsCard(
          rows: [
            (
              'מקום הקישור החסר',
              [
                source['title'] as String,
                if (captured['sourceReference'] case final String ref) ref,
              ].where((part) => part.isNotEmpty).join(', '),
            ),
            ('הטקסט שסומן', widget.selectedText),
          ],
        ),
        const SizedBox(height: AppTokens.spaceMD),
        RtlTextField(
          key: const ValueKey('link-proposed-target-field'),
          controller: _targetController,
          onChanged: _handleDetailsChanged,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: context.settingsText('לאן הקישור צריך להוביל (רשות)'),
            hintText: context.settingsText(
              'ציינו ספר, פרק או סימן ופסקה, או קישור לקטע המדויק',
            ),
          ),
        ),
      ],
    );
  }

  ReportedErrorData get _reportData => ReportedErrorData(
    selectedText: widget.selectedText,
    errorDetails: _isLinkTarget
        ? _detailsController.text
        : _detailsController.text.trim(),
    senderEmail: _emailController.text.trim(),
    correction: _isCorrection ? _draft?.correction : null,
    linkTarget: _isLinkTarget
        ? _linkProblem.data(widget.linkContext!, _targetController.text)
        : null,
  );

  bool get _offline =>
      Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;

  String get _savedSenderEmail =>
      Settings.getValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
      )?.trim() ??
      '';

  bool _ensureValidEmail() {
    final field = _emailKey.currentState;
    if (field == null) return false;
    if (field.validate()) return true;
    unawaited(Scrollable.ensureVisible(field.context));
    return false;
  }

  Future<void> _confirmAndSendDirect() async {
    final reportData = _reportData;
    if (_offline) {
      await _submitValidated(ErrorReportAction.saveForLater, reportData);
      return;
    }
    if (!_ensureValidEmail()) return;
    final shouldSend = await showTwoActionsDialog(
      context: context,
      title: context.settingsText('אישור שליחת דיווח'),
      content: _isLinkTarget
          ? context.settingsText(_linkReportRecipientNotice)
          : context.settingsText(
              'לחיצה על שלח דיווח תשלח את השגיאה ישירות ל{target}. יש לבדוק את תקינות הדיווח לפני השליחה.',
              args: {
                'target': reportTargetText(
                  context,
                  widget.directReportTargetLabel,
                ),
              },
            ),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('שלח דיווח'),
    );
    if (shouldSend == true) {
      await _submitValidated(ErrorReportAction.sendDirect, reportData);
    }
  }

  Widget _buildActionButtons() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_offline)
          Text(
            context.settingsText(
              'מצב מנותק: הדיווח יישמר בתור לשליחה או להעברה, לאחר השלמת השדות הנדרשים.',
            ),
          ),
        if (!_canSubmit && !_validating && (_isLinkTarget || _isCorrection))
          Text(
            context.settingsText(
              _isMissingLink
                  ? ReportMessages.missingLinkTargetTooLong
                  : _isLinkTarget
                  ? ReportMessages.linkTargetRequired
                  : 'כדי לשלוח או לשמור בתור, נדרשת הצעת תיקון תקינה ששונה מהמקור.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: AppTokens.spaceSM),
        Wrap(
          spacing: AppTokens.spaceSM,
          runSpacing: AppTokens.spaceSM,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.onDiscard != null)
              ActionButton.ghost(
                key: const ValueKey('book-report-discard-draft'),
                text: context.settingsText('השלך טיוטה'),
                onPressed: _validating ? null : widget.onDiscard,
              ),
            ActionButton.neutral(
              key: const ValueKey('book-report-save-draft'),
              text: context.settingsText('שמור טיוטה וצא זמנית'),
              onPressed: _validating ? null : widget.onCancel,
            ),
            if (!_offline)
              ActionButton.neutral(
                text: context.settingsText('שמור לשליחה מאוחרת'),
                icon: FluentIcons.save_24_regular,
                onPressed: _canSubmit
                    ? () => _submitValidated(
                        ErrorReportAction.saveForLater,
                        _reportData,
                      )
                    : null,
              ),
            ActionButton.recommended(
              text: _isLinkTarget
                  ? context.settingsText(
                      _offline ? 'שמור לשליחה מאוחרת' : 'שלח דיווח',
                    )
                  : context.settingsText(
                      _offline ? 'שמור בתור ל{target}' : 'שלח ישירות ל{target}',
                      args: {
                        'target': reportTargetText(
                          context,
                          widget.directReportTargetLabel,
                        ),
                      },
                    ),
              icon: FluentIcons.arrow_upload_24_regular,
              tooltip: ShortcutHelper.formatShortcutForDisplay(_sendShortcut),
              onPressed: _canSubmit ? _confirmAndSendDirect : null,
            ),
          ],
        ),
      ],
    );
  }
}

/// מנסה לפתוח את עמוד התיקון העצמי של ספרי דיקטה באתר, ממוקד בקטע שנבחר
/// (כשנמסר). מחזיר אם הפתיחה הצליחה (כדי שהקורא יוכל להציג הודעת שגיאה
/// כשהדפדפן לא נפתח).
Future<bool> launchDictaEditPage(
  String bookTitle, {
  String selectedText = '',
}) async {
  try {
    final uri = Uri.parse(
      ErrorReportHelper.dictaEditUrlFor(bookTitle, selectedText: selectedText),
    );
    if (await canLaunchUrl(uri)) {
      return await launchExternalUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
    }
  } catch (e) {
    debugPrint('פתיחת עמוד עריכת דיקטה נכשלה: $e');
  }
  return false;
}
