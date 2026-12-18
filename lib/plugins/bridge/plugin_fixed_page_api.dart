import 'dart:math' as math;

import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/plugins/utils/plugin_args.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/fixed_page_session.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_layout_export.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// `reader.*FixedPage*`: מידע, ניווט ופריסה של צורת הדף בחלונית הקריאה.
/// טקסט הריצות עובר את הגנת המקורות של העתקה (fixedPageTextRelease).
class PluginFixedPageApi {
  PluginFixedPageApi(this._readingPane);

  final OpenedTab? Function() _readingPane;

  static const eventTopic = 'reader.fixedPageChanged';
  static const maxPagesPerCall = 500;
  static const defaultPagesPerCall = 100;

  static Never _invalid(String detail) =>
      throw Exception('error.invalid_params: $detail');

  Future<dynamic> handle(String action, Map<String, dynamic> args) async {
    final pane = _readingPane();
    final tab = pane is TextBookTab ? pane : null;
    switch (action) {
      case 'getFixedPageInfo':
        return infoJson(tab);
      case 'getFixedPagePages':
        return _pages(_ready(tab), args);
      case 'goToFixedPage':
        return _goTo(_ready(tab), args);
      case 'setFixedPageView':
        return _setView(tab, args);
      case 'getFixedPageLayout':
        return _layout(tab, args);
    }
    throw Exception('error.unknown_method: Unknown method: reader.$action');
  }

  static FixedPageReaderSession _ready(TextBookTab? tab) {
    final state = tab?.bloc.state;
    if (state is! TextBookLoaded || !state.showFixedPageView) {
      throw Exception('error.unsupported: The fixed page view is not active');
    }
    final session = _sessionOf(tab);
    if (session == null || !session.isReady) {
      throw Exception('error.unavailable: The fixed page is still loading');
    }
    return session;
  }

  static FixedPageReaderSession? _sessionOf(TextBookTab? tab) =>
      tab == null ? null : DafReaderCommands.forTab(tab)?.fixedPage;

  static Map<String, dynamic> pageJson(FixedPageReaderSession session, int i) {
    final entry = session.entry(i);
    final position = TalmudDafPosition.fromStem(entry.stem);
    return {
      'index': entry.index,
      'stem': entry.stem,
      'label': entry.label,
      'daf': position?.daf,
      'amud': position == null ? null : (position.isAmudBet ? 'b' : 'a'),
    };
  }

  static Map<String, dynamic>? editionJson(FixedPageReaderSession session) {
    final edition = session.edition;
    if (edition == null) return null;
    return {
      'id': edition.id,
      'name': edition.name,
      'volume': edition.volume,
      'rendererVersion': kDafRendererVersion,
      'maxPageFormatVersion': kDafMaxPageFormatVersion,
    };
  }

  /// מצב צורת הדף בלשונית [tab]; גם תוכן האירוע `reader.fixedPageChanged`.
  static Map<String, dynamic> infoJson(TextBookTab? tab) {
    final state = tab?.bloc.state;
    final loaded = state is TextBookLoaded ? state : null;
    final active = loaded?.showFixedPageView ?? false;
    final session = active ? _sessionOf(tab) : null;
    final ready = session != null && session.isReady;
    final book = tab?.book;
    return {
      'available':
          active ||
          (loaded != null && TalmudDafAvailability.supports(loaded.book)),
      'active': active,
      'ready': ready,
      'tabId': tab == null
          ? null
          : PluginCorrectionSessionService.tabIdFor(tab),
      'bookId': book?.title,
      'bookUid': book == null ? null : PluginBookIdentity.uidOf(book),
      'id': book?.id,
      'type': book == null ? null : PluginBookIdentity.typeOf(book),
      'source': book == null ? null : PluginBookIdentity.sourceOf(book),
      'edition': ready ? editionJson(session) : null,
      'pageCount': ready ? session.volume!.pages.length : 0,
      'currentPage': ready ? pageJson(session, session.currentIndex) : null,
      'visiblePages': ready
          ? [for (final i in session.visibleIndices) pageJson(session, i)]
          : const [],
    };
  }

  Map<String, dynamic> _pages(
    FixedPageReaderSession session,
    Map<String, dynamic> args,
  ) {
    final offset = args.containsKey('offset')
        ? pluginNonNegativeIntArg(args['offset'])
        : 0;
    if (offset == null) {
      _invalid('offset must be a non-negative integer');
    }
    final limit = args.containsKey('limit')
        ? pluginNonNegativeIntArg(args['limit'])
        : defaultPagesPerCall;
    if (limit == null || limit < 1 || limit > maxPagesPerCall) {
      _invalid('limit must be an integer from 1 to $maxPagesPerCall');
    }
    final total = session.volume!.pages.length;
    final end = offset >= total ? total : math.min(offset + limit, total);
    return {
      'total': total,
      'offset': offset,
      'pages': [for (var i = offset; i < end; i++) pageJson(session, i)],
      'hasMore': end < total,
    };
  }

  /// העמוד שהתוסף ביקש: לפי `stem`, `index` או `daf` (+`amud`); null אם לא נמסר.
  static int? _target(
    FixedPageReaderSession session,
    Map<String, dynamic> args,
  ) {
    final keys = const ['stem', 'index', 'daf'].where(args.containsKey);
    if (keys.length > 1) _invalid('pass only one of stem, index or daf');
    if (args.containsKey('amud') && !args.containsKey('daf')) {
      _invalid('amud requires daf');
    }
    if (keys.isEmpty) return null;
    final count = session.volume!.pages.length;
    int found;
    switch (keys.single) {
      case 'stem':
        final stem = args['stem'];
        if (stem is! String || stem.isEmpty) {
          _invalid('stem must be a non-empty string');
        }
        found = session.indexOfStem(stem);
      case 'index':
        final index = pluginNonNegativeIntArg(args['index']);
        if (index == null) {
          _invalid('index must be a non-negative integer');
        }
        found = index < count ? index : -1;
      default:
        final daf = pluginNonNegativeIntArg(args['daf']);
        if (daf == null || daf < 1 || daf > TalmudDafPosition.maxDaf) {
          _invalid(
            'daf must be an integer from 1 to ${TalmudDafPosition.maxDaf}',
          );
        }
        final amud = args['amud'] ?? 'a';
        if (!const {'a', 'b', 'א', 'ב'}.contains(amud)) {
          _invalid("amud must be 'a' or 'b'");
        }
        final position = TalmudDafPosition(
          daf,
          isAmudBet: amud == 'b' || amud == 'ב',
        );
        found = session.indexOfStem(position.stem);
    }
    if (found < 0) {
      throw Exception('error.not_found: No such page in the open volume');
    }
    return found;
  }

  bool _goTo(FixedPageReaderSession session, Map<String, dynamic> args) {
    if (args.containsKey('step')) {
      if (const ['stem', 'index', 'daf', 'amud'].any(args.containsKey)) {
        _invalid('step cannot be combined with a page');
      }
      final step = args['step'];
      if (step != 1 && step != -1) _invalid('step must be 1 or -1');
      return session.step(step == 1 ? 1 : -1);
    }
    final target = _target(session, args);
    if (target == null) _invalid('stem, index, daf or step is required');
    session.goTo(session.entry(target).stem);
    return true;
  }

  bool _setView(TextBookTab? tab, Map<String, dynamic> args) {
    final show = args['show'];
    if (show is! bool) _invalid('show must be a boolean');
    final state = tab?.bloc.state;
    if (tab == null || state is! TextBookLoaded) {
      throw Exception('error.unsupported: No text book in the reading pane');
    }
    if (show == state.showFixedPageView) return true;
    if (show && !TalmudDafAvailability.supports(state.book)) {
      throw Exception('error.unsupported: This book has no fixed page');
    }
    // מעבר מתוסף אינו בחירת המשתמש, ולכן אינו נשמר לקבוצה.
    tab.switchFixedPageView(state, fixed: show, remember: false);
    return true;
  }

  Future<Map<String, dynamic>> _layout(
    TextBookTab? tab,
    Map<String, dynamic> args,
  ) async {
    final session = _ready(tab);
    final boxes = switch (args['boxes'] ?? 'words') {
      'none' => FixedPageLayoutBoxes.none,
      'words' => FixedPageLayoutBoxes.words,
      'clusters' => FixedPageLayoutBoxes.clusters,
      _ => _invalid("boxes must be 'none', 'words' or 'clusters'"),
    };
    final index = _target(session, args) ?? session.currentIndex;
    final Map<String, dynamic> layout;
    try {
      layout = await session.layout(index, boxes: boxes);
      final state = tab?.bloc.state;
      if (state is! TextBookLoaded ||
          !state.showFixedPageView ||
          !identical(session, _sessionOf(tab))) {
        throw StateError('Fixed page changed');
      }
    } on StateError {
      throw Exception('error.unavailable: Fixed page layout is unavailable');
    }
    return {
      'page': pageJson(session, index),
      'edition': editionJson(session),
      'coordinateSystem': const {
        'units': 'px',
        'origin': 'top-left',
        'x': 'right',
        'y': 'down',
        'rect': '[x, y, width, height]',
      },
      ...layout,
    };
  }
}
