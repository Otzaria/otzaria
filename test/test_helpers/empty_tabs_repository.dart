import 'package:otzaria/tabs/tabs_repository.dart';

/// מאגר לשוניות ריק: אין לשוניות שמורות, הלשונית הנוכחית 0, וכל שמירה
/// מסתיימת מיד בלי לכתוב דבר.
class EmptyTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}
