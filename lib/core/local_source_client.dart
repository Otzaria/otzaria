import 'package:http/http.dart' as http;
import 'package:otzaria/core/download_network_policy.dart';

/// לקוח שעונה ממקור מקומי (כונן) ואינו פונה לרשת: מדיניות ההורדה (Wi-Fi
/// בלבד וכד') אינה חלה עליו, והוא חותך ומדווח בעצמו קריאה תקועה.
abstract interface class LocalSourceClient {
  bool get isLocalSource;
}

bool isLocalSourceClient(Object? client) =>
    client is LocalSourceClient && client.isLocalSource;

/// התקרה של הקורא לבקשה דרך [client]. מקור מקומי חותך קריאה תקועה בעצמו;
/// תקרה מתחרה הייתה נוטשת את הקריאה בלי דיווח, ולכן שם היא אינה חלה.
Duration callerTimeout(http.Client client, Duration network) =>
    isLocalSourceClient(client) ? _sourceOwnsTimeout : network;

/// הפרמטרים של הקוראים אינם nullable, ולכן "בלי תקרה" הוא ערך שאף קריאה
/// סבירה אינה מגיעה אליו.
const _sourceOwnsTimeout = Duration(days: 1);

/// ההשהיות לניסיון חוזר אחרי קטיעה. ברשת קטיעה חולפת; במקור מקומי תקיעה
/// או ניתוק נשארים, וניסיון חוזר רק מעכב את שחרור הכונן.
List<Duration> retryDelays(http.Client client, List<Duration> network) =>
    isLocalSourceClient(client) ? const [] : network;

/// כמו [DownloadNetworkPolicy.runResumable], אבל מקור מקומי רץ ישר בלי
/// להמתין ל-Wi-Fi.
Future<T> runDownload<T>(
  http.Client? client,
  Future<T> Function() download, {
  void Function()? checkCancelled,
  void Function()? onWaiting,
}) => isLocalSourceClient(client)
    ? download()
    : DownloadNetworkPolicy.instance.runResumable<T>(
        download,
        checkCancelled: checkCancelled,
        onWaiting: onWaiting,
      );
