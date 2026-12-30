import 'package:http/http.dart' as http;
import 'package:otzaria/core/local_source_client.dart';

/// לקוח מקור מקומי (כונן) שרושם כל בקשה, ומאפשר להחדיר תקלה לפני שהיא
/// מגיעה אליו.
class RecordingDrive extends http.BaseClient implements LocalSourceClient {
  RecordingDrive(this._inner, {this.before});

  final http.Client _inner;
  final Future<http.StreamedResponse>? Function(http.BaseRequest request)?
  before;
  final urls = <Uri>[];

  @override
  bool get isLocalSource => true;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    urls.add(request.url);
    return before?.call(request) ?? _inner.send(request);
  }
}
