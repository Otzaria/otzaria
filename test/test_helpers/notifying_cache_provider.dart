import 'dart:async';

import 'memory_cache_provider.dart';

/// [MemoryCacheProvider] שמודיע על כל כתיבה, כמו ה-Hive box המשותף לחלונות.
class NotifyingCacheProvider extends MemoryCacheProvider {
  final _changes = StreamController<String>.broadcast();

  /// המפתחות שנכתבו, לפי הסדר.
  final List<String> written = [];

  @override
  Stream<String> get changes => _changes.stream;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject<T>(key, value);
    written.add(key);
    _changes.add(key);
  }
}
