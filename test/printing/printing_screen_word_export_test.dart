import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/capture_file_saves.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

class _CapturingFilePicker extends FilePickerPlatform
    with MockPlatformInterfaceMixin {
  Uint8List? bytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    this.bytes = bytes;
    return null;
  }
}

const _book = ['<h1>בראשית</h1>', '<h2>פרק א</h2>', 'בראשית ברא אלהים'];

/// מייצא את הספר ל-Word ממסך ההדפסה ומחזיר את word/document.xml.
Future<String> _exportWord(
  WidgetTester tester, {
  List<String> book = _book,
  List<TocEntry>? tableOfContents,
  bool continuousText = false,
  void Function(String)? onFootnotes,
}) async {
  tester.view.physicalSize = const Size(1600, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final picker = _CapturingFilePicker();
  captureFileSaves(picker, (bytes) => picker.bytes = bytes);
  final settingsBloc = _MockSettingsBloc();
  whenListen(
    settingsBloc,
    const Stream<SettingsState>.empty(),
    initialState: SettingsState.initial(),
  );
  await tester.pumpWidget(
    RepositoryProvider<SettingsRepository>.value(
      value: _FakeSettingsRepository(),
      child: BlocProvider<SettingsBloc>.value(
        value: settingsBloc,
        child: MaterialApp(
          // סרגל ההגדרות של המסך גולש ברוחב הבדיקה בגודל גופן מלא.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(0.5)),
            child: child!,
          ),
          home: PrintingScreen(
            data: Future.value(book.join('\n')),
            bookId: 'בראשית',
            startLine: 1,
            endLine: continuousText ? book.length : null,
            tableOfContents:
                tableOfContents ??
                [
                  TocEntry(text: 'בראשית', index: 0, level: 1),
                  TocEntry(text: 'פרק א', index: 1, level: 2),
                ],
            supportsContinuousText: continuousText,
            initialContinuousText: continuousText,
            displayProfile: const TextDisplayProfile(),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.tap(find.text('שמירה'));
  for (var i = 0; i < 300 && picker.bytes == null; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(picker.bytes, isNotNull, reason: 'לא נוצר קובץ Word');
  final archive = ZipDecoder().decodeBytes(picker.bytes!);
  onFootnotes?.call(
    utf8.decode(archive.findFile('word/footnotes.xml')!.content as List<int>),
  );
  final xml = utf8.decode(
    archive.findFile('word/document.xml')!.content as List<int>,
  );
  await tester.pumpWidget(const SizedBox());
  return xml;
}

void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await Settings.setValue<int>('key-print-destination', 1);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => '/tmp');
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });

  testWidgets('ייצוא Word ממסך ההדפסה שומר את <h2> ככותרת', (tester) async {
    final xml = await _exportWord(tester);
    final paragraph = RegExp(
      r'<w:p>(?:(?!</w:p>).)*פרק א(?:(?!</w:p>).)*</w:p>',
      dotAll: true,
    ).firstMatch(xml)!.group(0)!;
    expect(paragraph, contains('w:val="Heading2"'));
  });

  testWidgets('ייצוא Word בטקסט רציף: פסוקי הפרק בפסקה אחת (#8108)', (
    tester,
  ) async {
    final xml = await _exportWord(
      tester,
      book: const [
        '<h1>תהלים</h1>',
        '<h2>פרק א</h2>',
        '(א) אשרי האיש',
        '(ב) כי אם בתורת',
        '<h2>פרק ב</h2>',
        '(א) למה רגשו',
      ],
      tableOfContents: [
        TocEntry(text: 'תהלים', index: 0, level: 1),
        TocEntry(text: 'פרק א', index: 1, level: 2),
        TocEntry(text: 'פרק ב', index: 4, level: 2),
      ],
      continuousText: true,
    );
    final paragraphs = RegExp(
      r'<w:p>(?:(?!</w:p>).)*</w:p>',
      dotAll: true,
    ).allMatches(xml).map((m) => m.group(0)!).toList();
    final first = paragraphs.where((p) => p.contains('אשרי האיש')).single;
    expect(first, contains('כי אם בתורת'));
    expect(first, isNot(contains('למה רגשו')));
    expect(paragraphs.where((p) => p.contains('למה רגשו')), hasLength(1));
  });

  testWidgets('ייצוא Word ברצף שומר על גבולות HTML והערות בין פסוקים', (
    tester,
  ) async {
    late String footnotes;
    final xml = await _exportWord(
      tester,
      book: const [
        '<h1>תהלים</h1>',
        '<h2>פרק א</h2>',
        '(א) <b>אשרי האיש<sup>מ</sup>',
        '<i class="footnote">הערה על פסוק ב</i>(ב) כי אם בתורת',
        '(ג) והיה כעץ<!--',
        '(ד) כמץ אשר תדפנו רוח',
      ],
      continuousText: true,
      onFootnotes: (xml) => footnotes = xml,
    );

    final paragraph = RegExp(
      r'<w:p>(?:(?!</w:p>).)*אשרי האיש(?:(?!</w:p>).)*</w:p>',
      dotAll: true,
    ).firstMatch(xml)!.group(0)!;
    expect(paragraph, contains('כמץ אשר תדפנו רוח'));
    expect(paragraph, isNot(contains('הערה על פסוק ב')));
    expect(footnotes, contains('הערה על פסוק ב'));
    expect(
      paragraph,
      contains(
        '<w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve">'
        '(ב) כי אם בתורת',
      ),
    );
    expect(
      paragraph,
      contains(
        '<w:t xml:space="preserve">מ</w:t></w:r>'
        '<w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve"> </w:t></w:r>'
        '<w:r><w:rPr><w:rtl/><w:vertAlign w:val="superscript"/></w:rPr>'
        '<w:footnoteReference',
      ),
    );
  });
}
