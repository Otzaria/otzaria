const installedAssetProbeOwner = 'org.otzaria.installed-resource-probe';
const installedAssetObservationOwners = {
  'firstOpen': installedAssetProbeOwner,
  'secondOwner': '$installedAssetProbeOwner.service',
  'restored': installedAssetProbeOwner,
  'background': '$installedAssetProbeOwner.background',
};

const _binaryBytes = <int>[
  103,
  108,
  84,
  70,
  2,
  0,
  0,
  0,
  24,
  0,
  0,
  0,
  4,
  0,
  0,
  0,
  74,
  83,
  79,
  78,
  123,
  125,
  32,
  32,
];

Map _map(Object? value) => value is Map ? value : const {};
bool _nonempty(Object? value) => value is String && value.isNotEmpty;

/// בודק תצפיות מתוך מסמכי האפליקציה; boot של ה־SDK לבדו אינו עד נכסים.
List<String> installedAssetOriginErrors(Object? value) {
  final errors = <String>[];
  final report = _map(value);
  final observations = report['observations'];
  if (report['schemaVersion'] != 1 || observations is! List) {
    return ['Missing actual-app plugin asset observations'];
  }
  final byStage = <Object?, Map>{};
  for (final raw in observations) {
    final observation = _map(raw);
    final stage = observation['stage'];
    if (!installedAssetObservationOwners.containsKey(stage) ||
        byStage.containsKey(stage)) {
      errors.add('Invalid or duplicate asset observation: $stage');
      continue;
    }
    byStage[stage] = observation;
    final owner = installedAssetObservationOwners[stage]!;
    final root = 'otzaria-plugin://$owner';
    final assets = _map(observation['assets']);
    final payload = _map(assets['payload']);
    final settings = _map(observation['settings']);
    if (observation['pluginId'] != owner ||
        observation['networkEnabled'] != false ||
        !_nonempty(observation['instanceId']) ||
        !_nonempty(observation['documentToken']) ||
        !_nonempty(observation['nativeViewId']) ||
        settings['allowFileAccessFromFileURLs'] != false ||
        settings['allowUniversalAccessFromFileURLs'] != false) {
      errors.add('Missing owner or restricted settings: $stage');
    }
    if (assets['status'] != 'complete' ||
        assets['error'] != null ||
        assets['documentUrl'] != '$root/index.html' ||
        assets['moduleUrl'] != '$root/assets/probe.mjs' ||
        assets['importedModuleUrl'] != '$root/assets/helper.mjs' ||
        assets['importedMarker'] != 'relative-module-v1' ||
        payload['owner'] != owner ||
        payload['value'] != 'owned-resource-v1' ||
        payload.length != 2 ||
        assets['emptyLength'] != 0) {
      errors.add('Module, relative fetch or owner payload mismatch: $stage');
    }
    final binary = assets['binaryBytes'];
    if (binary is! List ||
        binary.length != _binaryBytes.length ||
        Iterable<int>.generate(_binaryBytes.length).any(
          (i) => binary[i] != _binaryBytes[i],
        )) {
      errors.add('Binary response bytes changed: $stage');
    }
    final foreignOwner = owner == installedAssetProbeOwner
        ? '$installedAssetProbeOwner.service'
        : installedAssetProbeOwner;
    final foreign = _map(assets['foreign']);
    if (assets['foreignUrl'] !=
            'otzaria-plugin://$foreignOwner/assets/payload.json' ||
        foreign['rejected'] != true ||
        !_nonempty(foreign['error'])) {
      errors.add('Foreign plugin resource was not rejected: $stage');
    }
    final violation = _map(assets['cspViolation']);
    if (violation['directive'] != 'base-uri' ||
        violation['disposition'] != 'enforce' ||
        violation['documentUri'] != '$root/index.html' ||
        !{
          'otzaria-plugin://$foreignOwner',
          'otzaria-plugin://$foreignOwner/',
          'otzaria-plugin://$foreignOwner/assets/payload.json',
        }.contains(violation['blockedUri']) ||
        assets['baseUriAfterAttempt'] != '$root/index.html') {
      errors.add('Document CSP did not reject the foreign base URL: $stage');
    }
    final responses = _map(assets['responses']);
    const files = {
      'document': ('index.html', 'text/html'),
      'payload': ('assets/payload.json', 'application/json'),
      'module': ('assets/probe.mjs', 'text/javascript'),
      'binary': ('assets/sample.glb', 'application/octet-stream'),
      'empty': ('assets/empty.bin', 'application/octet-stream'),
    };
    for (final entry in files.entries) {
      final response = _map(responses[entry.key]);
      final mime = response['mime'];
      final csp = response['csp'];
      final sources = csp is String ? csp.split(RegExp(r'[;\s]+')) : <String>[];
      if (response['url'] != '$root/${entry.value.$1}' ||
          response['status'] != 200 ||
          mime is! String ||
          mime.split(';').first.trim() != entry.value.$2 ||
          !sources.contains(root) ||
          sources.any((source) => source.startsWith('file:')) ||
          sources.contains('otzaria-plugin://$foreignOwner')) {
        errors.add('Missing restricted CSP/MIME response: $stage/${entry.key}');
      }
    }
  }
  if (byStage.length != installedAssetObservationOwners.length) {
    errors.add('All four app asset boundaries must be observed');
  }
  final first = byStage['firstOpen'];
  final second = byStage['secondOwner'];
  final restored = byStage['restored'];
  if (first != null &&
      second != null &&
      (first['nativeViewId'] == second['nativeViewId'] ||
          first['documentToken'] == second['documentToken'] ||
          second['firstOwnerStillLive'] != true)) {
    errors.add('Two owners must have distinct simultaneously live WebViews');
  }
  if (first != null &&
      restored != null &&
      (first['instanceId'] != restored['instanceId'] ||
          first['documentToken'] == restored['documentToken'])) {
    errors.add('Restored assets require the same instance and a new document');
  }
  return errors;
}
