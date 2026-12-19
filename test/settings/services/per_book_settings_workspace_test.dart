import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDataRoot;
  final book = TextBook(title: 'ספר א');
  final pdf = PdfBook(title: 'ספר פדף', path: '/books/a.pdf');

  setUp(() async {
    tempDataRoot = await Directory.systemTemp.createTemp('ws_per_book_');
    AppPaths.debugOverrideDataRootPath(tempDataRoot.path);
  });

  tearDown(() async {
    await PerBookSettings.settle();
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDataRoot.exists()) await tempDataRoot.delete(recursive: true);
  });

  Future<void> saveFont(double size, {String? ws}) =>
      TextBookPerBookSettings.mutate(
        book,
        (e) => (e ?? TextBookPerBookSettings()).copyWith(fontSize: size),
        workspaceId: ws,
      );

  Future<double?> font({String? ws}) async =>
      (await TextBookPerBookSettings.load(book, workspaceId: ws))?.fontSize;

  group('הגדרות פר-ספר לפי שולחן עבודה', () {
    test('שמירה בשולחן אינה משנה את ההגדרה הגלובלית ושולחנות אחרים', () async {
      await saveFont(20);
      await saveFont(30, ws: 'a');

      expect(await font(ws: 'a'), 30);
      expect(await font(), 20);
      expect(await font(ws: 'b'), 20);
    });

    test('שולחן בלי ערך נופל להגדרה הגלובלית, בלי מיגרציה', () async {
      await saveFont(22);

      expect(await font(ws: 'a'), 22);
      final dir = Directory(await AppPaths.getPerBookSettingsPath());
      expect(dir.listSync(), hasLength(1));
    });

    test('בלי שולחן פעיל ההתנהגות הגלובלית נשמרת', () async {
      await saveFont(18);
      await saveFont(19, ws: '');

      expect(await font(), 19);
    });

    test('מחיקה בשולחן מחזירה לגלובלי ולא נוגעת בו', () async {
      await saveFont(20);
      await saveFont(30, ws: 'a');

      await TextBookPerBookSettings.delete(book, workspaceId: 'a');

      expect(await font(ws: 'a'), 20);
      expect(await font(), 20);
    });

    test('שינוי בשולחן שומר את שאר ההגדרות הגלובליות של הספר', () async {
      await TextBookPerBookSettings.mutate(
        book,
        (e) => TextBookPerBookSettings(fontSize: 20, commentatorsFontSize: 14),
      );
      await saveFont(30, ws: 'a');

      final loaded = await TextBookPerBookSettings.load(book, workspaceId: 'a');
      expect(loaded?.fontSize, 30);
      expect(loaded?.commentatorsFontSize, 14);
    });

    test('PDF: זום בשולחן נפרד מהגלובלי', () async {
      await PdfBookPerBookSettings(zoom: 1.5).save(pdf);
      await PdfBookPerBookSettings(zoom: 2.5).save(pdf, workspaceId: 'a');

      expect((await PdfBookPerBookSettings.load(pdf))?.zoom, 1.5);
      expect(
        (await PdfBookPerBookSettings.load(pdf, workspaceId: 'a'))?.zoom,
        2.5,
      );
      expect(
        (await PdfBookPerBookSettings.load(pdf, workspaceId: 'b'))?.zoom,
        1.5,
      );
    });
  });
}
