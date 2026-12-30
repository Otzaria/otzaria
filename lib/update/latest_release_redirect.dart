import 'package:http/http.dart' as http;
import 'package:otzaria/core/local_source_client.dart';

/// התג של ה-release היציב האחרון, מההפניה של `github.com/<repo>/releases/latest`.
/// בקשה זו אינה נספרת במכסת ה-API האנונימית; null כשאין הפניה תקינה לתג.
Future<String?> fetchLatestStableTagViaRedirect({
  required String owner,
  required String repository,
  required http.Client client,
  required Duration timeout,
  Future<void>? abortTrigger,
}) async {
  final request = http.AbortableRequest(
    'HEAD',
    Uri.https('github.com', '/$owner/$repository/releases/latest'),
    abortTrigger: abortTrigger,
  )..followRedirects = false;
  final response = await client
      .send(request)
      .then(http.Response.fromStream)
      .timeout(timeout);
  if (response.statusCode != 301 && response.statusCode != 302) return null;
  final location = response.headers['location'];
  if (location == null) return null;
  final target = request.url.resolve(location);
  if (target.host != 'github.com') return null;
  const marker = '/releases/tag/';
  final index = target.path.lastIndexOf(marker);
  if (index == -1) return null;
  final tag = Uri.decodeComponent(
    target.path.substring(index + marker.length),
  );
  return tag.isEmpty ? null : tag;
}

/// כמו [fetchLatestStableTagViaRedirect], אבל `null` גם כשההפניה נכשלה וגם
/// כש-[client] הוא מקור מקומי (כונן), שאין לו הפניות של github.com. הקורא
/// נופל אז לבקשת ה-API הרגילה. ביטול ([abortTrigger]) אינו כשל, ונזרק.
Future<String?> tryLatestStableTagViaRedirect({
  required String owner,
  required String repository,
  required http.Client client,
  required Duration timeout,
  Future<void>? abortTrigger,
}) async {
  if (isLocalSourceClient(client)) return null;
  try {
    return await fetchLatestStableTagViaRedirect(
      owner: owner,
      repository: repository,
      client: client,
      timeout: timeout,
      abortTrigger: abortTrigger,
    );
  } on http.RequestAbortedException {
    rethrow;
  } catch (_) {
    return null;
  }
}
