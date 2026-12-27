import 'package:flutter/material.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';

import '../../test_helpers/memory_cache_provider.dart';

part 'error_report_helper_cases.dart';
part 'error_report_submit_cases.dart';
part 'error_report_tabs_cases.dart';

/// משבית פתיחת קישורים — canLaunch מחזיר false כדי לדמות כשל בפתיחת הדפדפן.
class _FailingUrlLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<bool> canLaunch(String url) async => false;

  @override
  LinkDelegate? get linkDelegate => null;
}

/// מדמה פתיחת קישור מוצלחת.
class _SucceedingUrlLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async => true;

  @override
  LinkDelegate? get linkDelegate => null;
}

/// דיווח על ספר הוא הצעת תיקון על שורת מקור.
const _reportLine = 'שורה לבדיקה';
final _reportSource = ReportSourceSnapshot(
  bookId: 1,
  lineIndex: 0,
  heRef: null,
  originalLine: _reportLine,
);
final _reportFix = TextCorrection.wholeLine(
  originalLine: _reportLine,
  proposedText: 'שורה מתוקנת',
);
final _template = buildCorrectionTemplate(_reportLine, 'לבדיקה');
final Finder _proposalField = find.descendant(
  of: find.byKey(const ValueKey('correction-proposal-field')),
  matching: find.byType(TextField),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    // שליחה ישירה ותור דורשים כתובת לחזרה; כאן היא כבר שמורה, ושדה הפירוט
    // הוא הראשון מבין שני השדות בטופס.
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      'reader@example.com',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyFontFamily,
      'candara',
    );
  });

  _helperTests();

  _reportTabTests();

  _submitAndCloseTests();
}

TextBookLoaded _loadedState() {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['פסקה ראשונה', 'פסקה שניה'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

/// העתק של האלגוריתם שסורק את כל הטקסט, כמקור אמת להשוואה.
String _fullScanContext(
  String fullText,
  int selectionStart,
  int selectionEnd, {
  int wordsBefore = 4,
  int wordsAfter = 4,
}) {
  if (selectionStart < 0 || selectionEnd <= selectionStart) return fullText;
  final matches = RegExp(r'\S+').allMatches(fullText).toList();
  if (matches.isEmpty) return fullText;

  var startWordIndex = 0;
  var endWordIndex = matches.length - 1;
  for (var i = 0; i < matches.length; i++) {
    if (selectionStart < matches[i].end) {
      startWordIndex = i;
      break;
    }
  }
  final selEndMinusOne = selectionEnd - 1;
  for (var i = matches.length - 1; i >= 0; i--) {
    final m = matches[i];
    if ((selEndMinusOne >= m.start && selEndMinusOne < m.end) ||
        selEndMinusOne > m.end) {
      endWordIndex = i;
      break;
    }
  }

  final ctxStart = startWordIndex - wordsBefore < 0
      ? 0
      : startWordIndex - wordsBefore;
  final ctxEnd = endWordIndex + wordsAfter >= matches.length
      ? matches.length - 1
      : endWordIndex + wordsAfter;
  final from = matches[ctxStart].start;
  final to = matches[ctxEnd].end;
  if (from < 0 || to <= from || to > fullText.length) return fullText;
  return fullText.substring(from, to);
}
