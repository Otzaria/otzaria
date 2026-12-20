import 'package:flutter/foundation.dart';

/// ערוצי התראה לפי קטע: לכל מפתח ערוץ משלו, שנפתח עם המאזין הראשון ונסגר
/// עם האחרון. כך שינוי בקטע אחד בונה מחדש רק את השורות שלו.
class SectionChannels<K extends Object> {
  /// [source] — מה שערוץ חדש מאזין לו ומעביר הלאה. [onListen] רץ לפני כל
  /// הוספת מאזין, ו-[onIdle] כשהערוץ האחרון נסגר.
  SectionChannels({this._source, this._onListen, this._onIdle});

  final Listenable Function(K key)? _source;
  final void Function(K key)? _onListen;
  final VoidCallback? _onIdle;
  final Map<K, _SectionChannel> _channels = {};

  /// מאזין לקטע [key]. קריאות עם אותו מפתח שוות (==), כדי ש-ListenableBuilder
  /// לא יירשם מחדש בכל בנייה.
  Listenable listenable(K key) => _SectionListenable(this, key);

  Iterable<K> get keys => _channels.keys;

  bool get isEmpty => _channels.isEmpty;

  void addListener(K key, VoidCallback listener) {
    _onListen?.call(key);
    _channels
        .putIfAbsent(key, () => _SectionChannel(_source?.call(key)))
        .add(listener);
  }

  /// מחזיר true כשהמאזין האחרון של [key] הוסר והערוץ נסגר.
  bool removeListener(K key, VoidCallback listener) {
    final channel = _channels[key];
    if (channel == null || !channel.remove(listener)) return false;
    _channels.remove(key);
    channel.dispose();
    if (_channels.isEmpty) _onIdle?.call();
    return true;
  }

  void notify(K key) => _channels[key]?.fire();

  void notifyWhere(bool Function(K key) test) {
    for (final MapEntry(:key, value: channel) in [..._channels.entries]) {
      if (test(key)) channel.fire();
    }
  }

  void notifyAll() => notifyWhere((_) => true);
}

class _SectionChannel extends ChangeNotifier {
  _SectionChannel(this._source) {
    _source?.addListener(fire);
  }

  final Listenable? _source;
  int _listeners = 0;

  void add(VoidCallback listener) {
    _listeners++;
    addListener(listener);
  }

  /// מחזיר true כשהמאזין האחרון הוסר.
  bool remove(VoidCallback listener) {
    _listeners--;
    removeListener(listener);
    return _listeners <= 0;
  }

  void fire() => notifyListeners();

  @override
  void dispose() {
    _source?.removeListener(fire);
    super.dispose();
  }
}

final class _SectionListenable<K extends Object> implements Listenable {
  const _SectionListenable(this._channels, this._key);

  final SectionChannels<K> _channels;
  final K _key;

  @override
  void addListener(VoidCallback listener) =>
      _channels.addListener(_key, listener);

  @override
  void removeListener(VoidCallback listener) =>
      _channels.removeListener(_key, listener);

  @override
  bool operator ==(Object other) =>
      other is _SectionListenable<K> &&
      identical(other._channels, _channels) &&
      other._key == _key;

  @override
  int get hashCode => Object.hash(_channels, _key);
}
