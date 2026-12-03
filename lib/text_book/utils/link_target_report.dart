import 'package:otzaria/models/link_target_report.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/utils/text/ref_helper.dart';

export 'package:otzaria/models/link_target_report.dart'
    show LinkTargetReportContext;

/// Capture only the source represented by this reader state, including its
/// loaded-line boundary. No lookup uses the current tab after the menu opens.
LinkTargetReportContext? linkTargetReportContextForText(
  TextBookLoaded state,
  Link link,
) {
  if (link.index1 < 1 || link.index2 < 1) return null;
  final line = link.index1 - 1;
  final firstRef = refFromTocList(line, state.tableOfContents);
  final lastRef = refFromTocList(
    (link.index1End ?? link.index1) - 1,
    state.tableOfContents,
  );
  return LinkTargetReportContext(
    sourceBook: state.book,
    link: link,
    sourceReference: firstRef == lastRef ? firstRef : '$firstRef — $lastRef',
    sourceLine: line < state.content.length && state.isContentLineLoaded(line)
        ? state.content[line]
        : null,
  );
}
