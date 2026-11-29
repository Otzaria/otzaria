import 'package:flutter/widgets.dart';
import 'package:otzaria/core/messages/messages_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/services/data_collection_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/utils/book_link_builder.dart';
import 'package:url_launcher/url_launcher.dart';

/// טיוטת דיווח על ספר או על הספרייה כולה, ללא תוכן ספר או נתיב מקומי.
Uri buildLibraryProblemReportUri({Book? book, String? libraryVersion}) {
  final version = libraryVersion?.trim();
  final body = StringBuffer('### תיאור הבעיה\n\n\n### פרטי הספרייה\n\n')
    ..writeln(
      'גרסת הספרייה: ${version == null || version.isEmpty || version == 'unknown' ? 'לא ידועה' : version}',
    );
  if (book == null) {
    body.writeln('היקף הדיווח: הספרייה כולה');
  } else {
    body.writeln('שם הספר: ${book.title}');
    final external =
        book is ExternalLibraryBook ||
        (book.source.isOfficial && !book.isOfficialLibraryBook);
    final source = external
        ? 'קטלוג חיצוני'
        : switch (book.source) {
            OfficialBookSource() => 'הספרייה הרשמית',
            UserBookSource() => 'ספר אישי',
            AttachedBookSource(:final slug) => 'ספרייה מצורפת ($slug)',
          };
    body.writeln('מקור הספר: $source');
    final id = book.id;
    if (!external && id != null && id > 0) {
      final link = switch (book) {
        TextBook() => buildBookLink(id, source: book.source),
        PdfBook() => buildPdfBookLink(id, source: book.source),
        _ => null,
      };
      if (link != null) body.writeln('קישור לספר: $link');
    }
  }
  return Uri.https('github.com', '/Otzaria/otzaria-library/issues/new', {
    'title': book == null ? 'בעיה בספרייה' : 'בעיה בספר: ${book.title}',
    'body': body.toString(),
  });
}

/// פותח בדפדפן טיוטה שהמשתמש יכול לערוך ולשלוח.
Future<void> openLibraryProblemReport(
  BuildContext context, {
  Book? book,
  @visibleForTesting Future<String> Function()? versionReader,
  @visibleForTesting Future<bool> Function(Uri)? openDraft,
}) async {
  if (!context.mounted) return;
  final window = AppWindowKeys.of(context);
  bool isOffline() =>
      Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;
  void showOffline() => UiSnack.show(
    context.settingsText(ReportMessages.noInternet),
    window: window,
  );
  if (isOffline()) {
    showOffline();
    return;
  }
  try {
    final version =
        await (versionReader ?? DataCollectionService().readLibraryVersion)();
    if (!context.mounted) return;
    if (isOffline()) {
      showOffline();
      return;
    }
    final uri = buildLibraryProblemReportUri(
      book: book,
      libraryVersion: version,
    );
    final opened =
        await (openDraft ??
            (uri) => launchUrl(uri, mode: LaunchMode.externalApplication))(uri);
    if (!opened && context.mounted) {
      UiSnack.showError(
        context.settingsText(ReportMessages.appReportCannotOpenIssue),
        window: window,
      );
    }
  } catch (_) {
    if (!context.mounted) return;
    UiSnack.showError(
      context.settingsText(ReportMessages.appReportCannotOpenIssue),
      window: window,
    );
  }
}
