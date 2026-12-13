/// פעולת הדפסה של קורא מיוחד, לפי הלשונית הפעילה בלבד.
class ReaderPrintDelegate {
  static final _actions = Expando<Future<void> Function()>();
  static bool hasDelegate(Object tab) => _actions[tab] != null;
  static void register(Object tab, Future<void> Function() action) =>
      _actions[tab] = action;
  static void unregister(Object tab, Future<void> Function() action) {
    if (_actions[tab] == action) _actions[tab] = null;
  }

  static Future<bool> invoke(Object tab) async {
    final action = _actions[tab];
    if (action == null) return false;
    await action();
    return true;
  }
}
