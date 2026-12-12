import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sync_library_release as sync
import refresh_release_metadata as metadata
import library_release_trust as trust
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
        with patch.object(sync, 'release_is_signed', return_value=True), patch.object(
                sync, 'verified_manifest', return_value=manifest):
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
        with patch.object(sync, 'release_is_signed', return_value=True), patch.object(
                sync, 'verified_manifest', return_value=manifest), self.assertRaisesRegex(ValueError, 'packaged database'):
            self.run_sync(Github(current=True))
        self.assertEqual(self.dispatched, [])

    def test_authenticated_pending_append_repairs_without_dispatch(self):
        gh = Github()
        latest = gh.get(f'repos/{sync.APP}/releases/latest')
        latest['assets'].append({'name': sync.RECEIPT})
        with patch.object(gh, 'get', return_value=latest), patch.object(
                sync, 'release_is_signed', side_effect=ValueError('incomplete')), patch.object(
                sync, 'verified_manifest', side_effect=ValueError('partial')), patch.object(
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
        with (patch.object(gh, 'get', return_value=latest),
              patch.object(trust.subprocess, 'run', side_effect=AssertionError('starter asset cannot be downloaded')),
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
                sync, 'verified_manifest', side_effect=ValueError('invalid signature')), self.assertRaisesRegex(ValueError, 'invalid signature'):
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
        original.write_text('{"components": []}\n')
        self.path = self.work / metadata.MANIFEST
        self.path.write_text('{"components": [{"id":"vectors"}]}\n')
        data = original.read_bytes()
        self.release = {'id': 7, 'published_at': '2026-10-01T00:00:00Z', 'draft': False,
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


if __name__ == '__main__':
    unittest.main()
