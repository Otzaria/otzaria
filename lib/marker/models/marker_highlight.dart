import 'package:equatable/equatable.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/models/marker_text.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';

/// הדגשה של התוסף הישן שיובאה, לפי המזהה שלה בתוסף והספר.
typedef MarkerLegacyRef = ({String id, String book});

/// מצב העוגן של מקטע מול טקסט הספר; הערכים כמו ב-`PluginHighlight.status`,
/// כדי שתוצאת `PluginHighlightAnchorService` תישמר כפי שהיא.

enum MarkerAnchorStatus {
  active('active'),

  /// מקום הסימון אינו ודאי: הטקסט נמצא כמה פעמים, או במקום שההקשר שלו
  /// שונה, או שהסימון יובא מהתוסף ועוד לא נבדק מול הספר.
  stale('stale'),

  /// הטקסט לא נמצא בפסקה.
  failed('failed_to_anchor');

  const MarkerAnchorStatus(this.wireName);

  final String wireName;

  bool get needsRepair => this != active;

  /// ערך חסר הוא תקין, כמו בקבצים ישנים; ערך לא מוכר, מקובץ של גרסה חדשה
  /// יותר, אינו ודאי ולכן דורש תיקון.
  static MarkerAnchorStatus fromWire(Object? value) => value == null
      ? active
      : MarkerAnchorStatus.values.firstWhere(
          (status) => status.wireName == value,
          orElse: () => stale,
        );

  /// המצב החמור מבין השניים: סימון שאחד ממקטעיו אבד דורש תיקון.
  MarkerAnchorStatus worst(MarkerAnchorStatus other) =>
      index >= other.index ? this : other;
}

/// מיקום שנמצא לסימון בבדיקה מול טקסט חדש של הספר, לצד העוגן המקורי.
typedef MarkerMovedLocation = ({int sectionIndex, PluginTextRangeAnchor range});

/// חלק של סימון בתוך פסקה אחת. בחירה שחוצה פסקאות נשמרת כסימון אחד עם
/// מקטע לכל פסקה.
class MarkerSegment extends Equatable {
  /// הפסקה של העוגן המקורי, כפי שסומן: אינדקס השורה בתוכן הספר, מ-0.
  final int originalSection;

  /// העוגן המקורי בשכבת המקור, ביחידות grapheme של `stripHtml(rawLine)`.
  /// ראיה קבועה: רק סימון חדש או עריכה של המשתמש מחליפים אותו.
  final PluginTextRangeAnchor originalRange;

  /// המיקום שנמצא אחרי שהפסקה זזה (עדכון ספרייה), או null כשלא זזה.
  final MarkerMovedLocation? moved;
  final MarkerAnchorStatus status;

  /// מזהה ההדגשה בתוסף המרקר הישן, לסימון שיובא ממנו. מונע ציור כפול
  /// כשהתוסף עדיין פעיל.
  final String? legacyId;

  /// הטקסט המסומן בעיצוב שהיה לו בספר (`markerSegmentHtml`), לרשימות; null
  /// עד שהפסקה מוצגת בספר. מתאפס כשהעוגן זז.
  final String? html;

  /// במקטע הראשון של סימון: פסקאות הסימון כולו ושכנותיהן בעת הסימון. null
  /// עד שהסימון נבדק מול הספר כולו; עוגן חדש צריך ראיה חדשה.
  final ParagraphEvidence? evidence;

  /// [sectionIndex] ו-[range] הם העוגן המקורי.
  const MarkerSegment({
    required int sectionIndex,
    required PluginTextRangeAnchor range,
    this.moved,
    this.status = MarkerAnchorStatus.active,
    this.legacyId,
    this.html,
    this.evidence,
  }) : originalSection = sectionIndex,
       originalRange = range;

  /// הפסקה שבה הסימון נמצא עכשיו: המיקום שזז אליו, ואחרת המקורית.
  int get sectionIndex => moved?.sectionIndex ?? originalSection;

  /// העוגן לציור, לניווט ולרשימות: של המיקום שזז אליו, ואחרת המקורי.
  PluginTextRangeAnchor get range => moved?.range ?? originalRange;

  /// המקטע בעוגן המקורי בלבד, בלי המיקום שזז אליו.
  MarkerSegment get original => moved == null
      ? this
      : MarkerSegment(
          sectionIndex: originalSection,
          range: originalRange,
          status: status,
          legacyId: legacyId,
          evidence: evidence,
        );

  int get start => range.start.grapheme;
  int get end => range.end.grapheme;

  bool overlaps(MarkerSegment other) =>
      sectionIndex == other.sectionIndex &&
      start < other.end &&
      other.start < end;

  bool sameRangeAs(MarkerSegment other) =>
      sectionIndex == other.sectionIndex &&
      start == other.start &&
      end == other.end;

  /// [range] הוא עוגן חדש במקום הנוכחי, והוא נעשה למקורי; [html] מתאפס,
  /// אלא אם ניתן.
  MarkerSegment copyWith({
    PluginTextRangeAnchor? range,
    MarkerAnchorStatus? status,
    String? html,
    ParagraphEvidence? evidence,
  }) => MarkerSegment(
    sectionIndex: range == null ? originalSection : sectionIndex,
    range: range ?? originalRange,
    moved: range == null ? moved : null,
    status: status ?? this.status,
    legacyId: legacyId,
    html: html ?? (range == null ? this.html : null),
    evidence: evidence ?? (range == null ? this.evidence : null),
  );

  /// המיקום הנוכחי נעשה לעוגן המקורי — כשהמשתמש קובע את גבולות הסימון.
  MarkerSegment rebased() => moved == null ? this : copyWith(range: range);

  Map<String, dynamic> toJson() => {
    'section': originalSection,
    'range': originalRange.toJson(),
    if (moved case final moved?)
      'moved': {'section': moved.sectionIndex, 'range': moved.range.toJson()},
    if (status != MarkerAnchorStatus.active) 'status': status.wireName,
    'legacyId': ?legacyId,
    'html': ?html,
    'evidence': ?evidence?.encode(),
  };

  static MarkerSegment fromJson(Map<String, dynamic> json) {
    final section = json['section'];
    final range = json['range'];
    if (section is! int || section < 0 || range is! Map) {
      throw const FormatException('invalid marker segment');
    }
    final legacyId = json['legacyId'];
    final html = json['html'];
    return MarkerSegment(
      sectionIndex: section,
      range: PluginTextRangeAnchor.fromJson(Map<String, dynamic>.from(range)),
      moved: _movedFromJson(json['moved']),
      status: MarkerAnchorStatus.fromWire(json['status']),
      legacyId: legacyId is String ? legacyId : null,
      html: html is String ? html : null,
      evidence: ParagraphEvidence.decode(json['evidence']),
    );
  }

  /// מיקום פגום אינו מבטל את הסימון: נשאר העוגן המקורי.
  static MarkerMovedLocation? _movedFromJson(Object? raw) {
    if (raw is! Map) return null;
    final section = raw['section'];
    final range = raw['range'];
    if (section is! int || section < 0 || range is! Map) return null;
    try {
      return (
        sectionIndex: section,
        range: PluginTextRangeAnchor.fromJson(Map<String, dynamic>.from(range)),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  @override
  List<Object?> get props => [
    originalSection,
    originalRange.toJson(),
    moved?.sectionIndex,
    moved?.range.toJson(),
    status,
    legacyId,
    html,
    evidence,
  ];
}

/// הערה על סימון. התוכן בפורמט של עורך ההערות האישיות, כדי ששני סוגי
/// ההערות ייערכו ויוצגו באותם רכיבים.
class MarkerNote extends Equatable {
  final String content;
  final String plain;
  final PersonalNoteContentFormat format;

  const MarkerNote({
    required this.content,
    required this.plain,
    this.format = PersonalNoteContentFormat.quillDelta,
  });

  @override
  List<Object?> get props => [content, plain, format];
}

class MarkerHighlight extends Equatable {
  static const int maxTags = 12;
  static const int maxTagLength = 40;

  /// אורך [text] המרבי, בשמירה ובקריאה מקובץ, כדי שגיבוי ישוחזר כפי שהוא.
  static const int maxTextGraphemes = 20000;

  /// [text] באורך המותר.
  static String clampText(String text) =>
      truncateGraphemes(text, maxTextGraphemes);

  final String id;

  /// כותרת הספר בעת הסימון. משמשת לזיהוי כשאין [bookUid] ולתצוגה.
  final String bookTitle;

  /// מזהה יציב (`PluginBookIdentity.uidOf`) ששורד שינוי כותרת.
  final String? bookUid;

  /// מקור הספר ([markerBookSourceOf]): מפריד בין ספרים באותה כותרת כשהמזהה
  /// אינו יציב. כשלא נמסר — מה ש-[bookUid] מעיד עליו; null כשאינו ידוע.
  String? get bookSource => _bookSource ?? markerBookSourceOfUid(bookUid);
  final String? _bookSource;

  /// ממוינים לפי פסקה; לפחות מקטע אחד.
  final List<MarkerSegment> segments;

  /// סימון בספר PDF: מקטע לכל עמוד, ו-[MarkerSegment.sectionIndex] הוא מספר
  /// העמוד (מ-1). העוגן הוא בטקסט שחולץ מהעמוד.
  final bool pdf;

  /// הטקסט כפי שהוצג בעת הסימון.
  final String text;

  /// מראה המקום בעת הסימון (`TextBookLoaded.currentTitle`).
  final String? ref;
  final String colorId;

  /// הצבע בעת הסימון; משמש כשהצבע נמחק מהפלטה.
  final String colorHex;
  final MarkerNote? note;
  final List<String> tags;
  final bool favorite;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// עולה בכל שינוי של המשתמש; מזהה עריכה מתנגשת מחלון אחר.
  final int version;

  const MarkerHighlight({
    required this.id,
    required this.bookTitle,
    this.bookUid,
    this._bookSource,
    required this.segments,
    this.pdf = false,
    required this.text,
    this.ref,
    required this.colorId,
    required this.colorHex,
    this.note,
    this.tags = const [],
    this.favorite = false,
    required this.createdAt,
    required this.updatedAt,
    this.version = 1,
  });

  int get sectionStart => segments.first.sectionIndex;
  int get sectionEnd => segments.last.sectionIndex;

  bool get hasNote => note != null && note!.plain.trim().isNotEmpty;

  MarkerAnchorStatus get status => statusOf(segments);

  /// המצב החמור ביותר מבין המקטעים.
  static MarkerAnchorStatus statusOf(List<MarkerSegment> segments) =>
      segments.map((segment) => segment.status).reduce((a, b) => a.worst(b));

  /// אותו טווח בדיוק — כל המקטעים זהים בפסקה ובגבולות.
  bool sameRangeAs(List<MarkerSegment> other) {
    if (other.length != segments.length) return false;
    for (var i = 0; i < other.length; i++) {
      if (!segments[i].sameRangeAs(other[i])) return false;
    }
    return true;
  }

  bool overlaps(List<MarkerSegment> other) => segments.any(
    (mine) => other.any((theirs) => mine.overlaps(theirs)),
  );

  MarkerHighlight copyWith({
    String? bookTitle,
    String? bookUid,
    List<MarkerSegment>? segments,
    String? text,
    String? ref,
    bool clearRef = false,
    String? colorId,
    String? colorHex,
    MarkerNote? note,
    bool clearNote = false,
    List<String>? tags,
    bool? favorite,
    DateTime? updatedAt,
    int? version,
  }) => MarkerHighlight(
    id: id,
    bookTitle: bookTitle ?? this.bookTitle,
    bookUid: bookUid ?? this.bookUid,
    bookSource: bookSource,
    segments: segments ?? this.segments,
    pdf: pdf,
    text: text ?? this.text,
    ref: clearRef ? null : (ref ?? this.ref),
    colorId: colorId ?? this.colorId,
    colorHex: colorHex ?? this.colorHex,
    note: clearNote ? null : (note ?? this.note),
    tags: tags ?? this.tags,
    favorite: favorite ?? this.favorite,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    version: version ?? this.version,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'bookTitle': bookTitle,
    'bookUid': ?bookUid,
    'bookSource': ?bookSource,
    'segments': [for (final segment in segments) segment.toJson()],
    if (pdf) 'pdf': true,
    'text': text,
    'ref': ?ref,
    'colorId': colorId,
    'colorHex': colorHex,
    if (note != null)
      'note': {
        'content': note!.content,
        'plain': note!.plain,
        'format': note!.format.name,
      },
    if (tags.isNotEmpty) 'tags': tags,
    if (favorite) 'favorite': true,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'version': version,
  };

  /// רשומה מגיבוי. זורק [FormatException] על רשומה שאינה תקינה.
  static MarkerHighlight fromJson(Map<String, dynamic> json) {
    String text(
      String key, {
      int max = maxTextGraphemes,
      bool required = true,
    }) {
      final value = json[key];
      if (value is String && value.isNotEmpty) {
        return truncateGraphemes(value, max);
      }
      if (required) throw FormatException('missing $key');
      return '';
    }

    final id = text('id', max: 128);
    final rawSegments = json['segments'];
    if (rawSegments is! List || rawSegments.isEmpty) {
      throw const FormatException('missing segments');
    }
    final segments = [
      for (final raw in rawSegments)
        if (raw is Map)
          MarkerSegment.fromJson(Map<String, dynamic>.from(raw))
        else
          throw const FormatException('invalid segment'),
    ]..sort((a, b) => a.sectionIndex.compareTo(b.sectionIndex));
    final rawNote = json['note'];
    MarkerNote? note;
    if (rawNote is Map && rawNote['content'] is String) {
      note = MarkerNote(
        content: rawNote['content'] as String,
        plain: rawNote['plain'] is String ? rawNote['plain'] as String : '',
        format: rawNote['format'] == PersonalNoteContentFormat.plain.name
            ? PersonalNoteContentFormat.plain
            : PersonalNoteContentFormat.quillDelta,
      );
    }
    final created = DateTime.tryParse(text('createdAt'))?.toUtc();
    if (created == null) throw const FormatException('invalid createdAt');
    final updated =
        DateTime.tryParse(text('updatedAt', required: false))?.toUtc() ??
        created;
    final version = json['version'];
    final bookUid = text('bookUid', max: 2000, required: false);
    final ref = text('ref', max: 1000, required: false);
    final source = json['bookSource'];
    return MarkerHighlight(
      id: id,
      bookTitle: text('bookTitle', max: 500),
      bookUid: bookUid.isEmpty ? null : bookUid,
      // גיבוי שנכתב לפני שהיה מקור: מה שהמזהה מעיד עליו (ב-[bookSource]).
      bookSource: source is String && isMarkerBookSource(source)
          ? source
          : null,
      segments: segments,
      pdf: json['pdf'] == true,
      text: text('text', required: false),
      ref: ref.isEmpty ? null : ref,
      colorId:
          MarkerColor.normalizeId(json['colorId']) ??
          (throw const FormatException('invalid colorId')),
      colorHex:
          MarkerColor.normalizeHex(json['colorHex']) ??
          (throw const FormatException('invalid colorHex')),
      note: note,
      tags: json['tags'] is List
          ? normalizeTags((json['tags'] as List).whereType<String>())
          : const [],
      favorite: json['favorite'] == true,
      createdAt: created,
      updatedAt: updated,
      version: version is int && version > 0 ? version : 1,
    );
  }

  /// תגיות ללא כפילויות (לפי צורה מנורמלת), מקוצרות ומוגבלות בכמות.
  static List<String> normalizeTags(Iterable<String> raw) {
    final result = <String>[];
    final keys = <String>{};
    for (final value in raw) {
      for (final part in value.split(RegExp('[,،;]'))) {
        var tag = part.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (tag.isEmpty) continue;
        tag = truncateGraphemes(tag, maxTagLength);
        if (!keys.add(tagKey(tag))) continue;
        result.add(tag);
        if (result.length == maxTags) return result;
      }
    }
    return result;
  }

  /// מפתח השוואה לתגית: בלי ניקוד, טעמים ורישיות.
  static String tagKey(String tag) =>
      tag.replaceAll(RegExp('[\u0591-\u05C7]'), '').trim().toLowerCase();

  @override
  List<Object?> get props => [
    pdf,
    id,
    bookTitle,
    bookUid,
    bookSource,
    segments,
    text,
    ref,
    colorId,
    colorHex,
    note,
    tags,
    favorite,
    createdAt,
    updatedAt,
    version,
  ];
}
