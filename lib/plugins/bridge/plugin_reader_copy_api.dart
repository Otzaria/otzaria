import 'package:otzaria/text_book/services/reader_selection_copy_service.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

/// רק אפשרויות עיצוב מתקבלות מהתוסף; המקור והטווח מגיעים מהקורא החי.
ReaderSelectionCopyOptions parseReaderSelectionCopyOptions(
  Map<String, dynamic> args,
) {
  if (args.keys.any(
    (key) => !const {'profile', 'headers', 'plainTextOnly'}.contains(key),
  )) {
    throw Exception('error.invalid_params: Unknown copySelection option');
  }
  var profile = TextDisplayPatch.empty;
  if (args.containsKey('profile')) {
    final value = args['profile'];
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw Exception('error.invalid_params: profile must be an object');
    }
    final json = Map<String, dynamic>.from(value);
    profile = TextDisplayPatch.fromJson(json);
    final accepted = profile.toJson();
    if (accepted.length != json.length ||
        json.entries.any((entry) => accepted[entry.key] != entry.value)) {
      throw Exception('error.invalid_params: Invalid copy profile field');
    }
  }
  final headers = args['headers'];
  if (args.containsKey('headers') &&
      !const {'none', 'book_name', 'book_and_path'}.contains(headers)) {
    throw Exception('error.invalid_params: Invalid headers option');
  }
  final plainTextOnly = args['plainTextOnly'];
  if (args.containsKey('plainTextOnly') && plainTextOnly is! bool) {
    throw Exception('error.invalid_params: plainTextOnly must be boolean');
  }
  return ReaderSelectionCopyOptions(
    profile: profile,
    headers: headers as String?,
    plainTextOnly: plainTextOnly == true,
  );
}
