@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/plugins/services/plugin_file_download_service.dart';
import 'package:otzaria/plugins/services/plugin_file_server.dart';
import 'package:otzaria/plugins/services/plugin_remote_file_cache.dart';
import 'package:path/path.dart' as p;

/// בלינוקס `/tmp` משותף לכל המשתמשים. תיקייה בשם קבוע שם שייכת למי שיצר אותה
/// ראשון: משתמש שני אינו יכול לכתוב בה, או כותב לתוך תיקייה שמישהו אחר שולט בה.
void main() {
  int modeOf(String path) => FileStat.statSync(path).mode & 0x1ff;

  test(
    'העלאה של תוסף אינה נכתבת לתיקייה קבועה ב-/tmp שמישהו אחר יצר',
    () async {
      // תיקייה שמשתמש אחר יצר לפני כן, פתוחה לכולם.
      final foreign = Directory(
        p.join(Directory.systemTemp.path, 'otzaria_plugin_uploads'),
      )..createSync();
      await Process.run('chmod', ['777', foreign.path]);

      final server = PluginFileServer();
      addTearDown(server.close);
      final ticket = await server.beginUpload(pluginId: 'p1');
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.putUrl(Uri.parse(ticket.uploadUrl));
      request.headers.contentType = ContentType('application', 'octet-stream');
      final bytes = utf8.encode('docx');
      request.contentLength = bytes.length;
      request.add(bytes);
      expect((await request.close()).statusCode, HttpStatus.noContent);
      final file = await server.takeUpload(
        pluginId: 'p1',
        writeToken: ticket.writeToken,
      );
      addTearDown(
        () => server.finishCommit(
          pluginId: 'p1',
          writeToken: ticket.writeToken,
        ),
      );

      expect(p.equals(file!.parent.path, foreign.path), isFalse);
      expect(modeOf(file.parent.path), 0x1c0); // 0700
    },
  );

  test('מטמון הקבצים שתוסף הוריד פרטי למשתמש (0700)', () async {
    final cache = PluginRemoteFileCache();
    final file = await cache.fetch(
      'linux-private-temp-test',
      Uri.parse('https://example.org/a.pdf'),
      downloader: PluginFileDownloadService(
        client: MockClient((_) async => http.Response.bytes([1, 2, 3], 200)),
      ),
      isAllowed: (_) async => true,
    );
    addTearDown(() => cache.deleteForPlugin('linux-private-temp-test'));

    expect(p.isWithin(cache.root.path, file.path), isTrue);
    expect(p.isWithin(Directory.systemTemp.path, cache.root.path), isFalse);
    expect(modeOf(cache.root.path), 0x1c0);
  });
}
