import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/bridge/plugin_fixed_page_api.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tzurat_hadaf/models/fixed_page_session.dart';

typedef PluginFixedPageEventSink = Future<void> Function(
  String topic,
  Map<String, dynamic> payload,
);

/// מפיץ `reader.fixedPageChanged` מכל קורא צורת דף; גם מעיר תוסף עצל שהצהיר עליו.
class PluginFixedPageEvents {
  PluginFixedPageEvents._();

  @visibleForTesting
  static PluginFixedPageEventSink sink =
      PluginRuntimeDispatcher.instance.dispatchEvent;

  static void install() {
    FixedPageReaderSession.onChanged ??= _report;
  }

  static void _report(FixedPageReaderSession session, String reason) {
    final tab = session.tab;
    if (tab is! TextBookTab) return;
    final info = PluginFixedPageApi.infoJson(tab);
    final payload = reason == 'closed'
        ? {
            ...info,
            'ready': false,
            'edition': null,
            'pageCount': 0,
            'currentPage': null,
            'visiblePages': const [],
          }
        : info;
    unawaited(
      sink(PluginFixedPageApi.eventTopic, {...payload, 'reason': reason}),
    );
  }
}
