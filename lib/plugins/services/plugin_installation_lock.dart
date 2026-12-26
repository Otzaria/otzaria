/// מסדר בתור פעולות התקנה והסרה של אותו תוסף, מכל חלון. בלעדיו הסרה הייתה
/// יכולה לבדוק התקנה אחת ולמחוק את זו שהחליפה אותה בינתיים.
abstract final class PluginInstallationLock {
  static final Map<String, Future<void>> _tails = {};

  static Future<T> run<T>(String pluginId, Future<T> Function() body) {
    final result = (_tails[pluginId] ?? Future<void>.value()).then(
      (_) => body(),
    );
    final tail = result.then<void>((_) {}, onError: (_) {});
    _tails[pluginId] = tail;
    tail.then((_) {
      if (identical(_tails[pluginId], tail)) _tails.remove(pluginId);
    });
    return result;
  }
}
