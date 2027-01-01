import 'dart:convert';

import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// The source and target of the menu that was opened, independent of later
/// reader navigation. Link indices are 1-based text lines, including in PDF.
class LinkTargetReportContext {
  LinkTargetReportContext({
    required TextBook sourceBook,
    required Link link,
    this.sourceReference = '',
    this.sourceLine,
    this.readerReference,
  }) : sourceBook = sourceBook.copyWith(),
       sourceLineIndex = link.index1 - 1,
       sourceLastLineIndex = (link.index1End ?? link.index1) - 1,
       linkedText = link.anchorLabel?.trim().isNotEmpty == true
           ? link.anchorLabel!
           : link.heRef.isNotEmpty
           ? link.heRef
           : utils.getTitleFromPath(link.path2),
       targetReference = link.heRefEnd == null
           ? link.heRef
           : '${link.heRef} — ${link.heRefEnd}',
       identityDetails = const JsonEncoder.withIndent('  ').convert({
         'version': LinkTargetReportData.contextVersion,
         'line_index_base': 1,
         'sourceReference': sourceReference,
         'sourceText': sourceLine,
         'readerReference': readerReference,
         'linkedText': link.anchorLabel?.trim().isNotEmpty == true
             ? link.anchorLabel!
             : link.heRef.isNotEmpty
             ? link.heRef
             : utils.getTitleFromPath(link.path2),
         // The menu identifies a merged Link, not a clicked anchor span.
         'selectedAnchorIndex': null,
         'sourceBook': _sourceBookData(sourceBook),
         'sourceLines': {
           'first': link.index1,
           'last': link.index1End ?? link.index1,
         },
         'targetBook': {
           'id': link.targetBookId,
           'title': utils.getTitleFromPath(link.path2),
           'path': link.path2,
           'source': link.targetSource.wireKey,
           'categoryId': link.targetCategoryId,
           'fileType': link.targetFileType,
         },
         'targetLines': {
           'first': link.index2,
           'last': link.index2End ?? link.index2,
           'heRef': link.heRef,
           'heRefEnd': link.heRefEnd,
         },
         'connectionType': link.connectionType,
         'targetAnchor': {
           'start': link.linkedAnchorStart,
           'end': link.linkedAnchorEnd,
           'unit': 'utf16_code_units',
           'coordinate_space': 'visible_text_with_notes',
         },
         'legacySpan': {
           'start': link.start,
           'end': link.end,
           'unit': 'utf16_code_units',
           'coordinate_space': 'raw_text',
         },
         'anchor': {
           'start': link.anchorStart,
           'end': link.anchorEnd,
           'label': link.anchorLabel,
           'offsetsAreRaw': link.anchorOffsetsAreRaw,
           'unit': 'utf16_code_units',
           'coordinate_space': link.anchorOffsetsAreRaw
               ? 'raw_text'
               : 'visible_text_with_notes',
           'spans': [
             for (final span in link.anchorSpans)
               {
                 'start': span.start,
                 'end': span.end,
                 'label': span.label,
               },
           ],
         },
       }),
       isMissingLink = false;

  /// "קישור חסר כאן" (#7372): אין קישור, ולכן אין בהקשר אף שדה של יעד
  /// (חוזה §2.6.1). [selectedText] הוא הטקסט שהמשתמש סימן.
  LinkTargetReportContext.missingLink({
    required TextBook sourceBook,
    required int lineIndex,
    required String selectedText,
    this.sourceReference = '',
    this.sourceLine,
  }) : sourceBook = sourceBook.copyWith(),
       sourceLineIndex = lineIndex,
       sourceLastLineIndex = lineIndex,
       readerReference = null,
       linkedText = selectedText,
       targetReference = '',
       isMissingLink = true,
       identityDetails = const JsonEncoder.withIndent('  ').convert({
         'version': LinkTargetReportData.contextVersion,
         'line_index_base': 1,
         'sourceReference': sourceReference,
         'sourceText': sourceLine,
         'readerReference': null,
         'selectedText': selectedText,
         'sourceBook': _sourceBookData(sourceBook),
         'sourceLines': {'first': lineIndex + 1, 'last': lineIndex + 1},
       });

  static Map<String, dynamic> _sourceBookData(TextBook book) => {
    'id': book.id,
    'title': book.title,
    'source': book.source.wireKey,
    'categoryId': book.categoryId,
    'versionTitle': book.versionTitle,
    'fileType': book.fileType,
    'filePath': book.filePath,
    'externalLibraryId': book.externalLibraryId,
  };

  /// דיווח על מקום שחסר בו קישור, ולא על קישור קיים.
  final bool isMissingLink;

  /// Only identity fields from the reader's own book are used to resolve
  /// metadata. Neither the current tab nor the link target supplies the source.
  final TextBook sourceBook;
  final int sourceLineIndex;
  final int sourceLastLineIndex;
  final String sourceReference;
  final String? sourceLine;
  final String? readerReference;
  final String linkedText;
  final String targetReference;

  /// Capture also runs while the reader builds menus. Transport validation
  /// belongs to the report dialog, so size limits never interrupt reading.
  final String identityDetails;

  /// A fresh deep copy cannot mutate the captured identity. The report dialog
  /// validates and freezes it before putting it into a persistent draft.
  Map<String, dynamic> get data =>
      jsonDecode(identityDetails) as Map<String, dynamic>;

  /// The original PR saved a JSON string in the draft. Upgrade only the known
  /// representation; never infer a proposed target or a selected occurrence.
  static Map<String, dynamic> restoreDraftContext(
    Map<String, dynamic> target,
  ) {
    final raw = target['linkContext'];
    final decoded = raw is String ? jsonDecode(raw) : raw;
    if (decoded is! Map) throw ArgumentError('Missing link context');
    final data = Map<String, dynamic>.from(decoded);
    if (!data.containsKey('version')) {
      final anchor = Map<String, dynamic>.from(data['anchor'] as Map);
      data.addAll({
        'version': LinkTargetReportData.contextVersion,
        'line_index_base': 1,
        'sourceReference': target['currentRef'],
        'sourceText': (target['source'] as Map?)?['originalLine'],
        'readerReference': null,
        'linkedText': target['selectedText'],
        'selectedAnchorIndex': null,
        'anchor': {
          ...anchor,
          'unit': 'utf16_code_units',
          'coordinate_space': anchor['offsetsAreRaw'] == true
              ? 'raw_text'
              : 'visible_text_with_notes',
        },
        'targetAnchor': {
          ...Map<String, dynamic>.from(data['targetAnchor'] as Map),
          'unit': 'utf16_code_units',
          'coordinate_space': 'visible_text_with_notes',
        },
        'legacySpan': {
          ...Map<String, dynamic>.from(data['legacySpan'] as Map),
          'unit': 'utf16_code_units',
          'coordinate_space': 'raw_text',
        },
      });
    }
    return LinkTargetReportData.freezeContext(
      data,
      linkProblem: data.containsKey('targetBook')
          ? LinkTargetReportData.target
          : LinkTargetReportData.missingLink,
    );
  }
}
