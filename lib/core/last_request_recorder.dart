import 'package:http/http.dart' as http;

/// זוכר את כתובת הבקשה האחרונה שנשלחה, כדי שרישום כשל ידע לאיזה שרת פנו.
class LastRequestRecorder extends http.BaseClient {
  LastRequestRecorder(this._inner);

  final http.Client _inner;
  Uri? _lastUrl;

  /// הכתובת בלי פרטי משתמש, query ו-fragment: בכתובות הורדה חתומות יש בהם אסימונים.
  String? get lastRequestForLog {
    final url = _lastUrl;
    if (url == null) return null;
    return Uri(
      scheme: url.scheme,
      host: url.host,
      port: url.hasPort ? url.port : null,
      path: url.path,
    ).toString();
  }

  /// בתחילת ניסיון חדש, כדי שכשל שקדם לכל בקשה לא יציג כתובת מניסיון קודם.
  void forget() => _lastUrl = null;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    _lastUrl = request.url;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
