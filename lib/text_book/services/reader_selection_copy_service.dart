import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:super_clipboard/super_clipboard.dart';

enum ReaderSelectionCopySurface { regular, pageShape }

typedef ReaderSelectionCopyContent = ({
  String plainText,
  String htmlText,
  String fontFamily,
  double fontSize,
});

class ReaderSelectionCopyOptions {
  const ReaderSelectionCopyOptions({
    this.profile = TextDisplayPatch.empty,
    this.headers,
    this.plainTextOnly = false,
  });

  final TextDisplayPatch profile;
  final String? headers;
  final bool plainTextOnly;
}

/// מקור הבחירה נלכד בקורא; בקשת תוסף אינה יכולה להחליף את הטקסט או הטווח.
class ReaderSelectionCopySnapshot {
  const ReaderSelectionCopySnapshot({
    required this.state,
    required this.settings,
    required this.plainText,
    required this.lineStart,
    required this.lineEnd,
    required this.source,
    required this.fontFamily,
    required this.fontSize,
    required this.isCurrent,
    this.maxMatchingLineCount = 0,
  });

  final TextBookLoaded state;
  final SettingsState settings;
  final String plainText;
  final int? lineStart;
  final int? lineEnd;
  final SourceSelection? source;
  final String fontFamily;
  final double fontSize;
  final bool Function() isCurrent;
  final int maxMatchingLineCount;

  Future<ReaderSelectionCopyContent?> prepare(
    ReaderSelectionCopyOptions options,
  ) async {
    _requireCurrent();
    final start = lineStart;
    final end = lineEnd;
    if (start == null ||
        end == null ||
        start < 0 ||
        end < start ||
        end >= state.content.length) {
      throw Exception(
        'error.unsupported_context: The selection has no verified source range',
      );
    }
    if (!state.protection.allowsCopyOf(end - start + 1) ||
        !state.protection.allowsCopyOf(maxMatchingLineCount)) {
      throw Exception(
        'error.copy_restricted: The selection exceeds the publisher copy limit',
      );
    }
    for (var line = start; line <= end; line++) {
      if (!state.isContentLineLoaded(line)) {
        throw Exception(
          'error.unsupported_context: The selected source is not fully loaded',
        );
      }
    }
    final content = await buildSelectedTextCopy(
      plainText: plainText,
      selectedIndex: start,
      sourceContent: state.content,
      selectionLineStart: start,
      selectionLineEnd: end,
      textBookState: state,
      settingsState: options.headers == null
          ? settings
          : settings.copyWith(copyWithHeaders: options.headers),
      copyProfile: options.profile.applyTo(
        state.displayProfile(
          target: TextTarget.body,
          channel: TextChannel.copy,
        ),
      ),
      copyTarget: TextTarget.body,
      source: source,
    );
    _requireCurrent();
    if (content == null) return null;
    return (
      plainText: content.plainText,
      htmlText: content.htmlText,
      fontFamily: fontFamily,
      fontSize: fontSize,
    );
  }

  void _requireCurrent() {
    if (!isCurrent()) {
      throw Exception('error.selection_changed: The reader selection changed');
    }
  }
}

/// שני קצוות מאותו גרר יכולים לאמת מופע בשורה אחת גם כשיש התאמה רחבה יותר.
typedef ReaderSelectionCopyDrag = ({
  int revision,
  int line,
  int? fromColumn,
  int? toColumn,
});

extension on ReaderSelectionCopyDrag {
  bool covers(int start, int end) =>
      (fromColumn == start && toColumn == end) ||
      (fromColumn == end && toColumn == start);
}

int readerCopyMatchingLineCount({
  required int maxMatchingLineCount,
  required int revision,
  required int? line,
  required int? endLine,
  required int? startColumn,
  required int length,
  required ReaderSelectionCopyDrag? drag,
}) =>
    drag != null &&
        drag.revision == revision &&
        drag.line == line &&
        drag.line == endLine &&
        startColumn != null &&
        drag.covers(startColumn, startColumn + length)
    ? 1
    : maxMatchingLineCount;

/// כל משטח חי נרשם לפי זהות הטאב; פירוק משטח ישן אינו מסיר את מחליפו.
class ReaderSelectionCopyRegistry {
  static final instance = ReaderSelectionCopyRegistry();

  final _readers =
      Expando<
        Map<ReaderSelectionCopySurface, ReaderSelectionCopyRegistration>
      >();

  ReaderSelectionCopyRegistration register(
    Object tab, {
    required ReaderSelectionCopySurface surface,
    required ReaderSelectionCopySnapshot? Function() capture,
  }) {
    final readers = _readers[tab] ??= {};
    late final ReaderSelectionCopyRegistration registration;
    registration = ReaderSelectionCopyRegistration._(
      capture,
      () => identical(readers[surface], registration),
      () {
        if (identical(readers[surface], registration)) readers.remove(surface);
      },
    );
    readers[surface] = registration;
    return registration;
  }

  ReaderSelectionCopyRegistration? readerFor(
    Object tab,
    ReaderSelectionCopySurface surface,
  ) => _readers[tab]?[surface];
}

class ReaderSelectionCopyRegistration {
  ReaderSelectionCopyRegistration._(
    this._capture,
    this._isCurrent,
    this._remove,
  );

  final ReaderSelectionCopySnapshot? Function() _capture;
  final bool Function() _isCurrent;
  final void Function() _remove;
  bool _disposed = false;

  bool get isCurrent => !_disposed && _isCurrent();

  ReaderSelectionCopySnapshot? capture() => isCurrent ? _capture() : null;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _remove();
  }
}

/// כתיבה שמדווחת כשל לקורא; בניית פורמטי הלוח משותפת להעתקה הרגילה.
Future<void> writeReaderSelectionClipboard(
  ReaderSelectionCopyContent content, {
  required bool plainTextOnly,
}) async {
  final clipboard = SystemClipboard.instance;
  if (clipboard == null) {
    throw StateError('Clipboard is unavailable');
  }
  await clipboard.write([
    CopyUtils.buildClipboardItem(
      plainText: content.plainText,
      htmlText: content.htmlText,
      fontFamily: content.fontFamily,
      fontSize: content.fontSize,
      plainTextOnly: plainTextOnly,
    ),
  ]);
}
