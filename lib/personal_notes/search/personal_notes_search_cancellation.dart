/// ביטול בקשת קריאה, בלי לבטל כתיבה של הערה או פעולה של קורא אחר.
class PersonalNotesSearchCancellation {
  bool _cancelled = false;
  final _listeners = <void Function()>{};

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List.of(_listeners)) {
      listener();
    }
  }

  void throwIfCancelled() {
    if (_cancelled) throw const PersonalNotesSearchCancelled();
  }

  void addListener(void Function() listener) {
    _listeners.add(listener);
    if (_cancelled) listener();
  }

  void removeListener(void Function() listener) => _listeners.remove(listener);
}

class PersonalNotesSearchCancelled implements Exception {
  const PersonalNotesSearchCancelled();

  @override
  String toString() => 'Personal notes search cancelled';
}

/// כולל כתיבות מקומיות, כתיבות מחלון אחר והחלפת תיקיית הנתונים.
typedef PersonalNotesSearchRevision = ({
  int generation,
  int revision,
  int dataVersion,
});

/// עמודים מהדורות שונות אינם ניתנים לחיבור באמצעות OFFSET.
class PersonalNotesSearchStale implements Exception {
  const PersonalNotesSearchStale();

  @override
  String toString() => 'Personal notes changed during search';
}
