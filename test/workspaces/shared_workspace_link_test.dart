import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/workspaces/shared_workspace_link.dart';

Map<String, Object?> _payload() => {
  'version': 1,
  'name': 'מראי מקומות — "א"',
  'active': 1,
  'books': <Map<String, Object?>>[
    {'kind': 'text', 'id': 7, 'title': 'בראשית', 'position': 0},
    {'kind': 'pdf', 'id': 8, 'title': 'דפוס ישן', 'position': 3},
  ],
};

String _encode(Map<String, Object?> payload) =>
    base64Url.encode(utf8.encode(jsonEncode(payload)));

void main() {
  test('round trip preserves Unicode, order, kinds and physical positions', () {
    final link = SharedWorkspaceLink.decode(_encode(_payload()))!;
    final uri = link.toUri();
    final restored = SharedWorkspaceLink.fromUri(uri)!;
    expect(uri.scheme, 'otzaria');
    expect(uri.host, 'open');
    expect(uri.path, '/workspace');
    expect(restored.name, 'מראי מקומות — "א"');
    expect(restored.activeIndex, 1);
    expect(restored.books.map((book) => book.id), [7, 8]);
    expect(restored.books.map((book) => book.position), [0, 3]);
    expect(restored.books.last.kind, SharedWorkspaceBookKind.pdf);
  });

  test('router returns a preview action and keeps existing book routes', () {
    final link = SharedWorkspaceLink.decode(_encode(_payload()))!;
    final action = ExternalUriRouter.parseUri(link.toUri());
    expect(action, isA<OpenSharedWorkspaceAction>());
    expect((action! as OpenSharedWorkspaceAction).workspace.books.length, 2);
    expect(
      ExternalUriRouter.parseUri(Uri.parse('otzaria://open/book/7?index=3')),
      isA<OpenBookAction>(),
    );
    expect(
      ExternalUriRouter.parseUri(Uri.parse('otzaria://open/workspace')),
      isNull,
    );
  });

  final invalid = <String, void Function(Map<String, Object?>)>{
    'unknown version': (value) => value['version'] = 2,
    'non-integer version': (value) => value['version'] = 1.0,
    'empty name': (value) => value['name'] = ' ',
    'oversized name': (value) => value['name'] = 'א' * 121,
    'unknown root state': (value) => value['tabs'] = [],
    'empty books': (value) => value['books'] = [],
    'out-of-range selection': (value) => value['active'] = 2,
    'negative selection': (value) => value['active'] = -1,
    'non-integer selection': (value) => value['active'] = 0.5,
    'too many references': (value) => value['books'] = List.generate(
      SharedWorkspaceLink.maxBooks + 1,
      (_) => {'kind': 'text', 'id': 7, 'title': 'בראשית', 'position': 0},
    ),
  };
  for (final entry in invalid.entries) {
    test('rejects ${entry.key} without partial decoding', () {
      final value = _payload();
      entry.value(value);
      expect(SharedWorkspaceLink.decode(_encode(value)), isNull);
    });
  }

  final invalidBook = <String, Map<String, Object?>>{
    'local path': {'path': '/private/book.pdf'},
    'foreign source': {'source': 'user'},
    'unknown kind': {'kind': 'ToolTab'},
    'negative id': {'id': -1},
    'non-integer id': {'id': '7'},
    'negative source line': {'position': -1},
    'oversized position': {'position': 0x80000000},
    'empty title': {'title': ''},
    'oversized title': {'title': 'א' * 301},
  };
  for (final entry in invalidBook.entries) {
    test('rejects book ${entry.key}', () {
      final value = _payload();
      final books = value['books']! as List<Map<String, Object?>>;
      books[0] = {...books[0], ...entry.value};
      expect(SharedWorkspaceLink.decode(_encode(value)), isNull);
    });
  }

  test('PDF page zero is invalid while source line zero is valid', () {
    final value = _payload();
    (value['books']! as List)[1] = {
      'kind': 'pdf',
      'id': 8,
      'title': 'דפוס ישן',
      'position': 0,
    };
    expect(SharedWorkspaceLink.decode(_encode(value)), isNull);
    expect(SharedWorkspaceLink.decode(_encode(_payload())), isNotNull);
  });

  test(
    'rejects malformed data, invalid UTF-8 and excessive input before use',
    () {
      for (final encoded in [
        '',
        '%',
        base64Url.encode([0xff]),
        base64Url.encode(utf8.encode('{')),
        'a' * (SharedWorkspaceLink.maxEncodedLength + 1),
      ]) {
        expect(SharedWorkspaceLink.decode(encoded), isNull);
      }
    },
  );

  test('rejects extra or duplicate query fields, fragments and authority', () {
    final valid = SharedWorkspaceLink.decode(_encode(_payload()))!.toUri();
    for (final uri in [
      valid.replace(query: '${valid.query}&data=x'),
      valid.replace(query: '${valid.query}&source=user'),
      valid.replace(fragment: 'extra'),
      valid.replace(userInfo: 'user'),
      valid.replace(port: 123),
      valid.replace(path: '/workspace/extra'),
    ]) {
      expect(SharedWorkspaceLink.fromUri(uri), isNull);
    }
  });

  test('copies the input list and preserves repeated references', () {
    const reference = SharedWorkspaceBook(
      kind: SharedWorkspaceBookKind.text,
      id: 7,
      title: 'בראשית',
      position: 4,
    );
    final books = [reference, reference];
    final link = SharedWorkspaceLink(
      name: 'שניים',
      books: books,
      activeIndex: 1,
    );
    books.clear();
    expect(link.books.length, 2);
    expect(() => link.books.add(reference), throwsUnsupportedError);
    final restored = SharedWorkspaceLink.fromUri(link.toUri())!;
    expect(restored.books.map((book) => book.id), [7, 7]);
    expect(restored.activeIndex, 1);
  });

  test(
    'encoded size is enforced without silently truncating the workspace',
    () {
      final link = SharedWorkspaceLink(
        name: 'גדול',
        books: List.generate(
          SharedWorkspaceLink.maxBooks,
          (index) => SharedWorkspaceBook(
            kind: SharedWorkspaceBookKind.text,
            id: index + 1,
            title: 'א' * SharedWorkspaceLink.maxTitleLength,
            position: 0,
          ),
        ),
        activeIndex: 0,
      );
      expect(link.toUri, throwsFormatException);
    },
  );
}
