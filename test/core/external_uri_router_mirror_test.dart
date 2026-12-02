import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/plugins/services/plugin_deep_link_policy.dart';
import 'package:path/path.dart' as p;

Uri _link(String path, {String? request}) => Uri.parse(
  'otzaria://library/update-from-mirror?path='
  '${Uri.encodeQueryComponent(path)}'
  '${request == null ? '' : '&request=${Uri.encodeQueryComponent(request)}'}',
);

void main() {
  setUp(() => ExternalUriRouter.pathContext = p.windows);
  tearDown(() => ExternalUriRouter.pathContext = p.context);

  group('library/update-from-mirror', () {
    test('קישור תקין: פעולה עם נתיב ומזהה בקשה', () {
      final action = ExternalUriRouter.parseUri(
        _link(r'E:\Otzaria Updates', request: 'req_1-A'),
      );
      expect(action, isA<UpdateLibraryFromMirrorAction>());
      final mirror = action as UpdateLibraryFromMirrorAction;
      expect(mirror.mirrorPath, r'E:\Otzaria Updates');
      expect(mirror.requestId, 'req_1-A');
    });

    test('בלי מזהה בקשה: requestId הוא null', () {
      final mirror = ExternalUriRouter.parseUri(
        _link(r'E:\u'),
      ) as UpdateLibraryFromMirrorAction;
      expect(mirror.requestId, isNull);
    });

    test('path חסר או ריק: אין פעולה ואין דיווח דחייה', () {
      for (final uri in [
        Uri.parse('otzaria://library/update-from-mirror'),
        Uri.parse('otzaria://library/update-from-mirror?path='),
      ]) {
        expect(ExternalUriRouter.parseUri(uri), isNull);
        expect(ExternalUriRouter.rejectedMirrorUpdate(uri), isNull);
      }
    });

    test('נתיב יחסי, UNC או בלי אות כונן: נדחה ומדווח', () {
      for (final path in [
        r'relative\dir',
        r'\\server\share',
        '//server/share',
        r'\\?\C:\x',
        r'\rooted\no\drive',
      ]) {
        final uri = _link(path, request: 'r1');
        expect(ExternalUriRouter.parseUri(uri), isNull, reason: path);
        final rejected = ExternalUriRouter.rejectedMirrorUpdate(uri);
        expect(rejected, isNotNull, reason: path);
        expect(rejected!.path, path);
        expect(rejected.requestId, 'r1');
        expect(rejected.reason, isNotEmpty);
      }
    });

    test('מזהה בקשה לא תקין: נדחה, ו-requestId בדחייה הוא null', () {
      for (final id in ['a b', 'x' * 65, 'a/b', 'שלום']) {
        final uri = _link(r'E:\u', request: id);
        expect(ExternalUriRouter.parseUri(uri), isNull, reason: id);
        final rejected = ExternalUriRouter.rejectedMirrorUpdate(uri);
        expect(rejected, isNotNull, reason: id);
        expect(rejected!.requestId, isNull);
        expect(rejected.path, r'E:\u');
      }
    });

    test('מזהה באורך 64 מותר', () {
      final id = 'x' * 64;
      final mirror = ExternalUriRouter.parseUri(
        _link(r'E:\u', request: id),
      ) as UpdateLibraryFromMirrorAction;
      expect(mirror.requestId, id);
    });

    test('קישור תקין אינו מדווח כנדחה; קישור אחר אינו מדווח', () {
      expect(ExternalUriRouter.rejectedMirrorUpdate(_link(r'E:\u')), isNull);
      expect(
        ExternalUriRouter.rejectedMirrorUpdate(
          Uri.parse('otzaria://library/reindex'),
        ),
        isNull,
      );
      expect(
        ExternalUriRouter.rejectedMirrorUpdate(
          Uri.parse('otzaria://window/new'),
        ),
        isNull,
      );
    });

    test('נתיב POSIX מוחלט תקין תחת הקשר POSIX', () {
      ExternalUriRouter.pathContext = p.posix;
      final mirror = ExternalUriRouter.parseUri(
        _link('/media/usb/updates'),
      ) as UpdateLibraryFromMirrorAction;
      expect(mirror.mirrorPath, '/media/usb/updates');
    });
  });

  test('install-local ללא שינוי: עדיין דורש .otzplugin', () {
    expect(
      ExternalUriRouter.parseUri(
        Uri.parse(
          'otzaria://plugin/install-local?path='
          '${Uri.encodeQueryComponent(r'C:\a\b.otzplugin')}',
        ),
      ),
      isA<InstallLocalPluginAction>(),
    );
    expect(
      ExternalUriRouter.parseUri(
        Uri.parse(
          'otzaria://plugin/install-local?path='
          '${Uri.encodeQueryComponent(r'C:\a\b.dll')}',
        ),
      ),
      isNull,
    );
  });

  test('מדיניות קישורי תוספים חוסמת את העדכון מהכונן', () {
    expect(
      PluginDeepLinkPolicy.isBlockedAction(
        const UpdateLibraryFromMirrorAction(r'E:\u', requestId: 'r'),
      ),
      isTrue,
    );
  });
}
