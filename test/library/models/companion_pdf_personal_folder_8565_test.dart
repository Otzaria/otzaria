import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_library_provider.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as path;

import '../../test_helpers/memory_cache_provider.dart';

Category _category(String title, {Category? parent}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: [],
    parent: parent,
  );
  parent?.subCategories.add(category);
  return category;
}

// #8565: לחצן ה-PDF של חומש בראשית פתח קובץ PDF אחר בשם "בראשית" — ספר
// מתיקיית הספרים האישיים, שאינו מהדורה של הספר.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_8565_');
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      tempDir.path,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      'Otzaria',
    );
    FileSystemLibraryProvider.instance.resetForTesting();
  });

  tearDown(() async {
    FileSystemLibraryProvider.instance.resetForTesting();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('PDF אישי בשם "בראשית" אינו מהדורת ה-PDF של חומש בראשית', () async {
    final personalDir = await Directory(
      path.join(tempDir.path, 'אוצריא', 'אישי', 'סריקות'),
    ).create(recursive: true);
    await File(
      path.join(personalDir.path, 'בראשית.pdf'),
    ).writeAsBytes(const [37, 80, 68, 70]);

    final loaded = await FileSystemLibraryProvider.instance.loadBooks({});
    final personalPdf = loaded['סריקות']!.single as PdfBook;

    final tanakh = _category('תנ"ך');
    final torah = _category('תורה', parent: tanakh);
    final personal = _category('ספרים אישיים');
    final scans = _category('סריקות', parent: personal);
    final genesis = TextBook(
      title: 'בראשית',
      category: torah,
      categoryPath: 'תנ"ך, תורה',
    );
    torah.books.add(genesis);
    scans.books.add(personalPdf);
    final library = Library(categories: [tanakh, personal]);

    expect(library.getCompanionBook(genesis, PdfBook), isNull);
  });
}
