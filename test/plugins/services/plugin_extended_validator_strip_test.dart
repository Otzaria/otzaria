import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_extended_validator.dart';

String _strip(String text) =>
    PluginExtendedValidator.stripCommentsForScan(text);

void main() {
  group('stripCommentsForScan', () {
    test('drops block, HTML and line comments', () {
      expect(
        _strip('a(); /* x */ b(); <!-- y --> c(); // z\nd();'),
        'a();  b();  c(); \nd();',
      );
    });

    test('keeps a URL inside a string', () {
      const code = 'const u = "https://example.com/a"; f(u);';
      expect(_strip(code), code);
    });

    test('keeps comment markers inside strings', () {
      const code =
          'a("/* not */"); b(\'<!-- no -->\'); c(`// no \${x}`); '
          r'd("say \"//\"");';
      expect(_strip(code), code);
    });

    test('removes a regex containing `//` and `[/]`', () {
      expect(
        _strip(r"const r = /https?:\/\/[/a-z]+/gi; Otzaria.call('a.b');"),
        "const r =  ; Otzaria.call('a.b');",
      );
    });

    test('removes a regex after a keyword or `=>`', () {
      expect(_strip('return /a/.test(s)'), 'return  .test(s)');
      expect(_strip('x => /a/'), 'x =>  ');
      expect(_strip('returns /a/ b'), 'returns /a/ b');
      expect(_strip('return\u2003/a/'), 'return\u2003 ');
      expect(_strip('return\uFEFF/a/'), 'return\uFEFF ');
    });

    test('division is not a regex', () {
      const code = 'const x = a / b; const y = (c) / d / e; z = f[0]';
      expect(_strip(code), code);
      expect(_strip('n = a / 2 // half'), 'n = a / 2 ');
    });

    test('leading unary plus and minus do not read before the source', () {
      expect(_strip('+function() {}(); // gone'), '+function() {}(); ');
      expect(_strip('-function() {}(); // gone'), '-function() {}(); ');
    });

    test('division after `]` or `++` keeps the following code', () {
      const minified = 'n=e[t]/2,Otzaria.call("fs.read"),u="a/b"';
      expect(_strip(minified), minified);
      const code = "z = f[0] / 2; Otzaria.call('a.b'); u = \"a/b\"";
      expect(_strip(code), code);
      const increment = "i++ / 2; Otzaria.call('a.b'); u = 'a/b'";
      expect(_strip(increment), increment);
    });

    test(
      'a binary operator after postfix increment or decrement opens a regex',
      () {
        expect(_strip('i+++/a/'), 'i+++ ');
        expect(_strip('i---/a/'), 'i--- ');
      },
    );

    test('HTML: gershayim in text do not hide a commented script', () {
      const page =
          "<p>רמב\"ם</p>\n<!-- <script>Otzaria.call('a.b')</script> -->\n<p>\"</p>";
      expect(
        PluginExtendedValidator.stripCommentsForScan(page, html: true),
        isNot(contains('Otzaria')),
      );
    });

    test('repeated failing regex starts are not quadratic', () {
      final code = '(/[' * 200000;
      final stopwatch = Stopwatch()..start();
      _strip(code);
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('long regex keeps escapes, character classes and flags in sync', () {
      final prefix = 'x = /[${'a' * 4096}';
      expect(_strip(prefix + r'\/\][/]+]\/\\/g; f();'), 'x =  ; f();');
    });

    test('long unterminated regex leaves the next line available', () {
      final line = 'x = /[${'a' * 4096}';
      expect(_strip('$line\r\ny = /a/;'), '$line\r\ny =  ;');
    });

    test('a regex does not span lines', () {
      const code = 'x = /a\nb/';
      expect(_strip(code), code);
    });

    test('unterminated string keeps the quote and strips later comments', () {
      expect(_strip('x = "a; // gone\ny();'), 'x = "a; \ny();');
      expect(_strip("f('abc"), "f('abc");
    });

    test('unterminated comment at EOF is kept', () {
      expect(_strip('a(); /* open'), 'a(); /* open');
      expect(_strip('a(); <!-- open'), 'a(); <!-- open');
    });

    test('a multi-megabyte single line is scanned in linear time', () {
      final line =
          r'x = "s//"; y = /r\/[/]/g; z = a / b; /* c */ w = `t`; ' * 80000;
      final code = "$line Otzaria.call('library.findBooks');";
      expect(code.length, greaterThan(4000000));

      final stopwatch = Stopwatch()..start();
      final result = _strip(code);
      stopwatch.stop();

      expect(result, endsWith(" Otzaria.call('library.findBooks');"));
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 3)));
    });
  });
}
