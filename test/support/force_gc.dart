import 'dart:developer' show reachabilityBarrier;

/// ממתין לשני מחזורי GC מלאים, כדי ש-WeakReference לאובייקט שאינו מוחזק יתרוקן.
Future<void> forceGc() async {
  final barrier = reachabilityBarrier;
  final storage = <List<int>>[];
  while (reachabilityBarrier < barrier + 2) {
    storage.add(List.generate(30000, (n) => n));
    if (storage.length > 100) storage.removeAt(0);
    await Future<void>.delayed(Duration.zero);
  }
}
