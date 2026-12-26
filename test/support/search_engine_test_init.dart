import 'package:otzaria_search/otzaria_search.dart' show SeforimNative;

bool? _initResult;
Object? _lastInitError;

/// The native search engine's version once loaded, or null.
/// The native library file the tests load, when one was given explicitly;
/// null: the package's own native asset (each isolate finds it itself).
String? searchEngineLoadedLibraryPath;

/// Loads the native search engine (package:seforim_search, through its native
/// asset). Helpers such as `sanitizeQuery` / `splitQueryWords` and the
/// highlight matchers call into it, so their tests need the library; without
/// a build this returns `false` and those groups skip. Idempotent per isolate.
Future<bool> tryInitSearchEngine() async {
  if (_initResult != null) return _initResult!;
  try {
    SeforimNative.instance.nativeVersion; // loads the native asset
    return _initResult = true;
  } catch (error) {
    _lastInitError = error;
    return _initResult = false;
  }
}

/// The skip message of test groups that need the native engine.
String get searchEngineSkipReason => _lastInitError == null
    ? 'the native search engine (seforim_search) was not found'
    : 'the native search engine (seforim_search) did not load: $_lastInitError';
