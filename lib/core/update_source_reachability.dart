import 'dart:async';

import 'package:http/http.dart' as http;

/// כותרת שכל תשובה מ-GitHub (github.com ו-api.github.com) נושאת — גם בשגיאה
/// ובהגבלת קצב.
const _kGithubSignatureHeader = 'x-github-request-id';

const _kReachabilityTimeout = Duration(seconds: 5);

/// נתיבים שעדכון הספרייה פונה אליהם ממילא: ברשת מסוננת מאשרים את נתיבי
/// Otzaria בלבד ולא את כל השרת, ובדיקה מול השורש תיחסם. ההפניה ב-github.com
/// נבדקת קודם כי אינה נספרת במכסת ה-API (60 בקשות לשעה לכל IP).
const _kWebProbeUrl =
    'https://github.com/Otzaria/SeforimLibrary/releases/latest';
const _kReachabilityProbeUrl =
    'https://api.github.com/repos/Otzaria/SeforimLibrary/releases/latest';

/// האם שרת העדכונים (GitHub) נגיש בפועל.
///
/// נבדקת חתימת GitHub בכותרות ולא סטטוס 200: רשת מסוננת מחזירה דף חסימה
/// תקין למראה, ובלעדיה כשל הסינון מוצג למשתמש כשגיאה של אוצריא. api.github.com
/// נשאל רק כש-github.com לא ענה בחתימה. [timeout] חל על הבדיקה כולה.
Future<bool> isUpdateSourceReachable({
  Duration timeout = _kReachabilityTimeout,
  http.Client? client,
}) async {
  final httpClient = client ?? http.Client();
  try {
    return await _probe(httpClient).timeout(timeout);
  } catch (_) {
    return false;
  } finally {
    if (client == null) httpClient.close();
  }
}

Future<bool> _probe(http.Client client) async =>
    await _isSigned(client, 'HEAD', _kWebProbeUrl) ||
    await _isSigned(client, 'GET', _kReachabilityProbeUrl);

Future<bool> _isSigned(http.Client client, String method, String url) async {
  try {
    final response = await client.send(
      http.Request(method, Uri.parse(url))..followRedirects = false,
    );
    await response.stream.drain<void>();
    return response.headers.containsKey(_kGithubSignatureHeader);
  } catch (_) {
    return false;
  }
}
