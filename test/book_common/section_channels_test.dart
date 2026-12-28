import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/highlights/section_channels.dart';

class _Source extends ChangeNotifier {
  void fire() => notifyListeners();

  @override
  bool get hasListeners => super.hasListeners;
}

void main() {
  test('a section notifies only its own listeners', () {
    final channels = SectionChannels<int>();
    var three = 0;
    var five = 0;
    channels.listenable(3).addListener(() => three++);
    channels.listenable(5).addListener(() => five++);

    channels.notify(3);
    channels.notify(7);
    expect((three: three, five: five), (three: 1, five: 0));

    channels.notifyWhere((section) => section > 4);
    expect((three: three, five: five), (three: 1, five: 1));

    channels.notifyAll();
    expect((three: three, five: five), (three: 2, five: 2));
  });

  test('a channel closes with its last listener', () {
    var idle = 0;
    final listened = <int>[];
    late final SectionChannels<int> channels;
    channels = SectionChannels(
      onListen: (section) =>
          listened.add(channels.isEmpty ? -section : section),
      onIdle: () => idle++,
    );
    void a() {}
    void b() {}

    channels.addListener(1, a);
    channels.addListener(1, b);
    expect(listened, [-1, 1]);
    expect(channels.keys, [1]);

    expect(channels.removeListener(1, a), isFalse);
    expect(channels.keys, [1]);
    expect(channels.removeListener(1, b), isTrue);
    expect(channels.isEmpty, isTrue);
    expect(idle, 1);

    // מפתח שאין לו ערוץ אינו נספר.
    expect(channels.removeListener(1, a), isFalse);
    expect(idle, 1);
  });

  test('a channel follows its source only while it is open', () {
    final sources = <int, _Source>{};
    final channels = SectionChannels<int>(
      source: (section) => sources.putIfAbsent(section, _Source.new),
    );
    var heard = 0;
    void listener() => heard++;

    channels.addListener(2, listener);
    channels.addListener(2, listener);
    expect(sources.keys, [2]);
    sources[2]!.fire();
    expect(heard, 2);

    channels
      ..removeListener(2, listener)
      ..removeListener(2, listener);
    expect(sources[2]!.hasListeners, isFalse);
    sources[2]!.fire();
    expect(heard, 2);
  });

  test('equal keys give equal listenables, other owners do not', () {
    final channels = SectionChannels<({String book, int section})>();
    final other = SectionChannels<({String book, int section})>();
    const key = (book: 'בראשית', section: 4);

    expect(channels.listenable(key), channels.listenable(key));
    expect(
      channels.listenable(key).hashCode,
      channels.listenable(key).hashCode,
    );
    expect(
      channels.listenable(key),
      isNot(channels.listenable((book: 'בראשית', section: 5))),
    );
    expect(channels.listenable(key), isNot(other.listenable(key)));
  });

  test('a listenable adds to and removes from its own section', () {
    final channels = SectionChannels<int>();
    var heard = 0;
    void listener() => heard++;
    final listenable = channels.listenable(9)..addListener(listener);
    channels.notify(9);
    listenable.removeListener(listener);
    channels.notify(9);
    expect(heard, 1);
    expect(channels.isEmpty, isTrue);
  });
}
