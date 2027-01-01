part of 'selected_line_links_view_test.dart';

void _keyTests() {
  group('buildSelectedLinkRenderSettings', () {
    test('passes removeNikud through to link content rendering', () {
      final settings = SettingsState.initial();

      final renderSettings = buildSelectedLinkRenderSettings(
        settingsState: settings,
        displayProfile: const TextDisplayProfile(nikud: MarkVisibility.hide),
        searchText: '',
      );

      expect(renderSettings.removeNikud, isTrue);
    });

    test('follows teamim visibility setting for link content rendering', () {
      final settings = SettingsState.initial().copyWith(showTeamim: false);

      final renderSettings = buildSelectedLinkRenderSettings(
        settingsState: settings,
        displayProfile: const TextDisplayProfile(teamim: TeamimVisibility.hide),
        searchText: 'שלום',
      );

      expect(renderSettings.removeTeamim, isTrue);
      expect(renderSettings.searchText, 'שלום');
    });

    test('justifies link content rendering', () {
      final settings = SettingsState.initial();

      final renderSettings = buildSelectedLinkRenderSettings(
        settingsState: settings,
        displayProfile: TextDisplayProfile.defaults,
        searchText: '',
      );

      expect(renderSettings.justifyText, isTrue);
    });
  });

  group('buildSelectedLinksSearchKey', () {
    test(
      'changes when the links change even if the list length stays the same',
      () {
        final firstLinks = [
          Link(
            heRef: 'א',
            index1: 1,
            path2: '/books/alpha.txt',
            index2: 1,
            connectionType: 'reference',
          ),
        ];
        final secondLinks = [
          Link(
            heRef: 'ב',
            index1: 1,
            path2: '/books/beta.txt',
            index2: 1,
            connectionType: 'reference',
          ),
        ];

        final firstKey = buildSelectedLinksSearchKey(
          searchQuery: 'חיפוש',
          searchInContent: false,
          links: firstLinks,
        );
        final secondKey = buildSelectedLinksSearchKey(
          searchQuery: 'חיפוש',
          searchInContent: false,
          links: secondLinks,
        );

        expect(firstKey, isNot(secondKey));
      },
    );

    test('changes for the same target when source line changes', () {
      final firstLinks = [
        Link(
          heRef: 'אותו יעד',
          index1: 1,
          path2: '/books/alpha.txt',
          index2: 372,
          connectionType: 'reference',
        ),
      ];
      final secondLinks = [
        Link(
          heRef: 'אותו יעד',
          index1: 2,
          path2: '/books/alpha.txt',
          index2: 372,
          connectionType: 'reference',
        ),
      ];

      final firstKey = buildSelectedLinksSearchKey(
        searchQuery: 'חיפוש',
        searchInContent: false,
        links: firstLinks,
      );
      final secondKey = buildSelectedLinksSearchKey(
        searchQuery: 'חיפוש',
        searchInContent: false,
        links: secondLinks,
      );

      expect(firstKey, isNot(secondKey));
    });

    test('changes when the link type filter changes', () {
      final links = [
        Link(
          heRef: 'א',
          index1: 1,
          path2: '/books/alpha.txt',
          index2: 1,
          connectionType: 'reference',
        ),
      ];

      final noFilter = buildSelectedLinksSearchKey(
        searchQuery: '',
        searchInContent: false,
        links: links,
      );
      final withFilter = buildSelectedLinksSearchKey(
        searchQuery: '',
        searchInContent: false,
        links: links,
        selectedLinkTypes: const {'REFERENCE'},
      );
      final otherFilter = buildSelectedLinksSearchKey(
        searchQuery: '',
        searchInContent: false,
        links: links,
        selectedLinkTypes: const {'QUOTATION'},
      );

      expect(noFilter, isNot(withFilter));
      expect(withFilter, isNot(otherFilter));
    });

    test('משתנה כשבחירת הדור משתנה', () {
      final links = [
        Link(
          heRef: 'א',
          index1: 1,
          path2: '/books/alpha.txt',
          index2: 1,
          connectionType: 'reference',
        ),
      ];

      String keyFor(Set<String> types) => buildSelectedLinksSearchKey(
        searchQuery: '',
        searchInContent: false,
        links: links,
        selectedLinkTypes: types,
      );

      expect(keyFor(const {}), isNot(keyFor(const {'ERA:RISHONIM'})));
      expect(
        keyFor(const {'ERA:RISHONIM'}),
        isNot(keyFor(const {'ERA:ACHARONIM'})),
      );
      expect(
        keyFor(const {'ERA:RISHONIM'}),
        isNot(keyFor(const {'EIN_MISHPAT'})),
      );
    });

    test('is stable regardless of the filter set iteration order', () {
      final links = [
        Link(
          heRef: 'א',
          index1: 1,
          path2: '/books/alpha.txt',
          index2: 1,
          connectionType: 'reference',
        ),
      ];

      final first = buildSelectedLinksSearchKey(
        searchQuery: '',
        searchInContent: false,
        links: links,
        selectedLinkTypes: {'QUOTATION', 'REFERENCE'},
      );
      final second = buildSelectedLinksSearchKey(
        searchQuery: '',
        searchInContent: false,
        links: links,
        selectedLinkTypes: {'REFERENCE', 'QUOTATION'},
      );

      expect(first, second);
    });
  });

  group('buildSelectedLinkInstanceKey', () {
    test('differs for repeated target links from different source lines', () {
      final firstLink = Link(
        heRef: 'אותו יעד',
        index1: 1,
        path2: '/books/alpha.txt',
        index2: 372,
        connectionType: 'reference',
      );
      final secondLink = Link(
        heRef: 'אותו יעד',
        index1: 2,
        path2: '/books/alpha.txt',
        index2: 372,
        connectionType: 'reference',
      );

      expect(
        buildSelectedLinkInstanceKey(firstLink),
        isNot(buildSelectedLinkInstanceKey(secondLink)),
      );
      expect(
        buildSelectedLinkContentKey(firstLink),
        buildSelectedLinkContentKey(secondLink),
      );
    });
  });

  test('כל מפתחות הקישור מבחינים בין מסדים ובין ספרים באותו מסד', () {
    final links = [
      for (final source in [
        BookSource.official,
        BookSource.user,
        BookSource.attached('library-a'),
        BookSource.attached('library-b'),
      ])
        for (final id in [2, 3])
          Link(
            heRef: 'אותה הפניה',
            index1: 1,
            path2: 'ספר משותף',
            index2: 1,
            connectionType: LinkTypes.mesoratHashas,
            targetSource: source,
            targetBookId: id,
            targetCategoryId: 2,
          ),
    ];
    for (final keyOf in [
      buildSelectedLinkContentKey,
      buildSelectedLinkInstanceKey,
      buildSelectedLinkTargetKey,
    ]) {
      expect(links.map(keyOf).toSet(), hasLength(links.length));
    }
  });

  group('dedupeLinksByTarget', () {
    Link linkTo({
      required String title,
      int index1 = 1,
      int index2 = 372,
      String type = 'reference',
      int? index2End,
      String? targetFileType,
      BookSource targetSource = BookSource.official,
      int? targetBookId,
      int? targetCategoryId,
    }) => Link(
      heRef: 'הפניה',
      index1: index1,
      path2: '/books/$title.txt',
      index2: index2,
      index2End: index2End,
      connectionType: type,
      targetFileType: targetFileType,
      targetSource: targetSource,
      targetBookId: targetBookId,
      targetCategoryId: targetCategoryId,
    );

    test('אותו קטע-יעד מכמה שורות מקור ממוזג לפריט אחד', () {
      final deduped = dedupeLinksByTarget([
        linkTo(title: 'אוצר מדרשים', index1: 91),
        linkTo(title: 'אוצר מדרשים', index1: 94),
        linkTo(title: 'אוצר מדרשים', index1: 98),
      ]);

      expect(deduped, hasLength(1));
      expect(deduped.single.index1, 91);
    });

    test('קטעי יעד שונים באותו ספר נשארים בנפרד', () {
      final deduped = dedupeLinksByTarget([
        linkTo(title: 'אוצר מדרשים', index2: 372),
        linkTo(title: 'אוצר מדרשים', index2: 5473),
      ]);

      expect(deduped, hasLength(2));
    });

    test('אותו קטע-יעד בסוגי חיבור שונים אינו ממוזג', () {
      final deduped = dedupeLinksByTarget([
        linkTo(title: 'ראשונים א', type: 'QUOTATION'),
        linkTo(title: 'ראשונים א', type: 'EIN_MISHPAT'),
      ]);

      expect(deduped, hasLength(2));
    });

    test('קישור-טווח נפרד מקישור לשורה בודדת באותו קטע', () {
      final deduped = dedupeLinksByTarget([
        linkTo(title: 'ראשונים א'),
        linkTo(title: 'ראשונים א', index2End: 375),
      ]);

      expect(deduped, hasLength(2));
    });

    test('מהדורות שונות של אותו קטע נשארות בנפרד', () {
      final deduped = dedupeLinksByTarget([
        linkTo(title: 'ראשונים א', targetFileType: 'txt'),
        linkTo(title: 'ראשונים א', targetFileType: 'pdf'),
      ]);

      expect(deduped, hasLength(2));
    });

    test('מקורות יעד שונים נשארים נפרדים גם כששאר הזהות זהה', () {
      final sources = [
        BookSource.official,
        BookSource.user,
        BookSource.attached('library-a'),
        BookSource.attached('library-b'),
      ];
      final links = [
        for (final source in sources)
          linkTo(
            title: 'רש״י',
            targetSource: source,
            targetBookId: 2,
            targetCategoryId: 2,
          ),
      ];

      expect(dedupeLinksByTarget(links), links);
      expect(
        dedupeLinksByTarget([
          ...links,
          for (final source in sources)
            linkTo(
              title: 'רש״י',
              index1: 2,
              targetSource: source,
              targetBookId: 2,
              targetCategoryId: 2,
            ),
        ]),
        links,
      );
    });

    test('ספרים שונים באותו מקור ובאותה קטגוריה נשארים נפרדים', () {
      final links = [
        for (final id in [2, 3])
          linkTo(title: 'רש״י', targetBookId: id, targetCategoryId: 2),
      ];
      expect(dedupeLinksByTarget(links), links);
    });

    test('קטגוריות שונות באותו מקור נשארות נפרדות', () {
      final links = [
        for (final id in [2, 3]) linkTo(title: 'רש״י', targetCategoryId: id),
      ];
      expect(dedupeLinksByTarget(links), links);
    });

    test('הסדר הנתון נשמר', () {
      final deduped = dedupeLinksByTarget([
        linkTo(title: 'ב'),
        linkTo(title: 'א'),
        linkTo(title: 'ב', index1: 2),
      ]);

      expect(deduped.map((link) => link.path2), [
        '/books/ב.txt',
        '/books/א.txt',
      ]);
    });
  });

  group('buildLinkChipKeys', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    test('סוג ייעודי מקבל צ׳יפ אחד לכל הווריאנטים שלו', () {
      final keys = buildLinkChipKeys([
        _link(title: 'ראשונים א', type: 'QUOTATION'),
        _link(title: 'ראשונים ב', type: 'quotation auto'),
        _link(title: 'ראשונים ג', type: 'QUOTATION_AUTO_TANAKH'),
        _link(title: 'ראשונים ד', type: 'EIN_MISHPAT'),
      ]);

      expect(keys, ['EIN_MISHPAT', 'QUOTATION']);
    });

    test('סוגים חסרי משמעות מקובצים לפי דור ספר היעד', () {
      final keys = buildLinkChipKeys([
        _link(title: 'בראשית', type: 'REFERENCE'),
        _link(title: 'ראשונים א', type: 'other'),
        _link(title: 'ראשונים ב', type: 'RELATED'),
        _link(title: 'אחרונים א', type: 'NONE'),
      ]);

      expect(keys, ['ERA:TORAHSHEBICHTAV', 'ERA:RISHONIM', 'ERA:ACHARONIM']);
    });

    test('סוגים ייעודיים מוצגים לפני הדורות, והדורות לפי order', () {
      final keys = buildLinkChipKeys([
        _link(title: 'זמננו א', type: 'REFERENCE'),
        _link(title: 'ראשונים א', type: 'OTHER'),
        _link(title: 'חז"ל א', type: 'RELATED'),
        _link(title: 'בראשית', type: 'REFERENCE'),
        _link(title: 'ראשונים ב', type: 'ALLUSION'),
        _link(title: 'ראשונים ג', type: 'EIN_MISHPAT'),
      ]);

      expect(keys, [
        'EIN_MISHPAT',
        'ALLUSION',
        'ERA:TORAHSHEBICHTAV',
        'ERA:CHAZAL',
        'ERA:RISHONIM',
        'ERA:MODERN',
      ]);
    });

    test('סוג לא-מוכר מוצג אחרי הסוגים הייעודיים ולפני הדורות', () {
      final keys = buildLinkChipKeys([
        _link(title: 'ראשונים א', type: 'REFERENCE'),
        _link(title: 'ראשונים ב', type: 'MYSTERY_TYPE'),
        _link(title: 'ראשונים ג', type: 'EIN_MISHPAT'),
      ]);

      expect(keys, ['EIN_MISHPAT', 'MYSTERY_TYPE', 'ERA:RISHONIM']);
    });

    test('מטמון דורות קר — הכל נופל ל"ספרים נוספים" ללא קריסה', () {
      CommentaryService.clearEraCache();

      final keys = buildLinkChipKeys([
        _link(title: 'בראשית', type: 'REFERENCE'),
        _link(title: 'ראשונים א', type: 'OTHER'),
      ]);

      expect(keys, ['ERA:OTHER']);
      expect(CommentaryService.chipKeyLabel(keys.single), 'ספרים נוספים');
    });

    test('SOURCE מקבל צ׳יפ "מקור" ראשון, לפני כל סוג ייעודי אחר', () {
      final keys = buildLinkChipKeys([
        _link(title: 'ראשונים א', type: 'ALLUSION'),
        _link(title: 'ראשונים ב', type: 'EIN_MISHPAT'),
        _link(title: 'ראשונים ג', type: 'SOURCE'),
        _link(title: 'ראשונים ד', type: 'REFERENCE'),
      ]);

      expect(CommentaryService.chipKeyLabel(keys.first), 'מקור');
      expect(keys, ['SOURCE', 'EIN_MISHPAT', 'ALLUSION', 'ERA:RISHONIM']);
    });

    test('SOURCE אינו מקובץ לפי דור אלא נשאר סוג ייעודי', () {
      expect(
        CommentaryService.linkChipKey(_link(title: 'בראשית', type: 'source')),
        'SOURCE',
      );
    });

    test('סדר הצ׳יפים הייעודיים כולו', () {
      final keys = buildLinkChipKeys([
        for (final type in const [
          'ALT_TOC',
          'ALLUSION',
          'FOOTNOTES',
          'SUMMARY',
          'LITURGY',
          'LAW',
          'QUOTATION',
          'MISHNAH_IN_TALMUD',
          'MESORAT_HASHAS',
          'SIFREI_MITZVOT',
          'EIN_MISHPAT',
          'SOURCE',
        ])
          _link(title: 'ראשונים א', type: type),
      ]);

      expect(keys, [
        'SOURCE',
        'EIN_MISHPAT',
        'SIFREI_MITZVOT',
        'MESORAT_HASHAS',
        'MISHNAH_IN_TALMUD',
        'QUOTATION',
        'LAW',
        'LITURGY',
        'SUMMARY',
        'FOOTNOTES',
        'ALLUSION',
        'ALT_TOC',
      ]);
    });
  });

  group('effectiveSelectedLinkTypes', () {
    const availableKeys = ['EIN_MISHPAT', 'ERA:RISHONIM'];

    test('בחירה ריקה נשארת ריקה', () {
      expect(
        effectiveSelectedLinkTypes(
          selectedTypes: const {},
          availableKeys: availableKeys,
        ),
        isEmpty,
      );
    });

    test('משאירה רק מפתחות שקיימים בצ׳יפים', () {
      expect(
        effectiveSelectedLinkTypes(
          selectedTypes: const {'ERA:RISHONIM', 'MESORAT_HASHAS'},
          availableKeys: availableKeys,
        ),
        {'ERA:RISHONIM'},
      );
    });

    test('בחירה שכולה מיושנת מתאפסת = הצג הכל', () {
      expect(
        effectiveSelectedLinkTypes(
          selectedTypes: const {'REFERENCE', 'QUOTATION_AUTO'},
          availableKeys: availableKeys,
        ),
        isEmpty,
      );
    });
  });

  group('applyChipSelectionDelta', () {
    test('הוספת צ׳יפ משמרת מפתחות שאינם בקטע הנוכחי', () {
      expect(
        applyChipSelectionDelta(
          savedTypes: const {'ERA:RISHONIM', 'EIN_MISHPAT'},
          effectiveTypes: const {'EIN_MISHPAT'},
          newSelection: const {'EIN_MISHPAT', 'QUOTATION'},
        ),
        {'ERA:RISHONIM', 'EIN_MISHPAT', 'QUOTATION'},
      );
    });

    test('הסרת צ׳יפ מסירה רק אותו', () {
      expect(
        applyChipSelectionDelta(
          savedTypes: const {'ERA:RISHONIM', 'EIN_MISHPAT'},
          effectiveTypes: const {'EIN_MISHPAT'},
          newSelection: const {},
        ),
        {'ERA:RISHONIM'},
      );
    });

    test('לחיצה ראשונה כשהבחירה ריקה בוחרת רק את הנלחץ', () {
      expect(
        applyChipSelectionDelta(
          savedTypes: const {},
          effectiveTypes: const {},
          newSelection: const {'QUOTATION'},
        ),
        {'QUOTATION'},
      );
    });
  });

  group('splitChipKeysByAxis', () {
    test('מפריד סוגים מדורות ושומר על הסדר בכל ציר', () {
      final axes = splitChipKeysByAxis(const [
        'EIN_MISHPAT',
        'QUOTATION',
        'ON_BOOK',
        'ERA:TORAH_SHEBICHTAV',
        'ERA:RISHONIM',
      ]);

      expect(axes.types, ['EIN_MISHPAT', 'QUOTATION', 'ON_BOOK']);
      expect(axes.eras, ['ERA:TORAH_SHEBICHTAV', 'ERA:RISHONIM']);
    });

    test('ON_BOOK משויך לציר הסוגים', () {
      expect(splitChipKeysByAxis(const ['ON_BOOK']).types, ['ON_BOOK']);
      expect(splitChipKeysByAxis(const ['ON_BOOK']).eras, isEmpty);
    });

    test('רק סוגים / רק דורות / רשימה ריקה', () {
      expect(splitChipKeysByAxis(const ['QUOTATION']).eras, isEmpty);
      expect(splitChipKeysByAxis(const ['ERA:RISHONIM']).types, isEmpty);
      expect(splitChipKeysByAxis(const []).types, isEmpty);
      expect(splitChipKeysByAxis(const []).eras, isEmpty);
    });
  });
}
