import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/engine/seforim_vector_install.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:seforim_search/seforim_search.dart' show SeforimEngineException;

import '../semantic_test_support.dart';

// seforim-engine branch: the install / verify helpers. The engine install itself
// is tested in the seforim_search package (fixtures, native library).
void main() {
  final request = SemanticInstallRequest(
    vectorsDir: 'v',
    segmentPath: 's.oxv',
    manifestJson: '{}',
    publishedManifestSha256: null,
    modelIdentityJson: bundledModelJson(),
  );

  test('a cancelled job does nothing', () async {
    final cancel = SemanticCancelHandle()..cancel();
    await expectLater(
      SeforimVectorInstall.install(request, cancel: cancel),
      throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', SemanticFailureKind.cancelled)),
    );
    await expectLater(
      SeforimVectorInstall.verify('v', cancel: cancel),
      throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', SemanticFailureKind.cancelled)),
    );
  });

  test('verifying with nothing installed names the missing set', () async {
    await expectLater(
      SeforimVectorInstall.verify('no-such-dir', cancel: SemanticCancelHandle()),
      throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', SemanticFailureKind.artifactMissing)),
    );
  });

  test('engine install errors map to the app kinds as the sidecar does', () {
    SemanticFailureKind of(String tag) => SeforimVectorInstall.failureKindOf(
      SeforimEngineException('vector set file: vector install [$tag]: x'),
    );
    expect(of('corrupt'), SemanticFailureKind.artifactCorrupt);
    expect(of('missing'), SemanticFailureKind.artifactMissing);
    expect(of('incompatible'), SemanticFailureKind.artifactIncompatible);
    expect(of('not_published'), SemanticFailureKind.artifactNotPublished);
    expect(of('busy'), SemanticFailureKind.vectorsBusy);
    expect(of('no_space'), SemanticFailureKind.insufficientDiskSpace);
    expect(of('invalid'), SemanticFailureKind.invalidInput);
    expect(of('internal'), SemanticFailureKind.internal);
    expect(SeforimVectorInstall.failureKindOf(SeforimEngineException('other')), SemanticFailureKind.internal);
  });
}
