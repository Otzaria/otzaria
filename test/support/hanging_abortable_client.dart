import 'dart:async';

import 'package:http/http.dart' as http;

/// בקשה שנתקעה: נקטעת רק דרך `abortTrigger`, כמו ב-IOClient האמיתי.
class HangingAbortableClient extends http.BaseClient {
  final urls = <Uri>[];
  var aborted = 0;

  int get started => urls.length;

  /// ממתין עד שבקשה נשלחה ונתקעה.
  Future<void> firstRequestStuck() async {
    while (urls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    urls.add(request.url);
    final response = Completer<http.StreamedResponse>();
    final trigger = request is http.Abortable ? request.abortTrigger : null;
    trigger?.then((_) {
      if (response.isCompleted) return;
      aborted++;
      response.completeError(http.RequestAbortedException(request.url));
    });
    return response.future;
  }
}
