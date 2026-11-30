import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/copy_utils.dart';

void main() {
  const source = 'כ\u05c7ּל־הָעָ֖ם שָׁמַע';
  const compatible = 'כ\u05b8ּל־הָעָ֖ם שָׁמַע';

  test('the default preserves qamats qatan and all other marks', () {
    expect(
      CopyUtils.applyCopyPreferences(text: source, replaceHolyNames: false),
      source,
    );
    final pair = CopyUtils.applyCopyPreferencesForClipboard(
      plainText: source,
      htmlText: '<b>$source</b>',
      replaceHolyNames: false,
    );
    expect(pair.plainText, source);
    expect(pair.htmlText, '<b>$source</b>');
  });

  test('the explicit preference changes only U+05C7 in the copy', () {
    expect(
      CopyUtils.applyCopyPreferences(
        text: source,
        replaceHolyNames: false,
        convertQamatsQatan: true,
      ),
      compatible,
    );
    expect(source.codeUnits.where((unit) => unit == 0x05c7), hasLength(1));
  });

  test('regular qamats, other vowels and unvocalized text stay unchanged', () {
    const text = 'בָּרָ֣א בְּרֵאשִׁ֖ית אֱלֹהִ֑ים; שלום 123';
    expect(
      CopyUtils.applyCopyPreferences(
        text: text,
        replaceHolyNames: false,
        convertQamatsQatan: true,
      ),
      text,
    );
  });

  test('empty text and empty HTML remain empty', () {
    final pair = CopyUtils.applyCopyPreferencesForClipboard(
      plainText: '',
      htmlText: '',
      replaceHolyNames: false,
      convertQamatsQatan: true,
    );
    expect(pair, (plainText: '', htmlText: ''));
  });

  test('HTML converts visible text without changing attributes or links', () {
    const attribute = 'כ\u05c7ל';
    final pair = CopyUtils.applyCopyPreferencesForClipboard(
      plainText: source,
      htmlText:
          '<a href="https://example.test/$attribute" '
          'title="$attribute"><span data-source="$attribute">$source</span></a>',
      replaceHolyNames: false,
      convertQamatsQatan: true,
    );
    final fragment = html_parser.parseFragment(pair.htmlText);
    expect(pair.plainText, compatible);
    expect(fragment.text, compatible);
    expect(
      fragment.querySelector('span')!.attributes['data-source'],
      attribute,
    );
    expect(fragment.querySelector('a')!.attributes['title'], attribute);
    expect(
      fragment.querySelector('a')!.attributes['href'],
      'https://example.test/$attribute',
    );
  });

  test('an entity in a text node is converted with inline markup intact', () {
    final pair = CopyUtils.applyCopyPreferencesForClipboard(
      plainText: 'כ\u05c7ל & עָם',
      htmlText: '<b>כ&#1479;ל</b> &amp; <i>עָם</i>',
      replaceHolyNames: false,
      convertQamatsQatan: true,
    );
    final fragment = html_parser.parseFragment(pair.htmlText);
    expect(pair.plainText, 'כ\u05b8ל & עָם');
    expect(fragment.text, pair.plainText);
    expect(fragment.querySelector('b')!.text, 'כ\u05b8ל');
    expect(fragment.querySelector('i')!.text, 'עָם');
  });

  test('qamats separated from the letter by markup is converted', () {
    final pair = CopyUtils.applyCopyPreferencesForClipboard(
      plainText: 'כ\u05c7ל',
      htmlText: '<b>כ</b><i>\u05c7</i>ל',
      replaceHolyNames: false,
      convertQamatsQatan: true,
    );
    final fragment = html_parser.parseFragment(pair.htmlText);
    expect(pair.plainText, 'כ\u05b8ל');
    expect(fragment.text, pair.plainText);
    expect(fragment.querySelector('b')!.text, 'כ');
    expect(fragment.querySelector('i')!.text, '\u05b8');
  });

  test('plain multiline HTML payload keeps the same line breaks', () {
    const text = '$source\n$source';
    final pair = CopyUtils.applyCopyPreferencesForClipboard(
      plainText: text,
      htmlText: text,
      replaceHolyNames: false,
      convertQamatsQatan: true,
    );
    expect(pair.plainText, '$compatible\n$compatible');
    expect(pair.htmlText, pair.plainText);
  });

  test(
    'removing vowels still removes qamats qatan instead of restoring it',
    () {
      expect(
        CopyUtils.applyCopyPreferences(
          text: 'כ\u05c7ּל הָעָם',
          replaceHolyNames: false,
          removeNikud: true,
          convertQamatsQatan: true,
        ),
        'כל העם',
      );
    },
  );

  test('a full copy profile and the compatibility preference compose', () {
    const profile = TextDisplayProfile(punctuation: MarkVisibility.hide);
    expect(
      CopyUtils.applyCopyPreferences(
        text: 'כ\u05c7ל, עָם.',
        replaceHolyNames: false,
        profile: profile,
        convertQamatsQatan: true,
      ),
      // The existing punctuation profile preserves a final period.
      'כ\u05b8ל עָם.',
    );
  });

  test('display profile application preserves the source qamats', () {
    const profile = TextDisplayProfile();
    expect(applyTextDisplayProfile(source, profile), source);
    expect(
      CopyUtils.applyCopyPreferences(
        text: source,
        replaceHolyNames: false,
        profile: profile,
        convertQamatsQatan: true,
      ),
      compatible,
    );
    expect(applyTextDisplayProfile(source, profile), source);
  });
}
