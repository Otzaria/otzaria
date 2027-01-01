import 'package:equatable/equatable.dart';

import 'canonical_json.dart';

/// הצעה לבדיקת עורך עם מקור קישור מדויק.
/// טווחי השורות כוללים את שני הקצוות; טווחי UTF-16 של העוגנים חצי פתוחים.
class LinkTargetReportData extends Equatable {
  static const int contextVersion = 1;
  static const int maxProposedTargetLength = 2000;
  static const int maxSourceTextLength = 100000;
  static const int maxAnchorSpans = 256;
  static const int _maxSafeInteger = 9007199254740991;

  /// סוג הבעיה (חוזה §2.6.1). [target] = הדיווח המקורי: קישור קיים + יעד מדויק.
  static const String target = 'target';
  static const String notALink = 'not_a_link';
  static const String wrongTarget = 'wrong_target';
  static const String missingLink = 'missing_link';
  static const Set<String> linkProblems = {
    target,
    notALink,
    wrongTarget,
    missingLink,
  };

  final Map<String, dynamic> context;

  /// חובה ב-[target]; רשות (null) בשאר הסוגים.
  final String? proposedTarget;
  final String linkProblem;

  LinkTargetReportData({
    required Map<String, dynamic> context,
    required this.proposedTarget,
    this.linkProblem = target,
  }) : context = freezeContext(context, linkProblem: linkProblem) {
    final proposal = proposedTarget;
    if ((proposal == null && linkProblem == target) ||
        (proposal != null &&
            ((linkProblem == target && proposal.trim().isEmpty) ||
                proposal.length > maxProposedTargetLength ||
                hasLoneSurrogate(proposal)))) {
      throw ArgumentError.value(proposedTarget, 'proposed_target');
    }
  }

  bool get isMissingLink => linkProblem == missingLink;

  /// עותק עמוק וקפוא של זהות הקישור. אינו משנה/מקצר טקסט מדויק.
  static Map<String, dynamic> freezeContext(
    Map<String, dynamic> context, {
    String linkProblem = target,
  }) {
    if (!linkProblems.contains(linkProblem)) {
      throw ArgumentError.value(linkProblem, 'link_problem');
    }
    if (linkProblem == missingLink) {
      _validateMissingLinkContext(context);
    } else {
      _validateContext(context);
    }
    // בנוסף למגבלות המבניות: אין מספרים לא בטוחים או surrogate בודד.
    canonicalJsonEncode(context);
    return _freeze(context) as Map<String, dynamic>;
  }

  static dynamic _freeze(dynamic value) => switch (value) {
    Map value => Map<String, dynamic>.unmodifiable({
      for (final entry in value.entries)
        entry.key as String: _freeze(entry.value),
    }),
    List value => List<dynamic>.unmodifiable(value.map(_freeze)),
    _ => value,
  };

  /// השדות בגוף הבקשה ובשמירה. דיווח [target] נשאר בדיוק כמו לפני
  /// `link_problem`; בשאר הסוגים יעד חסר אינו נשלח.
  Map<String, dynamic> toJson() => {
    'link_context': context,
    if (linkProblem != target) 'link_problem': linkProblem,
    if (proposedTarget != null) 'proposed_target': proposedTarget,
  };

  /// השדות באובייקט החתימה (חוזה §4.2): יעד חסר = null.
  Map<String, dynamic> toDigestMap() => {
    'link_context': context,
    if (linkProblem != target) 'link_problem': linkProblem,
    'proposed_target': proposedTarget,
  };

  factory LinkTargetReportData.fromJson(Object? raw) {
    if (raw is! Map ||
        raw['link_context'] is! Map ||
        (raw['proposed_target'] != null && raw['proposed_target'] is! String) ||
        (raw['link_problem'] != null && raw['link_problem'] is! String)) {
      throw ArgumentError('Invalid link target report');
    }
    _keys(raw, {
      'link_context',
      'link_problem',
      'proposed_target',
    }, 'linkTarget');
    return LinkTargetReportData(
      context: Map<String, dynamic>.from(raw['link_context'] as Map),
      proposedTarget: raw['proposed_target'] as String?,
      linkProblem: (raw['link_problem'] as String?) ?? target,
    );
  }

  /// קישור חסר: אין קישור קיים, ולכן אין אף שדה של יעד או של קישור.
  static void _validateMissingLinkContext(Map<String, dynamic> context) {
    _keys(context, {
      'version',
      'line_index_base',
      'sourceBook',
      'sourceLines',
      'sourceReference',
      'sourceText',
      'readerReference',
      'selectedText',
      'selection',
    }, 'link_context');
    if (context['version'] != contextVersion ||
        context['line_index_base'] != 1) {
      throw ArgumentError('Unsupported link context version or line base');
    }
    _sourceBook(context['sourceBook']);
    _lines(context['sourceLines'], 'sourceLines');
    for (final field in ['sourceReference', 'readerReference']) {
      _string(context[field], field, maxLength: 2000);
    }
    _string(
      context['sourceText'],
      'sourceText',
      maxLength: maxSourceTextLength,
    );
    _string(
      context['selectedText'],
      'selectedText',
      required: true,
      maxLength: 20000,
    );
    final selection = context['selection'];
    if (selection != null) {
      final map = _map(selection, 'selection');
      _keys(map, {'start', 'end', 'unit', 'coordinate_space'}, 'selection');
      _offsets(map, 'selection', coordinateSpace: 'visible_text_with_notes');
    }
  }

  static void _sourceBook(Object? raw) {
    final source = _map(raw, 'sourceBook');
    _keys(source, {
      'id',
      'title',
      'source',
      'categoryId',
      'versionTitle',
      'fileType',
      'filePath',
      'externalLibraryId',
    }, 'sourceBook');
    _string(
      source['title'],
      'sourceBook.title',
      required: true,
      maxLength: 500,
    );
    for (final field in ['id', 'categoryId']) {
      _integer(source[field], 'sourceBook.$field');
    }
    for (final field in [
      'source',
      'versionTitle',
      'fileType',
      'filePath',
      'externalLibraryId',
    ]) {
      _string(
        source[field],
        'sourceBook.$field',
        maxLength: switch (field) {
          'source' => 200,
          'fileType' => 100,
          'filePath' => 2000,
          'externalLibraryId' => 200,
          _ => 1000,
        },
      );
    }
  }

  static void _validateContext(Map<String, dynamic> context) {
    _keys(context, {
      'version',
      'line_index_base',
      'sourceBook',
      'sourceLines',
      'sourceReference',
      'sourceText',
      'readerReference',
      'linkedText',
      'targetBook',
      'targetLines',
      'connectionType',
      'anchor',
      'targetAnchor',
      'legacySpan',
      'selectedAnchorIndex',
    }, 'link_context');
    if (context['version'] != contextVersion ||
        context['line_index_base'] != 1) {
      throw ArgumentError('Unsupported link context version or line base');
    }
    _sourceBook(context['sourceBook']);
    final target = _map(context['targetBook'], 'targetBook');
    _keys(target, {
      'id',
      'title',
      'path',
      'source',
      'categoryId',
      'fileType',
      'sourceFolder',
    }, 'targetBook');
    for (final field in ['title', 'path']) {
      _string(
        target[field],
        'targetBook.$field',
        required: true,
        maxLength: field == 'title' ? 500 : 2000,
      );
    }
    for (final field in ['id', 'categoryId']) {
      _integer(target[field], 'targetBook.$field');
    }
    for (final field in ['source', 'fileType', 'sourceFolder']) {
      _string(
        target[field],
        'targetBook.$field',
        maxLength: field == 'fileType' ? 100 : 200,
      );
    }
    _lines(context['sourceLines'], 'sourceLines');
    _lines(context['targetLines'], 'targetLines', target: true);
    _string(
      context['connectionType'],
      'connectionType',
      required: true,
      maxLength: 100,
    );
    for (final field in ['sourceReference', 'readerReference', 'linkedText']) {
      _string(
        context[field],
        field,
        maxLength: field == 'linkedText' ? 20000 : 2000,
      );
    }
    _string(
      context['sourceText'],
      'sourceText',
      maxLength: maxSourceTextLength,
    );
    final anchor = _map(context['anchor'], 'anchor');
    _keys(anchor, {
      'start',
      'end',
      'label',
      'offsetsAreRaw',
      'unit',
      'coordinate_space',
      'spans',
    }, 'anchor');
    if (anchor['offsetsAreRaw'] is! bool) {
      throw ArgumentError('anchor.offsetsAreRaw must be a boolean');
    }
    _offsets(
      anchor,
      'anchor',
      coordinateSpace: anchor['offsetsAreRaw'] == true
          ? 'raw_text'
          : 'visible_text_with_notes',
    );
    _string(anchor['label'], 'anchor.label', maxLength: 2000);
    final spans = anchor['spans'];
    if (spans is! List || spans.length > maxAnchorSpans) {
      throw ArgumentError('Invalid anchor.spans');
    }
    for (final span in spans) {
      final map = _map(span, 'anchor.spans');
      _keys(map, {'start', 'end', 'label'}, 'anchor.spans');
      _integer(map['start'], 'anchor.spans.start', min: 0, required: true);
      _range(map, 'anchor.spans');
      _string(map['label'], 'anchor.spans.label', maxLength: 2000);
    }
    for (final field in ['targetAnchor', 'legacySpan']) {
      final map = _map(context[field], field);
      _keys(map, {'start', 'end', 'unit', 'coordinate_space'}, field);
      _offsets(
        map,
        field,
        coordinateSpace: field == 'legacySpan'
            ? 'raw_text'
            : 'visible_text_with_notes',
      );
    }
    final selected = context['selectedAnchorIndex'];
    _integer(selected, 'selectedAnchorIndex', min: 0);
    if (selected != null && (selected as int) >= spans.length) {
      throw ArgumentError('selectedAnchorIndex is outside anchor.spans');
    }
  }

  static void _lines(Object? raw, String field, {bool target = false}) {
    final map = _map(raw, field);
    _keys(map, {
      'first',
      'last',
      if (target) ...['heRef', 'heRefEnd'],
    }, field);
    _integer(map['first'], '$field.first', min: 1, required: true);
    _integer(map['last'], '$field.last', min: 1, required: true);
    if ((map['last'] as int) < (map['first'] as int)) {
      throw ArgumentError('$field.last precedes first');
    }
    if (target) {
      _string(map['heRef'], '$field.heRef', maxLength: 2000);
      _string(map['heRefEnd'], '$field.heRefEnd', maxLength: 2000);
    }
  }

  static void _offsets(
    Map map,
    String field, {
    required String coordinateSpace,
  }) {
    _range(map, field);
    if (map['unit'] != 'utf16_code_units' ||
        map['coordinate_space'] != coordinateSpace) {
      throw ArgumentError('Invalid units or coordinate space for $field');
    }
  }

  static void _range(Map map, String field) {
    final start = map['start'];
    final end = map['end'];
    _integer(start, '$field.start', min: 0);
    _integer(end, '$field.end', min: 0);
    if (end != null && (start == null || (end as int) < (start as int))) {
      throw ArgumentError('Invalid range for $field');
    }
  }

  static Map _map(Object? value, String field) {
    if (value is! Map) throw ArgumentError('$field must be an object');
    return value;
  }

  static void _keys(Map map, Set<String> allowed, String field) {
    if (map.keys.any((key) => key is! String || !allowed.contains(key))) {
      throw ArgumentError('Unknown field in $field');
    }
  }

  static void _integer(
    Object? value,
    String field, {
    int? min,
    bool required = false,
  }) {
    if (value == null && !required) return;
    if (value is! int ||
        value.abs() > _maxSafeInteger ||
        (min != null && value < min)) {
      throw ArgumentError('Invalid integer for $field');
    }
  }

  static void _string(
    Object? value,
    String field, {
    bool required = false,
    int? maxLength,
  }) {
    if (value == null && !required) return;
    if (value is! String ||
        (required && value.trim().isEmpty) ||
        (maxLength != null && value.length > maxLength)) {
      throw ArgumentError('Invalid string for $field');
    }
  }

  @override
  List<Object?> get props => [context, proposedTarget, linkProblem];
}
