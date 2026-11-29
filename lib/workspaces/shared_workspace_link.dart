import 'dart:convert';

/// A portable reference contains no local path or serialized reader state.
enum SharedWorkspaceBookKind { text, pdf }

class SharedWorkspaceBook {
  const SharedWorkspaceBook({
    required this.kind,
    required this.id,
    required this.title,
    required this.position,
  });

  final SharedWorkspaceBookKind kind;
  final int id;
  final String title;

  /// Zero-based source line for text; one-based physical page for PDF.
  final int position;

  bool get isValid =>
      id > 0 &&
      id <= 0x7fffffff &&
      title.trim().isNotEmpty &&
      title.length <= SharedWorkspaceLink.maxTitleLength &&
      position >= (kind == SharedWorkspaceBookKind.pdf ? 1 : 0) &&
      position <= 0x7fffffff;

  Map<String, Object> toJson() => {
    'kind': kind.name,
    'id': id,
    'title': title,
    'position': position,
  };

  static SharedWorkspaceBook? _fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        !_hasKeys(value, const {'kind', 'id', 'title', 'position'})) {
      return null;
    }
    final kind = switch (value['kind']) {
      'text' => SharedWorkspaceBookKind.text,
      'pdf' => SharedWorkspaceBookKind.pdf,
      _ => null,
    };
    final id = value['id'];
    final title = value['title'];
    final position = value['position'];
    if (kind == null || id is! int || title is! String || position is! int) {
      return null;
    }
    final book = SharedWorkspaceBook(
      kind: kind,
      id: id,
      title: title,
      position: position,
    );
    return book.isValid ? book : null;
  }
}

/// Versioned, bounded public format, separate from Workspace.toJson().
class SharedWorkspaceLink {
  SharedWorkspaceLink({
    required this.name,
    required Iterable<SharedWorkspaceBook> books,
    required this.activeIndex,
  }) : books = List.unmodifiable(books) {
    if (name.trim().isEmpty ||
        name.length > maxNameLength ||
        this.books.isEmpty ||
        this.books.length > maxBooks ||
        this.books.any((book) => !book.isValid) ||
        activeIndex < 0 ||
        activeIndex >= this.books.length) {
      throw ArgumentError('Invalid shared workspace');
    }
  }

  static const version = 1;
  static const maxBooks = 32;
  static const maxNameLength = 120;
  static const maxTitleLength = 300;
  static const maxEncodedLength = 16 * 1024;

  final String name;
  final List<SharedWorkspaceBook> books;
  final int activeIndex;

  Uri toUri() {
    final encoded = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'version': version,
              'name': name,
              'active': activeIndex,
              'books': books.map((book) => book.toJson()).toList(),
            }),
          ),
        )
        .replaceAll('=', '');
    if (encoded.length > maxEncodedLength) {
      throw const FormatException('Shared workspace link is too long');
    }
    return Uri(
      scheme: 'otzaria',
      host: 'open',
      path: '/workspace',
      queryParameters: {'data': encoded},
    );
  }

  static SharedWorkspaceLink? fromUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'otzaria' ||
        uri.host.toLowerCase() != 'open' ||
        uri.path.toLowerCase() != '/workspace' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasFragment) {
      return null;
    }
    try {
      final query = uri.queryParametersAll;
      if (query.length != 1 ||
          query['data'] == null ||
          query['data']!.length != 1) {
        return null;
      }
      return decode(query['data']!.single);
    } on FormatException {
      return null;
    }
  }

  static SharedWorkspaceLink? decode(String encoded) {
    if (encoded.isEmpty ||
        encoded.length > maxEncodedLength ||
        !RegExp(r'^[A-Za-z0-9_-]+={0,2}$').hasMatch(encoded)) {
      return null;
    }
    try {
      final value = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(encoded))),
      );
      if (value is! Map<String, dynamic> ||
          !_hasKeys(value, const {'version', 'name', 'active', 'books'}) ||
          value['version'] != version ||
          value['version'] is! int) {
        return null;
      }
      final name = value['name'];
      final active = value['active'];
      final rawBooks = value['books'];
      if (name is! String ||
          active is! int ||
          rawBooks is! List ||
          rawBooks.isEmpty ||
          rawBooks.length > maxBooks) {
        return null;
      }
      final books = <SharedWorkspaceBook>[];
      for (final rawBook in rawBooks) {
        final book = SharedWorkspaceBook._fromJson(rawBook);
        if (book == null) return null;
        books.add(book);
      }
      return SharedWorkspaceLink(
        name: name,
        books: books,
        activeIndex: active,
      );
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }
}

bool _hasKeys(Map<String, dynamic> value, Set<String> keys) =>
    value.length == keys.length && value.keys.every(keys.contains);
