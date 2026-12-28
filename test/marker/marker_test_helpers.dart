import 'package:characters/characters.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_library_check.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/marker/storage/marker_pending_checks.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';

/// עוגן מקור לביטוי [phrase] בתוך [source] (המופע ה-[occurrence]), כפי
/// שהקורא יוצר אותו.
PluginTextRangeAnchor anchorFor(
  String source,
  String phrase, {
  int occurrence = 0,
}) {
  var at = -1;
  for (var i = 0; i <= occurrence; i++) {
    at = source.indexOf(phrase, at + 1);
    if (at < 0) throw ArgumentError('"$phrase" #$occurrence not in source');
  }
  final start = source.substring(0, at).characters.length;
  return const ReaderSelectionService().buildRangeAnchor(
    text: source,
    startGrapheme: start,
    endGrapheme: start + phrase.characters.length,
    layer: 'source',
  )!;
}

MarkerSegment segmentFor(
  int section,
  String source,
  String phrase, {
  int occurrence = 0,
  String? legacyId,
}) => MarkerSegment(
  sectionIndex: section,
  range: anchorFor(source, phrase, occurrence: occurrence),
  legacyId: legacyId,
);

MarkerDraft draftFor(
  List<MarkerSegment> segments, {
  String book = 'בראשית',
  String? uid = 'id:1',
  String text = 'טקסט',
}) => MarkerDraft(
  bookTitle: book,
  bookUid: uid,
  segments: segments,
  text: text,
  ref: '$book א',
);

MarkerHighlight highlightFor(
  String id,
  List<MarkerSegment> segments, {
  String book = 'בראשית',
  String? uid = 'id:1',
  String colorId = 'yellow',
  DateTime? createdAt,
  List<String> tags = const [],
  bool favorite = false,
  MarkerNote? note,
  String text = 'טקסט',
}) {
  final time = createdAt ?? DateTime.utc(2026, 1, 1);
  return MarkerHighlight(
    id: id,
    bookTitle: book,
    bookUid: uid,
    segments: segments,
    text: text,
    colorId: colorId,
    colorHex: '#F1E784',
    tags: tags,
    favorite: favorite,
    note: note,
    createdAt: time,
    updatedAt: time,
  );
}

MarkerColor colorOf(String id) => MarkerPalette.defaults().colorById(id)!;

/// מסד בזיכרון ומאגר שמדווח לזרם שינויים משלו.
({MarkerDatabase db, MarkerRepository repository, MarkerChanges changes})
openTestMarkerStore({DateTime Function()? clock}) {
  MarkerLibraryCheck.pendingStore = NoPendingChecks();
  final db = MarkerDatabase.withDatabase(sqlite3.openInMemory());
  final changes = MarkerChanges();
  return (
    db: db,
    repository: MarkerRepository(database: db, changes: changes, clock: clock),
    changes: changes,
  );
}

/// פסקה שהקורא הציג: דרך שכבת המרקר, שאינה כותבת דבר.
void showSection(
  MarkerBookCache cache, {
  required String bookTitle,
  String? bookUid,
  required int sectionIndex,
  required String sourceText,
}) => MarkerReaderLayer(cache: () => cache).forSection(
  (bookTitle: bookTitle, bookUid: bookUid, bookVersion: null),
  sectionIndex,
  sourceText: () => sourceText,
);

/// בדיקות ממתינות בלי קובץ: בשעון מדומה קריאה מהדיסק אינה מסתיימת.
class NoPendingChecks extends MarkerPendingChecks {
  @override
  Future<MarkerPendingBooks> read() async => (keys: <String>{}, all: false);

  @override
  Future<void> write(MarkerPendingBooks pending) async {}
}
