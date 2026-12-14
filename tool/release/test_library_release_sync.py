import hashlib
import json
import shutil
import subprocess
from pathlib import Path
import sys
import tempfile
import unittest
from contextlib import contextmanager

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sync_library_release as sync
import refresh_release_metadata as metadata
import library_release_trust as trust
import library_release_recovery as recovery
from signing.common.provider import SignerIdentity
from signing.release import cli as release_cli
from unittest.mock import patch

SHA = 'a' * 40
DB = 'v42-20261206004418'
APP_TAG = '0.9.98.3+809'
DEB = {'id': 71, 'name': 'otzaria-linux.deb', 'size': 10, 'digest': 'sha256:' + 'd' * 64, 'state': 'uploaded'}


def app_manifest(packaged=DB):
    return {'releaseTag': APP_TAG, 'releaseVersion': '0.9.98', 'libraryReleaseTag': packaged,
            'libraryDbSha256': 'c' * 64, 'components': [
                {'id': 'otzaria-linux-deb-x64', 'assets': [{'kind': 'single', 'repository': sync.APP,
                 'releaseTag': APP_TAG, 'name': DEB['name'], 'size': DEB['size'], 'sha256': 'd' * 64}]}]}


def binary_proof():
    return {'format': 'otzaria-released-app-v1', 'repository': sync.APP,
            'releaseId': trust.LAST_LEGACY_ID, 'releaseTag': APP_TAG, 'releaseVersion': '0.9.98',
            'architecture': 'x86_64', 'sourceExpectation': {'sha': SHA},
            'runtimeApp': {'fullVersion': '0.9.98+99803'},
            'package': {'Package': 'otzaria', 'Architecture': 'amd64'},
            'asset': {'id': DEB['id'], 'name': DEB['name'], 'size': DEB['size'], 'sha256': 'd' * 64}}


class Github:
    def __init__(self, *, current=False, vectors=False, busy=False, packaged=DB):
        self.current, self.vectors, self.running, self.packaged = current, vectors, busy, packaged

    def get(self, path, missing=False):
        if path == f'repos/{sync.APP}/releases/latest':
            return {'id': trust.LAST_LEGACY_ID, 'published_at': '2026-11-02T21:54:17Z', 'draft': False,
                    'tag_name': '0.9.98.3+809', 'target_commitish': SHA,
                    'assets': [{'name': 'otzaria-release-manifest.json'}, DEB]}
        if path == f'repos/{sync.LIBRARY}/releases/latest':
            return {'tag_name': DB}
        if '/releases/tags/vectors-' in path:
            return {'draft': False, 'assets': [{'name': 'gates.json'}, {'name': 'validation.json'}, {'name': 'vectors.manifest.json'}]} if self.vectors else None
        return {'assets': [{'name': 'otzaria-library-index.provenance.json'}]}

    def asset(self, tag, name, repo):
        if name == 'vectors.manifest.json':
            return {'libraryReleaseTag': tag[tag.index('v4'):], 'identity': {}}
        if name == 'otzaria-release-manifest.json':
            return app_manifest(self.packaged)
        return {'libraryReleaseTag': tag, 'channel': 'released',
                'seforimDbZstSha256': 'c' * 64,
                'otzaria': {'sha': SHA if self.current else 'b' * 40,
                            'releaseTag': APP_TAG, 'appVersion': '0.9.98+99803',
                            'releasedApp': binary_proof()}}

    def busy(self, workflow):
        return self.running


class Reconciliation(unittest.TestCase):
    def run_sync(self, gh):
        self.dispatched = []
        return sync.reconcile(gh, read_token='', dispatch_token='test',
                              dispatch=lambda path, **request: self.dispatched.append(request['data']))

    def test_manual_latest_change_rebuilds_for_the_current_build_commit(self):
        self.run_sync(Github())
        self.assertEqual(self.dispatched, [{'ref': 'otzaria', 'inputs': {'release_tag': DB, 'otzaria_ref': APP_TAG}}])

    def test_packaged_database_is_reconciled_even_when_latest_has_moved(self):
        self.run_sync(Github(packaged='v41-20261126162443'))
        self.assertEqual([x['inputs']['release_tag'] for x in self.dispatched], [DB, 'v41-20261126162443'])

    def test_ready_vectors_refresh_the_assistant_without_another_build(self):
        result = self.run_sync(Github(current=True, vectors=True))
        self.assertEqual(result['refresh'], 'true')
        self.assertEqual(self.dispatched, [])

    def test_active_work_is_not_dispatched_again(self):
        result = self.run_sync(Github(busy=True))
        self.assertEqual(result['refresh'], 'false')
        self.assertEqual(self.dispatched, [])

    def test_a_completed_index_retries_missing_vectors(self):
        self.run_sync(Github(current=True))
        self.assertEqual(len(self.dispatched), 1)

    def test_legacy_sha_only_index_is_rebuilt_once(self):
        gh = Github(current=True)
        original = gh.asset
        def asset(tag, name, repo):
            result = original(tag, name, repo)
            if name.endswith('.provenance.json'):
                result['otzaria'].pop('releasedApp')
            return result
        with patch.object(gh, 'asset', asset):
            self.run_sync(gh)
        self.assertEqual(len(self.dispatched), 1)

    def test_index_ready_can_publish_before_vectors_finish(self):
        manifest = app_manifest()
        manifest['components'].append({'id': 'otzaria-windows-x64'})
        manifest['installerCapabilities'] = {'deferredLibraryIndex': {
            'schemaVersion': 1, 'installers': ['otzaria-windows-x64']}}
        with patch.object(sync, 'signing_class', return_value='signed'), patch.object(
                sync, 'authenticated_release', return_value=('healthy', manifest)):
            result = self.run_sync(Github(current=True, busy=True))
        self.assertEqual(result['index_append'], 'true')
        self.assertEqual(result['semantic_refresh'], 'false')
        self.assertEqual(result['refresh'], 'true')

    def test_deferred_index_cannot_change_the_packaged_db_bytes(self):
        manifest = app_manifest()
        manifest['components'].append({'id': 'otzaria-windows-x64'})
        manifest['installerCapabilities'] = {'deferredLibraryIndex': {
            'schemaVersion': 1, 'installers': ['otzaria-windows-x64']}}
        manifest['libraryDbSha256'] = 'e' * 64
        with patch.object(sync, 'signing_class', return_value='signed'), patch.object(
                sync, 'authenticated_release', return_value=('healthy', manifest)), self.assertRaisesRegex(ValueError, 'packaged database'):
            self.run_sync(Github(current=True))
        self.assertEqual(self.dispatched, [])

    def test_authenticated_pending_append_repairs_without_dispatch(self):
        gh = Github()
        latest = gh.get(f'repos/{sync.APP}/releases/latest')
        latest['assets'].append({'name': sync.RECEIPT})
        get = gh.get
        with patch.object(gh, 'get', side_effect=lambda path, **kw:
                          latest if path == f'repos/{sync.APP}/releases/latest' else get(path, **kw)), patch.object(
                sync, 'signing_class', side_effect=ValueError('incomplete')), patch.object(
                sync, 'authenticated_release', side_effect=ValueError('partial')), patch.object(
                sync, 'recoverable_manifest', return_value=app_manifest()):
            result = self.run_sync(gh)
        self.assertEqual(result['append_pending'], 'true')
        self.assertEqual(result['refresh'], 'true')
        self.assertEqual(self.dispatched, [])

    def test_starter_metadata_reaches_authenticated_append_recovery(self):
        gh = Github()
        latest = gh.get(f'repos/{sync.APP}/releases/latest')
        latest['assets'] = [DEB] + [
            {'name': name, 'state': 'starter' if name == 'SHA256SUMS' else 'uploaded'}
            for name in trust.SIGNED_FILES | {sync.RECEIPT}
        ]
        get = gh.get
        with (patch.object(gh, 'get', side_effect=lambda path, **kw:
                          latest if path == f'repos/{sync.APP}/releases/latest' else get(path, **kw)),
              patch.object(sync, 'authenticated_release', side_effect=sync.UntrustedRelease('partial append')),
              patch.object(sync, 'recoverable_manifest', return_value=app_manifest()) as recover):
            result = self.run_sync(gh)
        recover.assert_called_once_with(latest, SHA)
        self.assertEqual(result['append_pending'], 'true')
        self.assertEqual(self.dispatched, [])

    def test_an_unknown_required_family_never_reports_ready(self):
        with self.assertRaises(ValueError):
            sync.vectors_ready(Github(), DB, {'requiredSemanticModels': ['unknown']})

    def test_old_manifest_backfill_is_bound_to_the_exact_application(self):
        result = sync.reconcile(Github(current=True, busy=True, packaged=None), read_token='',
            dispatch_token='test', legacy_tag=DB, legacy_app_tag='0.9.98.3+809')
        self.assertEqual(result['library_tag'], DB)
        self.assertEqual(result['refresh'], 'true')
        with self.assertRaisesRegex(ValueError, 'exact Latest'):
            sync.reconcile(Github(packaged=None), read_token='', dispatch_token='test',
                legacy_tag=DB, legacy_app_tag='another-release')

    def test_new_unsigned_and_partially_signed_releases_never_dispatch(self):
        release = Github().get(f'repos/{sync.APP}/releases/latest')
        for changes in ({'id': trust.LAST_LEGACY_ID + 1}, {'draft': True},
                        {'published_at': '2026-11-03T00:00:00Z'}, {'published_at': None},
                        {'published_at': 'yesterday'}, {'published_at': '2026-11-99T00:00:00Z'},
                        {'assets': [{'name': 'SHA256SUMS.asc'}]}):
            with self.subTest(changes=changes):
                gh = Github()
                with patch.object(gh, 'get', return_value={**release, **changes}), self.assertRaises(ValueError):
                    self.run_sync(gh)
                self.assertFalse(self.dispatched)

    def test_unverified_signed_metadata_stops_index_dispatch(self):
        release = {**Github().get(f'repos/{sync.APP}/releases/latest'),
                   'assets': [{'name': n} for n in trust.SIGNED_FILES]}
        gh = Github()
        with patch.object(gh, 'get', return_value=release), patch.object(
                sync, 'authenticated_release', side_effect=sync.UntrustedRelease('invalid signature')), self.assertRaisesRegex(ValueError, 'invalid signature'):
            self.run_sync(gh)
        self.assertFalse(self.dispatched)

    def test_backfill_cannot_repoint_an_existing_library(self):
        with self.assertRaisesRegex(ValueError, 'already pinned'):
            sync.reconcile(Github(), read_token='', dispatch_token='test',
                legacy_tag='v36-20261101064231', legacy_app_tag='0.9.98.3+809')


class Metadata(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.work = Path(temporary.name)
        original = self.work / (metadata.MANIFEST + '.original')
        original.write_text('{"releaseTag":"1+1","components": []}\n')
        self.path = self.work / metadata.MANIFEST
        self.path.write_text('{"releaseTag":"1+1","components": [{"id":"vectors"}]}\n')
        data = original.read_bytes()
        self.release = {'id': 7, 'tag_name': '1+1', 'published_at': '2026-10-01T00:00:00Z', 'draft': False, 'prerelease': False,
                        'assets': [{'name': metadata.MANIFEST, 'size': len(data),
                                   'digest': 'sha256:' + hashlib.sha256(data).hexdigest()}]}

    def test_unsigned_release_refreshes_only_the_assistant_metadata(self):
        self.assertEqual(metadata.prepare(self.release, self.work), [self.path])

    def test_unchanged_metadata_does_not_replace_assets_or_signatures(self):
        self.path.write_bytes((self.work / (metadata.MANIFEST + '.original')).read_bytes())
        self.assertEqual(metadata.prepare(self.release, self.work), [])

    def test_signed_release_cannot_be_replaced_without_a_signer(self):
        for name in trust.SIGNED_FILES - {metadata.MANIFEST}:
            self.release['assets'].append({'name': name, 'size': 1, 'digest': 'sha256:' + 'c' * 64})
        with self.assertRaisesRegex(ValueError, 'authorized signing key'):
            metadata.prepare(self.release, self.work)

    def test_changed_original_is_refused(self):
        (self.work / (metadata.MANIFEST + '.original')).write_text('{}')
        with self.assertRaisesRegex(ValueError, 'digest'):
            metadata.prepare(self.release, self.work)

    def test_metadata_from_another_application_release_is_refused(self):
        self.release['tag_name'] = '0.9.98.3+809'
        with self.assertRaisesRegex(ValueError, 'another application release'):
            metadata.prepare(self.release, self.work)

    def run_main(self, uploads_fail=False):
        import io
        import contextlib
        from unittest import mock

        # a manifest that names this release, as the real one does
        original = self.work / (metadata.MANIFEST + '.original')
        if self.path.read_bytes() != original.read_bytes():
            original.write_text('{"releaseTag": "0.9.98.3+809", "components": []}\n')
            self.path.write_text('{"releaseTag": "0.9.98.3+809", "components": [{"id": "vectors"}]}\n')
        data = original.read_bytes()
        release = dict(self.release, id=7, tag_name='0.9.98.3+809')
        release['assets'] = [{'name': metadata.MANIFEST, 'size': len(data), 'digest': 'sha256:' + hashlib.sha256(data).hexdigest()}]
        release_file = self.work / 'release.json'
        release_file.write_text(json.dumps(release))
        calls = []

        def fake_run(command, **kwargs):
            calls.append(command)
            if uploads_fail:
                raise RuntimeError('upload failed')
            uploaded = Path(command[-1]).read_bytes()
            release['assets'] = [dict(a, digest='sha256:' + hashlib.sha256(uploaded).hexdigest()) for a in release['assets']]

        with mock.patch.object(metadata.subprocess, 'check_output', lambda *a, **k: json.dumps(release)),                 mock.patch.object(metadata.subprocess, 'run', fake_run),                 mock.patch.object(sys, 'argv', ['refresh', str(release_file), str(self.work)]),                 contextlib.redirect_stdout(io.StringIO()):
            try:
                metadata.main()
            except RuntimeError:
                pass
        return calls

    def test_the_replaced_files_are_listed_so_that_the_workflow_can_attest_them(self):
        listing = self.work / metadata.UPLOADED_LIST
        calls = self.run_main()
        self.assertEqual(len(calls), 1)
        self.assertEqual(listing.read_text(), metadata.MANIFEST + '\n')

    def test_nothing_is_listed_when_the_upload_failed_or_nothing_changed(self):
        listing = self.work / metadata.UPLOADED_LIST
        self.run_main(uploads_fail=True)
        self.assertFalse(listing.exists())
        self.path.write_bytes((self.work / (metadata.MANIFEST + '.original')).read_bytes())
        self.assertEqual(self.run_main(), [])
        self.assertFalse(listing.exists())


TAG = '1.2.3+4'
ROOT = Path(__file__).resolve().parents[2]
DOCUMENTS = [metadata.MANIFEST, metadata.MANIFEST + '.asc', metadata.assets.ASSETS_MANIFEST,
             metadata.assets.ASSETS_MANIFEST + '.asc', metadata.assets.SUMS_NAME, metadata.assets.SUMS_SIGNATURE]


class FakeProvider:
    """Signatures are `sig:<sha256>`; an attacker's are `evil:<sha256>` and never verify."""

    PRIMARY, OTHER = 'A' * 40, 'B' * 40

    def __init__(self, config=None, *, fingerprint=PRIMARY):
        self.config = config or {'authorizedFingerprints': [self.PRIMARY, self.OTHER]}
        self.fingerprint = fingerprint
        self.signed = []

    def sign(self, path):
        digest = hashlib.sha256(Path(path).read_bytes()).hexdigest()
        identity = '' if self.fingerprint == self.PRIMARY else self.fingerprint + ':'
        Path(str(path) + '.asc').write_text('sig:' + identity + digest)
        self.signed.append((Path(path).name, digest))

    def verify(self, path):
        signature = Path(str(path) + '.asc')
        digest = hashlib.sha256(Path(path).read_bytes()).hexdigest()
        parts = signature.read_text().split(':') if signature.is_file() else []
        fingerprint = parts[1] if len(parts) == 3 else self.PRIMARY
        if (len(parts) not in (2, 3) or parts[0] != 'sig' or parts[-1] != digest
                or fingerprint not in self.config['authorizedFingerprints']):
            raise metadata.SigningError(f'{Path(path).name}: signature does not verify')
        return SignerIdentity('test signer', fingerprint)

    def get_signer_identity(self):
        return SignerIdentity('test signer', self.fingerprint)

    def cleanup(self):
        pass


@contextmanager
def fake_signatures():
    with patch.object(release_cli, 'OpenPgpProvider', FakeProvider), patch.object(
            trust, 'authorized', return_value={FakeProvider.PRIMARY, FakeProvider.OTHER}):
        yield


class SignedMetadataTest(unittest.TestCase):
    def setUp(self):
        self.enterContext(fake_signatures())


class FakeGitHub:
    """A published release held in memory. `fail_after` successful uploads, every later upload fails."""
    repository = metadata.APP

    def __init__(self, files, *, fail_after=None, corrupt=None):
        self.files, self.fail_after, self.corrupt = dict(files), fail_after, corrupt
        self.uploads = []
        self.sleeps = []

    def sleep(self, seconds):
        self.sleeps.append(seconds)

    def release(self, release_id):
        return {'id': 7, 'tag_name': TAG, 'published_at': '2026-12-01T00:00:00Z', 'draft': False, 'prerelease': False,
                'assets': [{'name': n, 'size': len(d), 'digest': 'sha256:' + hashlib.sha256(d).hexdigest()}
                           for n, d in sorted(self.files.items())]}

    def upload(self, tag, path):
        if self.fail_after is not None and len(self.uploads) >= self.fail_after:
            raise subprocess.CalledProcessError(1, 'gh release upload')
        data = Path(path).read_bytes()
        self.files[Path(path).name] = b'corrupted' if self.corrupt == Path(path).name else data
        self.uploads.append(Path(path).name)

    def download(self, tag, directory, names):
        for name in names:
            Path(directory, name).write_bytes(self.files[name])


def desired_manifest(original):
    document = json.loads(original)
    document['components'] = [{'id': 'vectors', 'libraryReleaseTag': DB}]
    return (json.dumps(document, indent=2, sort_keys=True) + '\n').encode()


def build_release(manifest=None, *, manifest_signer=None, assets_signer=None, sums_signer=None):
    """A signed, consistent release: binaries, the three signed documents and their signatures."""
    provider = FakeProvider()
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        for name, data in {'app.zip': b'application' * 50, 'tool.apk': b'\0apk',
                           metadata.assets.SIGNING_KEY_NAME: b'public key'}.items():
            (directory / name).write_bytes(data)
        (directory / metadata.MANIFEST).write_bytes(manifest or (json.dumps({'releaseTag': TAG, 'components': []}) + '\n').encode())
        (manifest_signer or provider).sign(directory / metadata.MANIFEST)

        def table():
            return [metadata.local_asset(p) for p in sorted(directory.iterdir())]

        document = metadata.sums.build_assets_manifest(
            table(), repository=metadata.APP, release_tag=TAG, source_commit=SHA, trigger_commit='t' * 40,
            workflow_run_id='1', workflow_ref='w', signing_policy='release')
        (directory / metadata.assets.ASSETS_MANIFEST).write_bytes(document.encode())
        (assets_signer or provider).sign(directory / metadata.assets.ASSETS_MANIFEST)
        (directory / metadata.assets.SUMS_NAME).write_bytes(metadata.sums.build_sums(table()).encode())
        (sums_signer or provider).sign(directory / metadata.assets.SUMS_NAME)
        return {p.name: p.read_bytes() for p in directory.iterdir()}


def refresh(gh, provider, desired=desired_manifest):
    """One workflow run: download the published documents, compute the desired manifest, publish."""
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        gh.download(TAG, directory, DOCUMENTS)
        original = directory / (metadata.MANIFEST + '.original')
        original.write_bytes((directory / metadata.MANIFEST).read_bytes())
        (directory / metadata.MANIFEST).write_bytes(desired(original.read_bytes()))
        with fake_signatures():
            return metadata.execute(gh.release(7), directory, provider, gh)


def healthy(gh, provider):
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        gh.download(TAG, directory, DOCUMENTS)
        shutil.copyfile(directory / metadata.MANIFEST, directory / (metadata.MANIFEST + '.original'))
        return metadata.prepare(gh.release(7), directory, provider=provider, dry_run=True) == []


class UnchangedData(SignedMetadataTest):
    def test_a_run_without_changes_enters_no_signing_and_uploads_nothing(self):
        provider = FakeProvider()
        gh = FakeGitHub(build_release(desired_manifest(b'{"releaseTag": "%s"}' % TAG.encode())))
        before = dict(gh.files)
        self.assertEqual(refresh(gh, provider), [])
        self.assertEqual((gh.uploads, provider.signed, gh.files), ([], [], before))

    def test_planning_is_a_no_op_and_needs_no_key(self):
        gh = FakeGitHub(build_release(desired_manifest(b'{"releaseTag": "%s"}' % TAG.encode())))
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            gh.download(TAG, directory, DOCUMENTS)
            shutil.copyfile(directory / metadata.MANIFEST, directory / (metadata.MANIFEST + '.original'))
            self.assertEqual(metadata.prepare(gh.release(7), directory, provider=FakeProvider(), dry_run=True), [])
            (directory / metadata.MANIFEST).write_bytes(b'{"releaseTag": "%s", "x": 1}\n' % TAG.encode())
            self.assertTrue(metadata.prepare(gh.release(7), directory, provider=FakeProvider(), dry_run=True))

    def test_repeating_a_completed_refresh_changes_nothing(self):
        provider, gh = FakeProvider(), FakeGitHub(build_release())
        self.assertEqual(len(refresh(gh, provider)), 6)
        settled = dict(gh.files)
        self.assertEqual(refresh(gh, provider), [])
        self.assertEqual(gh.files, settled)


class PartialFailure(SignedMetadataTest):
    def test_a_refresh_uploads_each_document_once_in_a_fixed_order(self):
        provider, gh = FakeProvider(), FakeGitHub(build_release())
        before = dict(gh.files)
        refresh(gh, provider)
        self.assertEqual(gh.uploads, [metadata.MANIFEST + '.asc', metadata.MANIFEST, 'otzaria-release-assets.json.asc',
                                      'otzaria-release-assets.json', 'SHA256SUMS.asc', 'SHA256SUMS'])
        self.assertTrue(healthy(gh, provider))
        for name in ('app.zip', 'tool.apk', metadata.assets.SIGNING_KEY_NAME):
            self.assertEqual(gh.files[name], before[name])

    def test_a_rerun_restores_a_healthy_release_after_an_interruption_at_every_step(self):
        for done in range(7):
            with self.subTest(uploads_done=done):
                provider = FakeProvider()
                world = build_release()
                trusted = {hashlib.sha256(world[metadata.MANIFEST]).hexdigest(),
                           hashlib.sha256(desired_manifest(world[metadata.MANIFEST])).hexdigest()}
                gh = FakeGitHub(world, fail_after=done)
                if done < 6:
                    with self.assertRaises(subprocess.CalledProcessError):
                        refresh(gh, provider)
                    self.assertEqual(len(gh.uploads), done)
                else:
                    refresh(gh, provider)
                gh.fail_after = None
                refresh(gh, provider)
                self.assertTrue(healthy(gh, provider))
                self.assertEqual(gh.files[metadata.MANIFEST], desired_manifest(world[metadata.MANIFEST]))
                # no document was ever signed unless it was the original or the intended manifest
                manifests = {digest for name, digest in provider.signed if name == metadata.MANIFEST}
                self.assertLessEqual(manifests, trusted)
                self.assertEqual(refresh(gh, provider), [])

    def test_a_manifest_that_is_already_new_still_gets_its_consistency_repaired(self):
        provider, gh = FakeProvider(), FakeGitHub(build_release(), fail_after=2)
        with self.assertRaises(subprocess.CalledProcessError):
            refresh(gh, provider)
        new = gh.files[metadata.MANIFEST]
        self.assertEqual(new, desired_manifest(new))
        self.assertFalse(healthy(gh, provider))
        gh.fail_after = None
        self.assertTrue(refresh(gh, provider))
        self.assertEqual(gh.files[metadata.MANIFEST], new)
        self.assertTrue(healthy(gh, provider))

    def test_unauthenticated_data_is_refused_and_never_signed(self):
        for name, content in ((metadata.MANIFEST, b'{"releaseTag": "%s", "evil": true}\n' % TAG.encode()),
                              (metadata.assets.ASSETS_MANIFEST, b'{"assets": []}\n')):
            with self.subTest(name=name):
                provider, files = FakeProvider(), build_release()
                files[name] = content
                files[name + '.asc'] = b'evil:' + hashlib.sha256(content).hexdigest().encode()
                gh = FakeGitHub(files)
                with self.assertRaisesRegex(ValueError, 'refusing to sign'):
                    refresh(gh, provider)
                self.assertEqual((provider.signed, gh.uploads), ([], []))

    def test_an_unlisted_extra_asset_is_refused(self):
        provider, files = FakeProvider(), build_release()
        files['evil.exe'] = b'MZ'
        with self.assertRaisesRegex(ValueError, 'differs from GitHub'):
            refresh(FakeGitHub(files), provider)
        self.assertEqual(provider.signed, [])


class BoundedRetryAndVerification(SignedMetadataTest):
    def test_a_transient_failure_is_retried_with_a_pause_and_then_succeeds(self):
        attempts, pauses = [], []

        def flaky():
            attempts.append(1)
            if len(attempts) < 3:
                raise subprocess.TimeoutExpired('gh', 1)
            return 'done'
        self.assertEqual(metadata.retry(flaky, sleep=pauses.append), 'done')
        self.assertEqual((len(attempts), pauses), (3, [5, 10]))

    def test_retries_are_bounded_and_the_last_error_surfaces(self):
        attempts = []

        def broken():
            attempts.append(1)
            raise subprocess.CalledProcessError(1, 'gh')
        with self.assertRaises(subprocess.CalledProcessError):
            metadata.retry(broken, sleep=lambda seconds: None)
        self.assertEqual(len(attempts), metadata.ATTEMPTS)

    def test_every_github_call_has_a_timeout(self):
        from unittest import mock
        calls = []

        def run(command, **kwargs):
            calls.append((command, kwargs))
        with mock.patch.object(metadata.subprocess, 'run', run):
            metadata.GitHub(sleep=lambda seconds: None).upload('tag', Path('file'))
        self.assertEqual(len(calls), 1)
        self.assertTrue(all(kwargs['timeout'] == metadata.UPLOAD_TIMEOUT for _, kwargs in calls))
        with mock.patch.object(metadata.subprocess, 'check_output', lambda *a, **k: self.assertIn('timeout', k) or '{}'):
            metadata.GitHub().release(7)

    def test_final_upload_timeout_is_confirmed_and_attested_without_reupload(self):
        provider, gh = FakeProvider(), FakeGitHub(build_release())
        upload = gh.upload
        attempts = []

        def uncertain(tag, path):
            if path.name != 'SHA256SUMS':
                return upload(tag, path)
            attempts.append(path.name)
            if len(attempts) == metadata.ATTEMPTS:
                upload(tag, path)
            raise subprocess.TimeoutExpired('gh release upload', 120)

        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            gh.download(TAG, work, DOCUMENTS)
            original = work / (metadata.MANIFEST + '.original')
            original.write_bytes((work / metadata.MANIFEST).read_bytes())
            (work / metadata.MANIFEST).write_bytes(desired_manifest(original.read_bytes()))
            with patch.object(gh, 'upload', uncertain):
                uploaded = metadata.execute(gh.release(7), work, provider, gh)
            self.assertEqual((work / metadata.UPLOADED_LIST).read_text().splitlines(),
                             [path.name for path in uploaded])
        self.assertEqual(len(attempts), metadata.ATTEMPTS)
        self.assertEqual(gh.uploads.count('SHA256SUMS'), 1)
        self.assertTrue(healthy(gh, provider))

    def test_first_accepted_timeout_does_not_clobber_the_same_bytes_again(self):
        provider, gh = FakeProvider(), FakeGitHub(build_release())
        upload = gh.upload

        def uncertain(tag, path):
            upload(tag, path)
            raise subprocess.TimeoutExpired('gh release upload', 120)

        with patch.object(gh, 'upload', uncertain), \
                patch.object(metadata, 'confirm_upload', wraps=metadata.confirm_upload) as confirm:
            self.assertEqual(len(refresh(gh, provider)), 6)
        self.assertEqual(confirm.call_count, 6)
        self.assertEqual(len(gh.uploads), 6)
        self.assertEqual(gh.sleeps, [])
        self.assertTrue(healthy(gh, provider))

    def test_an_upload_that_github_does_not_report_back_is_not_accepted(self):
        provider, gh = FakeProvider(), FakeGitHub(build_release(), corrupt=metadata.MANIFEST)
        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            gh.download(TAG, work, DOCUMENTS)
            original = work / (metadata.MANIFEST + '.original')
            original.write_bytes((work / metadata.MANIFEST).read_bytes())
            (work / metadata.MANIFEST).write_bytes(desired_manifest(original.read_bytes()))
            with self.assertRaisesRegex(ValueError, 'uploaded digest'):
                metadata.execute(gh.release(7), work, provider, gh)
            self.assertEqual((work / metadata.UPLOADED_LIST).read_text().splitlines(),
                             [metadata.MANIFEST + '.asc'])
        self.assertEqual(len(gh.sleeps), metadata.ATTEMPTS - 1)

    def test_the_published_documents_are_verified_after_the_last_upload(self):
        provider, gh = FakeProvider(), FakeGitHub(build_release())
        refresh(gh, provider)
        gh.files['SHA256SUMS'] += b'\n'
        with self.assertRaisesRegex(RuntimeError, 'not consistent'):
            metadata.verify_published(gh.release(7), gh, SHA)
        gh.files['SHA256SUMS'] = b'tampered'
        with self.assertRaisesRegex(RuntimeError, 'not consistent'):
            metadata.verify_published(gh.release(7), gh, SHA)


class ReleaseIdentityPinned(SignedMetadataTest):
    CHANGES = ({'id': 8}, {'tag_name': '1.2.4+5'}, {'draft': True},
               {'prerelease': True}, {'published_at': None})

    def assert_stopped(self, changes, drift_at, *, accepted, listed, timeout=False):
        provider, gh = FakeProvider(), FakeGitHub(build_release())
        published = gh.release(7)
        read, upload = gh.release, gh.upload
        reads, attempts = [], []

        def changed_release(release_id):
            reads.append(release_id)
            fresh = read(release_id)
            return {**fresh, **changes} if len(reads) >= drift_at else fresh

        def attempted_upload(tag, path):
            attempts.append(path.name)
            if timeout:
                raise subprocess.TimeoutExpired('gh release upload', 120)
            upload(tag, path)

        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            gh.download(TAG, work, DOCUMENTS)
            original = work / (metadata.MANIFEST + '.original')
            original.write_bytes((work / metadata.MANIFEST).read_bytes())
            (work / metadata.MANIFEST).write_bytes(desired_manifest(original.read_bytes()))
            with patch.object(gh, 'release', changed_release), patch.object(
                    gh, 'upload', attempted_upload), self.assertRaisesRegex(ValueError, 'release'):
                metadata.execute(published, work, provider, gh)
            listing = work / metadata.UPLOADED_LIST
            self.assertEqual(listing.read_text().splitlines() if listing.exists() else [], listed)
        self.assertEqual(gh.uploads, accepted)
        return attempts

    def test_identity_or_stability_changes_with_identical_assets_stop_before_the_first_write(self):
        for changes in self.CHANGES:
            with self.subTest(changes=changes):
                self.assertEqual(self.assert_stopped(changes, 1, accepted=[], listed=[]), [])

    def test_every_following_write_rechecks_the_pinned_release(self):
        first = metadata.MANIFEST + '.asc'
        for changes in self.CHANGES:
            with self.subTest(changes=changes):
                self.assertEqual(self.assert_stopped(changes, 4, accepted=[first], listed=[first]), [first])

    def test_digest_confirmation_also_requires_the_same_published_stable_release(self):
        first = metadata.MANIFEST + '.asc'
        for changes in self.CHANGES:
            with self.subTest(changes=changes):
                self.assertEqual(self.assert_stopped(changes, 3, accepted=[first], listed=[]), [first])

    def test_an_upload_retry_cannot_write_after_the_release_changes(self):
        first = metadata.MANIFEST + '.asc'
        for changes in self.CHANGES:
            with self.subTest(changes=changes):
                self.assertEqual(self.assert_stopped(changes, 6, accepted=[], listed=[], timeout=True), [first])

    def test_final_verification_rechecks_identity_after_downloading_metadata(self):
        gh = FakeGitHub(build_release())
        expected, read = gh.release(7), gh.release
        with patch.object(gh, 'release', side_effect=[read(7), {**read(7), 'tag_name': '1.2.4+5'}]):
            with self.assertRaisesRegex(ValueError, 'release identity changed'):
                metadata.verify_published(expected, gh, SHA)


class SignerRotation(SignedMetadataTest):
    def test_mixed_authorized_primaries_are_repaired_to_one_active_signer(self):
        first, second = FakeProvider.PRIMARY, FakeProvider.OTHER
        for signers in ((first, first, second), (first, second, first), (second, first, first),
                        (first, second, second), (second, first, second), (second, second, first)):
            for active in (first, second):
                with self.subTest(signers=signers, active=active):
                    files = build_release(**dict(zip(
                        ('manifest_signer', 'assets_signer', 'sums_signer'),
                        (FakeProvider(fingerprint=key) for key in signers))))
                    gh, provider = FakeGitHub(files), FakeProvider(fingerprint=active)
                    with tempfile.TemporaryDirectory() as temporary:
                        work = Path(temporary)
                        gh.download(TAG, work, trust.SIGNED_FILES)
                        self.assertEqual(recovery.classify(gh.release(7), SHA, work, provider)[0],
                                         recovery.RECOVERABLE)
                        state = recovery.authenticate(gh.release(7), work, work / metadata.MANIFEST, provider)
                        self.assertEqual(tuple(identity.fingerprint for identity in
                            (state.manifest_signer, state.assets_signer, state.sums_signer)), signers)
                        self.assertIsNone(state.consistent_signer)
                        shutil.copyfile(work / metadata.MANIFEST, work / (metadata.MANIFEST + '.original'))
                        with patch.object(provider, 'get_signer_identity', side_effect=AssertionError('planning needs no signer')):
                            self.assertTrue(metadata.prepare(gh.release(7), work, provider=provider, dry_run=True))
                        self.assertEqual(provider.signed, [])
                        with patch.object(gh, 'download', wraps=gh.download) as downloaded:
                            self.assertTrue(metadata.execute(gh.release(7), work, provider, gh))
                        self.assertEqual(set(downloaded.call_args.args[2]), trust.SIGNED_FILES)
                    with tempfile.TemporaryDirectory() as temporary:
                        work = Path(temporary)
                        gh.download(TAG, work, trust.SIGNED_FILES)
                        self.assertEqual(recovery.classify(gh.release(7), SHA, work, provider)[0], recovery.HEALTHY)
                        self.assertEqual({provider.verify(work / name).fingerprint for name in trust.METADATA}, {active})
                    for name in (metadata.MANIFEST, 'app.zip', 'tool.apk', metadata.assets.SIGNING_KEY_NAME):
                        self.assertEqual(gh.files[name], files[name])
                    self.assertEqual(refresh(gh, provider, desired=lambda original: original), [])

    def test_a_semantic_refresh_during_rotation_aligns_all_three_signatures(self):
        gh, provider = FakeGitHub(build_release()), FakeProvider(fingerprint=FakeProvider.OTHER)
        self.assertTrue(refresh(gh, provider))
        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            gh.download(TAG, work, trust.SIGNED_FILES)
            self.assertEqual(recovery.classify(gh.release(7), SHA, work, provider)[0], recovery.HEALTHY)
            self.assertEqual({provider.verify(work / name).fingerprint for name in trust.METADATA}, {FakeProvider.OTHER})

    def test_final_verification_uses_the_strict_signer_contract(self):
        gh = FakeGitHub(build_release(sums_signer=FakeProvider(fingerprint=FakeProvider.OTHER)))
        with self.assertRaisesRegex(RuntimeError, 'not consistent'):
            metadata.verify_published(gh.release(7), gh, SHA)


class WorkflowGuarantees(unittest.TestCase):
    def setUp(self):
        import yaml
        self.workflow = yaml.safe_load((ROOT / '.github/workflows/library-release-sync.yml').read_text(encoding='utf-8'))
        self.jobs = self.workflow['jobs']

    def test_the_decision_to_refresh_is_made_before_the_signing_environment(self):
        plan, refresh_job = self.jobs['plan_refresh'], self.jobs['refresh_assistant']
        self.assertNotIn('environment', plan)
        self.assertEqual(plan['permissions'], {'contents': 'read'})
        self.assertNotIn('secrets.', json.dumps(plan))
        self.assertIn('plan_refresh', refresh_job['needs'])
        self.assertIn("needs.plan_refresh.outputs.needed == 'true'", refresh_job['if'])
        self.assertIn('production-signing', refresh_job['environment'])
        self.assertTrue(any('--plan' in str(step.get('run')) for step in plan['steps']))

    def test_runs_are_serialized_and_never_cancelled_midway(self):
        self.assertEqual(self.workflow['concurrency'], {'group': 'reconcile-released-library-data', 'cancel-in-progress': False})
        self.assertEqual(self.jobs['refresh_assistant']['concurrency']['group'], 'publish-release')
        self.assertIs(self.jobs['refresh_assistant']['concurrency']['cancel-in-progress'], False)

    def test_a_failed_publish_still_attests_what_was_uploaded(self):
        steps = {step.get('id'): step for step in self.jobs['refresh_assistant']['steps']}
        self.assertIn('!cancelled()', steps['refreshed']['if'])


class ImmutableReleasesStayOff(unittest.TestCase):
    def test_only_the_explicit_owner_command_can_turn_immutable_releases_on(self):
        offenders = []
        for base in (ROOT / 'tool', ROOT / '.github'):
            for path in base.rglob('*'):
                if (path.is_file() and path.suffix in {'.py', '.sh', '.yml', '.yaml', '.dart', '.ps1'}
                        and 'test' not in path.name and 'tests' not in path.parts
                        and 'immutable-releases' in path.read_text(encoding='utf-8', errors='ignore')):
                    offenders.append(path.relative_to(ROOT).as_posix())
        self.assertEqual(sorted(offenders), [
            'tool/release/ledger/ledger_publish.py',
            'tool/signing/scripts/configure_repository.py',
        ])
        import ast
        tree = ast.parse((ROOT / 'tool/release/ledger/ledger_publish.py').read_text())
        reads = [node for node in ast.walk(tree) if isinstance(node, ast.Call)
                 and node.args and isinstance(node.args[0], ast.JoinedStr)
                 and any(isinstance(part, ast.Constant) and 'immutable-releases' in str(part.value)
                         for part in node.args[0].values)]
        self.assertTrue(reads)
        for node in reads:
            self.assertEqual(ast.unparse(node.func), 'gh.get')
            self.assertEqual(len(node.args), 1)
            self.assertFalse(node.keywords)

    def test_the_refresh_tooling_does_not_mention_it(self):
        for name in ('refresh_release_metadata.py', 'sync_library_release.py'):
            self.assertNotIn('immutable', (Path(__file__).parent / name).read_text(encoding='utf-8').lower())


if __name__ == '__main__':
    unittest.main()
