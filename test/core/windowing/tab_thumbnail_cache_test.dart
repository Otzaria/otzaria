import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/tab_thumbnail_cache.dart';

final _imageHandles = <ui.Image>[];
final _caches = <TabThumbnailCache>[];

void _trackResources() {
  _imageHandles.clear();
  _caches.clear();
  addTearDown(() {
    for (final cache in _caches) {
      cache.dispose();
    }
    for (final image in _imageHandles) {
      if (!image.debugDisposed) image.dispose();
    }
  });
}

class _EqualTab {
  _EqualTab();

  @override
  bool operator ==(Object other) => other is _EqualTab;

  @override
  int get hashCode => 1;
}

Future<ui.Image> _image({int width = 2, int height = 2}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF174A80),
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width, height);
    _imageHandles.add(image);
    return image;
  } finally {
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(_trackResources);

  test(
    'a displayed clone survives cache disposal and owns its handle',
    () async {
      final tab = Object();
      final original = await _image();
      final cache = TabThumbnailCache(capture: (_) async => original);
      _caches.add(cache);
      cache.retainOnly([tab]);
      await cache.refresh(tab);
      final clone = cache.cloneFor(tab)!;
      _imageHandles.add(clone);

      expect(identical(original, clone), isFalse);
      cache.dispose();
      expect(original.debugDisposed, isTrue);
      expect(clone.debugDisposed, isFalse);
      expect((await clone.toByteData())!.lengthInBytes, 16);
      expect(cache.length, 0);
      expect(cache.bytes, 0);
    },
  );

  test('the least recently displayed thumbnail is evicted by count', () async {
    final tabs = List.generate(3, (_) => Object());
    final images = [await _image(), await _image(), await _image()];
    final cache = TabThumbnailCache(
      maxEntries: 2,
      capture: (tab) async => images[tabs.indexOf(tab)],
    );
    _caches.add(cache);
    cache.retainOnly(tabs);
    await cache.refresh(tabs[0]);
    await cache.refresh(tabs[1]);
    cache.cloneFor(tabs[0])!.dispose();
    await cache.refresh(tabs[2]);

    expect(images[1].debugDisposed, isTrue);
    expect(images[0].debugDisposed, isFalse);
    expect(cache.cloneFor(tabs[1]), isNull);
    expect(cache.length, 2);
    expect(cache.bytes, 32);
  });

  test(
    'the byte limit evicts an older image even below the count limit',
    () async {
      final tabs = [Object(), Object()];
      final images = [await _image(), await _image()];
      final cache = TabThumbnailCache(
        maxBytes: 24,
        capture: (tab) async => images[tabs.indexOf(tab)],
      );
      _caches.add(cache);
      cache.retainOnly(tabs);
      await cache.refresh(tabs[0]);
      await cache.refresh(tabs[1]);

      expect(images.first.debugDisposed, isTrue);
      expect(cache.length, 1);
      expect(cache.bytes, 16);
    },
  );

  test('an oversized refresh preserves the last usable thumbnail', () async {
    final tab = Object();
    final original = await _image();
    final oversized = await _image(width: 3, height: 3);
    var captures = 0;
    final cache = TabThumbnailCache(
      maxBytes: 20,
      capture: (_) async => captures++ == 0 ? original : oversized,
    );
    _caches.add(cache);
    cache.retainOnly([tab]);
    await cache.refresh(tab);
    await cache.refresh(tab);

    expect(oversized.debugDisposed, isTrue);
    expect(original.debugDisposed, isFalse);
    expect(cache.bytes, 16);
    final displayed = cache.cloneFor(tab)!;
    _imageHandles.add(displayed);
    expect(displayed.width, 2);
    displayed.dispose();
  });

  test(
    'missing and failed captures preserve an image and allow retry',
    () async {
      final tab = Object();
      final original = await _image();
      final replacement = await _image(width: 3);
      var captures = 0;
      final cache = TabThumbnailCache(
        capture: (_) {
          switch (captures++) {
            case 0:
              return Future.value(original);
            case 1:
              return Future<ui.Image?>.value();
            case 2:
              throw StateError('capture failed');
            default:
              return Future.value(replacement);
          }
        },
      );
      _caches.add(cache);
      cache.retainOnly([tab]);
      await cache.refresh(tab);
      await cache.refresh(tab);
      await expectLater(cache.refresh(tab), throwsStateError);
      expect(original.debugDisposed, isFalse);
      await cache.refresh(tab);

      expect(captures, 4);
      expect(original.debugDisposed, isTrue);
      expect(cache.bytes, 24);
    },
  );

  test('concurrent hover requests share one capture', () async {
    final tab = Object();
    final pending = Completer<ui.Image?>();
    var captures = 0;
    final cache = TabThumbnailCache(
      capture: (_) {
        captures++;
        return pending.future;
      },
    );
    _caches.add(cache);
    cache.retainOnly([tab]);
    final first = cache.refresh(tab);
    final second = cache.refresh(tab);
    expect(identical(first, second), isTrue);
    expect(captures, 1);
    pending.complete(await _image());
    await Future.wait([first, second]);
    expect(cache.length, 1);
  });

  test(
    'removed requests remain within the capture limit until drained',
    () async {
      final first = Object();
      final second = Object();
      final third = Object();
      final firstGate = Completer<ui.Image?>();
      final secondGate = Completer<ui.Image?>();
      final requests = <Object>[];
      final cache = TabThumbnailCache(
        capture: (tab) {
          requests.add(tab);
          return identical(tab, first)
              ? firstGate.future
              : identical(tab, second)
              ? secondGate.future
              : Future<ui.Image?>.value();
        },
      );
      _caches.add(cache);
      cache.retainOnly([first, second, third]);
      final firstRequest = cache.refresh(first);
      final secondRequest = cache.refresh(second);

      cache.retainOnly([third]);
      await cache.refresh(third);
      expect(requests, [first, second]);

      firstGate.complete(null);
      await firstRequest;
      await cache.refresh(third);
      expect(requests, [first, second, third]);
      secondGate.complete(null);
      await secondRequest;
    },
  );

  test(
    'a removed tab releases a late image without retaining its key',
    () async {
      final tab = Object();
      final pending = Completer<ui.Image?>();
      final cache = TabThumbnailCache(capture: (_) => pending.future);
      _caches.add(cache);
      cache.retainOnly([tab]);
      final capture = cache.refresh(tab);
      cache.retainOnly([]);
      final lateImage = await _image();
      pending.complete(lateImage);
      await capture;

      expect(lateImage.debugDisposed, isTrue);
      expect(cache.cloneFor(tab), isNull);
      expect(cache.length, 0);
      expect(cache.bytes, 0);
    },
  );

  test(
    'removing and readding an object does not publish its old request',
    () async {
      final tab = Object();
      final oldGate = Completer<ui.Image?>();
      final newGate = Completer<ui.Image?>();
      var calls = 0;
      final cache = TabThumbnailCache(
        capture: (_) => calls++ == 0 ? oldGate.future : newGate.future,
      );
      _caches.add(cache);
      cache.retainOnly([tab]);
      final oldRequest = cache.refresh(tab);
      cache.retainOnly([]);
      cache.retainOnly([tab]);
      final newRequest = cache.refresh(tab);
      final stale = await _image();
      oldGate.complete(stale);
      await oldRequest;

      expect(stale.debugDisposed, isTrue);
      expect(identical(cache.refresh(tab), newRequest), isTrue);
      final current = await _image(width: 3);
      newGate.complete(current);
      await newRequest;
      expect(calls, 2);
      final displayed = cache.cloneFor(tab)!;
      _imageHandles.add(displayed);
      expect(displayed.width, 3);
      displayed.dispose();
    },
  );

  test('disposal while capturing releases the arriving image', () async {
    final tab = Object();
    final pending = Completer<ui.Image?>();
    final cache = TabThumbnailCache(capture: (_) => pending.future);
    _caches.add(cache);
    cache.retainOnly([tab]);
    final capture = cache.refresh(tab);
    cache.dispose();
    final lateImage = await _image();
    pending.complete(lateImage);
    await capture;

    expect(lateImage.debugDisposed, isTrue);
    expect(cache.cloneFor(tab), isNull);
    await cache.refresh(tab);
    expect(cache.length, 0);
  });

  test('equal tab values retain independent images by identity', () async {
    final first = _EqualTab();
    final second = _EqualTab();
    final firstImage = await _image();
    final secondImage = await _image(width: 3);
    final cache = TabThumbnailCache(
      capture: (tab) async => identical(tab, first) ? firstImage : secondImage,
    );
    _caches.add(cache);
    cache.retainOnly([first, second]);
    await cache.refresh(first);
    await cache.refresh(second);
    expect(cache.length, 2);
    cache.retainOnly([second]);

    expect(firstImage.debugDisposed, isTrue);
    expect(secondImage.debugDisposed, isFalse);
    expect(cache.cloneFor(first), isNull);
    final displayed = cache.cloneFor(second)!;
    _imageHandles.add(displayed);
    expect(displayed.width, 3);
    displayed.dispose();
  });

  test(
    'a resize while capturing disposes the image before publication '
    '(issue #7443)',
    () async {
      final tab = Object();
      final original = await _image();
      final pending = Completer<ui.Image?>();
      var metrics = (const ui.Size(1280, 800), 1.0);
      final cache = TabThumbnailCache(
        capture: (_) => pending.future,
        windowMetrics: () => metrics,
      );
      _caches.add(cache);
      cache.retainOnly([tab]);
      final refresh = cache.refresh(tab);
      // הפריסה שצולמה היא של החלון הרחב; השינוי מגיע לפני שהתמונה מוכנה.
      metrics = (const ui.Size(820, 800), 1.0);
      pending.complete(original);
      await refresh;

      expect(original.debugDisposed, isTrue);
      expect(cache.bytes, 0);
      expect(cache.cloneFor(tab), isNull);
    },
  );
}
