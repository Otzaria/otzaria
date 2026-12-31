part of 'plugin_runtime_dispatcher.dart';

/// פינוי מופעים מושהים: המגבלות, תזמון הבדיקה, ומה מונע פינוי של מופע.
extension _PluginRuntimeDiscard on PluginRuntimeDispatcher {
  PluginDiscardLimits get _discardLimits =>
      discardLimitsOverride ??
      PluginDiscardLimits.forPlatform(defaultTargetPlatform);

  void _scheduleDiscardCheck() {
    _discardDebounce?.cancel();
    _discardDebounce = Timer(const Duration(seconds: 5), () {
      _discardDebounce = null;
      unawaited(checkDiscard());
    });
    _discardAgeTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(checkDiscard());
    });
  }

  bool _isDiscardExempt(PluginRuntimeInstance instance) =>
      _discardBlocker(instance) != null;

  /// First blocking reason, in the same order used by the discard policy.
  /// Returning a reason instead of a bool does not relax any exemption.
  String? _discardBlocker(PluginRuntimeInstance instance) {
    final key = _keyOf(instance.pluginId, instance.instanceId);
    final pluginId = instance.pluginId;
    final host = instance.host;
    if (host == null) return 'noHost';
    if (!host.canDiscard) return 'hostDisallowsDiscard';
    if (!instance.ready) return 'notReady';
    if (instance.suspensionState == PluginSuspensionState.suspendRequested ||
        instance.suspensionState == PluginSuspensionState.resumeRequested) {
      return 'lifecyclePending';
    }
    if (!PluginRestoreStateStore.instance.has(key)) return 'noRestoreState';
    if (!PluginRestoreStateStore.instance.canDiscard(key)) {
      return 'outdatedRestoreState';
    }
    if (instance.busyCount > 0) return 'busyRpc';
    if (instance.graceTimer != null) return 'gracePeriod';
    final now = clock();
    if (instance.pendingRedeliveries.any(
      (event) =>
          now.difference(event.at) < PluginRuntimeDispatcher._redeliverWindow,
    )) {
      return 'pendingRedelivery';
    }
    if (instance.queuedOneShots > 0) return 'queuedOneShot';
    if (PluginUnsavedChangesRegistry.instance.hasUnsavedChanges(key)) {
      return 'unsavedChanges';
    }
    if (PluginCorrectionSessionService.instance.hasSessionsFor(pluginId)) {
      return 'correctionSession';
    }
    if (PluginPageLauncher.instance.hasPendingFor(
      pluginId,
      instanceId: instance.instanceId,
    )) {
      return 'pendingPage';
    }
    if (PluginSearchFieldSessionService.instance.hasSessionFor(pluginId)) {
      return 'searchFieldSession';
    }
    if (ContextMenuRegistry.instance.hasInstance(key)) return 'contextMenu';
    if (PluginToolbarRegistry.instance.hasInstance(key)) return 'toolbar';
    if (PluginHighlightRegistry.instance.hasInstance(key)) return 'highlight';
    if (PluginSearchDialogRegistry.instance.hasInstance(key)) {
      return 'searchDialog';
    }
    final isLastEngine = !(_instancesByPlugin[pluginId] ?? const {}).any(
      (other) => other != key && _instances[other]?.runtime != null,
    );
    if (isLastEngine) {
      if (PluginShortcutRegistry.instance.hasPlugin(pluginId)) {
        return 'lastShortcutEngine';
      }
      if (PluginInBookSearchService.instance.isProviderPlugin(pluginId)) {
        return 'lastInBookSearchEngine';
      }
      if (PluginExternalSearchService.instance.isProviderPlugin(pluginId)) {
        return 'lastExternalSearchEngine';
      }
      if (PluginLibraryBooksRegistry.instance.hasProviderFor(pluginId)) {
        return 'lastLibraryProviderEngine';
      }
    }
    return null;
  }
}
