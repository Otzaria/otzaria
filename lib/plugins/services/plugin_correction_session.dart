part of 'plugin_correction_session_service.dart';

class _Session {
  final String id = base64UrlEncode(
    List<int>.generate(24, (_) => Random.secure().nextInt(256)),
  );
  final String owner;
  final String ownerName;
  final String tabId;
  final String bookId;
  final String bookUid;
  final String libraryVersion;
  final String bookSource;
  final int leaseEpoch;
  final String draftId;
  final String token;
  final Future<String> Function(int) loadSource;
  final Future<void> Function()? validateSource;
  final void Function(String topic, Map<String, dynamic> payload)? onEvent;
  int revision = 0;
  int changesBytes = 0;
  Map<int, Map<String, dynamic>> changes = {};
  List<Map<String, dynamic>> conflicts = [];

  /// הגרסה העמידה של ה-commit האחרון, ו-revision שהוא שמר.
  int? version;
  int persistedRevision = 0;
  bool writing = false;
  DateTime? lastWriteStart;
  Timer? writeTimer;
  Timer? retryTimer;
  Object? error;
  int failures = 0;
  bool lost = false;

  /// המצב שלא נשמר של סשן שאיבד את ה-lease נשמר כהתנגשויות אצל הבעלים החדש.
  bool rescued = false;

  /// התיקונים כפי שנשמרו ב-commit האחרון, לחישוב מה טרם נשמר.
  Map<int, Map<String, dynamic>> committed = {};

  /// פסקאות שכתיבה שנכשלה ניסתה לשנות; מצבן במסד אינו ידוע.
  final Map<int, Map<String, dynamic>> uncertain = {};
  bool purged = false;
  bool ended = false;
  final Set<int> pendingEventIndices = {};
  Timer? eventTimer;
  final List<Completer<void>> flushWaiters = [];
  final Completer<void> settled = Completer<void>();
  final Completer<void> finished = Completer<void>();

  _Session({
    required this.owner,
    required this.ownerName,
    required this.tabId,
    required this.bookId,
    required this.bookUid,
    required this.libraryVersion,
    required this.bookSource,
    required this.leaseEpoch,
    required this.draftId,
    required this.token,
    required this.loadSource,
    this.validateSource,
    this.onEvent,
  });

  /// נכון רק כשה-commit האחרון שמר בדיוק את ה-revision הנוכחי.
  bool get persisted =>
      (!lost || rescued) && error == null && persistedRevision == revision;

  String changesJson() => jsonEncode([
    for (final index in (changes.keys.toList()..sort())) changes[index],
  ]);

  Map<String, dynamic> snapshot() => {
    'sessionId': id,
    'tabId': tabId,
    'bookId': bookId,
    'bookUid': bookUid,
    'libraryVersion': libraryVersion,
    'revision': revision,
    'capabilities': {
      'plainTextOnly': true,
      'htmlSource': true,
      'paragraphBoundaries': false,
      'offsetUnit': 'utf16',
      'sourceSelection': false,
      'sourceAnchorsOnCorrectedParagraphs': false,
      'continuousReading': true,
      'pageShape': false,
      'splitView': true,
      'maxChanges': PluginCorrectionSessionService.maxChanges,
      'maxTextLength': PluginCorrectionSessionService.maxTextLength,
      'maxChangesBytes': PluginCorrectionSessionService.maxChangesBytes,
    },
    'changes': [
      for (final index in (changes.keys.toList()..sort()))
        _publicChange(changes[index]!),
    ],
    'draft': {
      'draftId': draftId,
      // גרסה לאישור רק כשהתוכן כאן הוא בדיוק התוכן העמיד שלה.
      'version': persisted && !lost ? version : null,
      'persisted': persisted,
      'pending': !persisted && error == null,
      'displaced': lost,
      'error': error == null ? null : '$error',
      'conflicts': [for (final conflict in conflicts) _publicChange(conflict)],
    },
  };
}
