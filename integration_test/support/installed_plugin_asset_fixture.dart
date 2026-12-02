import 'dart:convert';
import 'dart:typed_data';

/// נכסים מקומיים של התרחיש; הקוד במסמך עצמו מפיק את עדי הטעינה.
const installedPluginAssetModule = r'''
import { marker, moduleUrl } from './helper.mjs';

const observation = {
  status: 'pending', documentUrl: location.href, moduleUrl: import.meta.url,
  importedModuleUrl: moduleUrl, importedMarker: marker,
};
window.installedPluginAssets = observation;
const responseInfo = response => ({
  url: response.url, status: response.status,
  mime: response.headers.get('content-type'),
  csp: response.headers.get('content-security-policy'),
});
try {
  const documentResponse = await fetch(location.href);
  const payload = await fetch(new URL('./payload.json', import.meta.url));
  const module = await fetch(import.meta.url);
  const binary = await fetch(new URL('./sample.glb', import.meta.url));
  const empty = await fetch(new URL('./empty.bin', import.meta.url));
  observation.responses = {
    document: responseInfo(documentResponse),
    payload: responseInfo(payload), module: responseInfo(module),
    binary: responseInfo(binary), empty: responseInfo(empty),
  };
  observation.payload = await payload.json();
  observation.binaryBytes = Array.from(new Uint8Array(await binary.arrayBuffer()));
  observation.emptyLength = (await empty.arrayBuffer()).byteLength;
  const foreign = new URL('./payload.json', import.meta.url);
  foreign.hostname = location.hostname === 'org.otzaria.installed-resource-probe'
    ? 'org.otzaria.installed-resource-probe.service'
    : 'org.otzaria.installed-resource-probe';
  observation.foreignUrl = foreign.href;
  const policyEvent = new Promise(resolve => {
    let timer;
    const finish = value => {
      clearTimeout(timer);
      document.removeEventListener('securitypolicyviolation', violation);
      resolve(value);
    };
    const violation = event => {
      if (event.effectiveDirective === 'base-uri') finish({
        blockedUri: event.blockedURI, directive: event.effectiveDirective,
        disposition: event.disposition, documentUri: event.documentURI,
      });
    };
    document.addEventListener('securitypolicyviolation', violation);
    timer = setTimeout(() => finish(null), 2000);
  });
  const base = document.createElement('base');
  base.href = foreign.href;
  document.head.appendChild(base);
  observation.cspViolation = await policyEvent;
  observation.baseUriAfterAttempt = document.baseURI;
  base.remove();
  try {
    const response = await fetch(foreign);
    observation.foreign = { rejected: false, status: response.status };
  } catch (error) {
    observation.foreign = { rejected: true, error: String(error) };
  }
  observation.status = 'complete';
} catch (error) {
  observation.status = 'failed';
  observation.error = String(error);
}
''';

const installedPluginAssetHelper = r'''
export const marker = 'relative-module-v1';
export const moduleUrl = import.meta.url;
''';

// GLB 2.0 עם מקטע JSON ריק; נבדקת העברת הבתים, לא רינדור מודל.
const installedPluginAssetBinary = <int>[
  0x67,
  0x6c,
  0x54,
  0x46,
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
  0x4a,
  0x53,
  0x4f,
  0x4e,
  0x7b,
  0x7d,
  0x20,
  0x20,
];

Map<String, Uint8List> installedPluginAssetFiles(String pluginId) => {
  'assets/probe.mjs': Uint8List.fromList(
    utf8.encode(installedPluginAssetModule),
  ),
  'assets/helper.mjs': Uint8List.fromList(
    utf8.encode(installedPluginAssetHelper),
  ),
  'assets/payload.json': Uint8List.fromList(
    utf8.encode(jsonEncode({'owner': pluginId, 'value': 'owned-resource-v1'})),
  ),
  'assets/sample.glb': Uint8List.fromList(installedPluginAssetBinary),
  'assets/empty.bin': Uint8List(0),
};

String withInstalledPluginAssets(String html) {
  final closingTag = html.contains('</body>') ? '</body>' : '</html>';
  if (!html.contains(closingTag)) {
    throw StateError('Installed asset probe requires a closing HTML tag.');
  }
  return html.replaceFirst(
    closingTag,
    '<script type="module" src="assets/probe.mjs"></script>\n$closingTag',
  );
}
