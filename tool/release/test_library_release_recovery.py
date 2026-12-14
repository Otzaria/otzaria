"""A release left half-refreshed is recovered from its signed state, or refused; nothing unverified is acted on.

The release is held in memory. Every upload is modelled the way `gh release upload --clobber` performs it:
delete the old asset, create the new one (half uploaded, state "starter"), complete it. A crash can happen
before any of those micro-steps, so the matrix covers an interrupted DELETE, an interrupted REPLACE (asset gone,
replacement never uploaded) and a replacement that stays in a state other than "uploaded".
"""
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_library_release_sync as base
import library_release_recovery as recovery
import library_release_trust as trust
import refresh_release_metadata as metadata
import sync_library_release as sync

ROOT = Path(__file__).resolve().parents[2]
TAG = base.TAG
SOURCE = base.SHA
MANIFEST, ASSETS, SUMS = metadata.MANIFEST, metadata.assets.ASSETS_MANIFEST, metadata.assets.SUMS_NAME
STEPS = 18  # six uploads of three micro-steps each


class MicroGitHub(base.FakeGitHub):
    def __init__(self, files, *, crash_before=None, **kwargs):
        super().__init__(files, **kwargs)
        self.states = {name: 'uploaded' for name in self.files}
        self.crash_before, self.steps = crash_before, 0

    def _step(self):
        if self.crash_before is not None and self.steps >= self.crash_before:
            raise subprocess.CalledProcessError(1, 'gh release upload')
        self.steps += 1

    def release(self, release_id):
        rows = []
        for name, data in sorted(self.files.items()):
            if self.states[name] == 'uploaded':
                rows.append({'name': name, 'size': len(data), 'state': 'uploaded',
                             'digest': 'sha256:' + hashlib.sha256(data).hexdigest()})
            else:
                rows.append({'name': name, 'size': 0, 'state': self.states[name], 'digest': None})
        return {'id': 7, 'tag_name': TAG, 'target_commitish': SOURCE, 'published_at': '2026-12-01T00:00:00Z',
                'draft': False, 'assets': rows}

    def upload(self, tag, path):
        name, data = Path(path).name, Path(path).read_bytes()
        self._step()
        self.files.pop(name, None)
        self.states.pop(name, None)
        self._step()
        self.files[name], self.states[name] = b'', 'starter'
        self._step()
        self.files[name], self.states[name] = data, 'uploaded'
        self.uploads.append(name)

    def download(self, tag, directory, names):
        for name in names:
            if self.states.get(name) == 'uploaded':
                Path(directory, name).write_bytes(self.files[name])


class Verifier(base.FakeProvider):
    def cleanup(self):
        pass


def fake_strict(directory, release, sha):
    """The strict check of `read_verified_manifest` with the fake signatures."""
    assert isinstance(directory, Path), "verify_release_folder needs a Path"
    provider = base.FakeProvider()
    try:
        for name in (SUMS, ASSETS, MANIFEST):
            provider.verify(directory / name)
    except (metadata.SigningError, FileNotFoundError) as error:
        raise ValueError(f'cannot authenticate release metadata: {error}') from error
    expected = metadata.sums.parse_sums((directory / SUMS).read_text())
    current = {row['name']: (row.get('digest') or '').removeprefix('sha256:') for row in release['assets']
               if row['name'] not in metadata.assets.EXCLUDED_FROM_SUMS}
    if current != expected:
        raise ValueError('published release assets differ from signed checksums')
    signed = json.loads((directory / ASSETS).read_bytes())
    if signed['repository'] != trust.APP or signed['releaseTag'] != release['tag_name'] or signed['sourceCommit'] != sha:
        raise ValueError('signed metadata differs from the published repository, tag or commit')
    return json.loads((directory / MANIFEST).read_bytes())


def reconcile_state(gh):
    """What the reconcile job concludes about the published release."""
    release = gh.release(7)
    names = sorted(trust.SIGNED_FILES & {a['name'] for a in release['assets'] if a['state'] == 'uploaded'})
    return recovery.authenticated_release(
        release, SOURCE, provider_factory=Verifier, strict=fake_strict,
        download=lambda directory: gh.download(TAG, directory, names))


def same(original):
    return original


def crashed_release(point, files=None):
    provider = base.FakeProvider()
    gh = MicroGitHub(files or base.build_release(), crash_before=point)
    try:
        base.refresh(gh, provider, base.desired_manifest)
    except subprocess.CalledProcessError:
        pass
    gh.crash_before = None
    return gh


def expected_state(point):
    if point in (0, STEPS):
        return recovery.HEALTHY
    # the manifest (steps 3-5) and the assets manifest (steps 9-11) are deleted or half uploaded: their
    # content is gone and no signature can bring it back
    if point in (4, 5, 10, 11):
        return None
    return recovery.RECOVERABLE


class InterruptedAtEveryStep(unittest.TestCase):
    def test_every_interruption_is_recovered_or_refused_and_never_resigned_unverified(self):
        for point in range(STEPS + 1):
            with self.subTest(crash_before_micro_step=point):
                world = base.build_release()
                original = world[MANIFEST]
                trusted = {hashlib.sha256(original).hexdigest(),
                           hashlib.sha256(base.desired_manifest(original)).hexdigest()}
                gh = crashed_release(point, world)
                expected = expected_state(point)
                if expected is None:
                    with self.assertRaisesRegex(recovery.UntrustedRelease, 'Manual action is required'):
                        reconcile_state(gh)
                    continue
                state, manifest = reconcile_state(gh)
                self.assertEqual(state, expected)
                self.assertIn(manifest, ({'releaseTag': TAG, 'components': []},
                                         json.loads(base.desired_manifest(original))))
                # repair only: the published manifest keeps its content, signatures and checksums are rebuilt
                keep = gh.files[MANIFEST]
                provider = base.FakeProvider()
                base.refresh(gh, provider, same)
                self.assertEqual(gh.files[MANIFEST], keep)
                self.assertTrue(base.healthy(gh, provider))
                self.assertEqual(reconcile_state(gh)[0], recovery.HEALTHY)
                self.assertLessEqual({d for n, d in provider.signed if n == MANIFEST}, trusted)
                # a following normal refresh reaches the desired manifest and then changes nothing
                base.refresh(gh, provider, base.desired_manifest)
                self.assertEqual(gh.files[MANIFEST], base.desired_manifest(original))
                self.assertEqual(reconcile_state(gh)[0], recovery.HEALTHY)
                self.assertEqual(base.refresh(gh, provider, base.desired_manifest), [])

    def test_a_normal_refresh_after_the_interruption_also_repairs_it(self):
        for point in range(1, STEPS):
            if expected_state(point) is None:
                continue
            with self.subTest(crash_before_micro_step=point):
                gh = crashed_release(point)
                provider = base.FakeProvider()
                base.refresh(gh, provider, base.desired_manifest)
                self.assertEqual(reconcile_state(gh)[0], recovery.HEALTHY)
                self.assertEqual(gh.files[MANIFEST], base.desired_manifest(base.build_release()[MANIFEST]))

    def test_the_matrix_really_visits_every_state_and_every_asset_condition(self):
        seen = set()
        for point in range(STEPS + 1):
            gh = crashed_release(point)
            release = gh.release(7)
            kinds = {(row['name'], row['state']) for row in release['assets'] if row['name'] in recovery.UPLOAD_ORDER}
            names = {name for name, _ in kinds}
            seen |= {'deleted' for name in recovery.UPLOAD_ORDER if name not in names}
            seen |= {'half uploaded' for _, state in kinds if state != 'uploaded'}
            try:
                seen.add(reconcile_state(gh)[0])
            except recovery.UntrustedRelease:
                seen.add('untrusted')
        self.assertEqual(seen, {'deleted', 'half uploaded', recovery.HEALTHY, recovery.RECOVERABLE, 'untrusted'})

    def test_a_half_uploaded_replacement_is_never_read_as_content(self):
        gh = crashed_release(2)  # M.asc deleted and recreated but not completed
        self.assertEqual(gh.states[MANIFEST + '.asc'], 'starter')
        release = gh.release(7)
        self.assertNotIn(MANIFEST + '.asc', {a['name'] for a in recovery.uploaded_assets(release)['assets']})
        self.assertEqual(recovery.signing_class(release), recovery.INTERRUPTED)

    def test_a_confirmation_that_sees_a_half_uploaded_asset_fails(self):
        gh = crashed_release(2)
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary, MANIFEST + '.asc')
            path.write_bytes(b'')
            gh.files[MANIFEST + '.asc'] = b''
            digest = hashlib.sha256(b'').hexdigest()
            release = gh.release(7)
            release['assets'][[a['name'] for a in release['assets']].index(MANIFEST + '.asc')].update(
                digest='sha256:' + digest, state='starter')
            with mock.patch.object(gh, 'release', return_value=release), self.assertRaisesRegex(ValueError, 'uploaded digest'):
                metadata.confirm_upload(7, path, gh)


class UntrustedIsRefused(unittest.TestCase):
    def assert_refused(self, files, pattern='Manual action is required', extra=None):
        gh = MicroGitHub(files)
        if extra:
            extra(gh)
        before = dict(gh.files)
        with self.assertRaisesRegex(ValueError, pattern):
            reconcile_state(gh)
        self.assertEqual(gh.files, before)

    def test_a_forged_manifest_with_a_forged_signature_is_refused(self):
        files = base.build_release()
        evil = b'{"releaseTag": "%s", "components": [], "evil": true}\n' % TAG.encode()
        files[MANIFEST] = evil
        files[MANIFEST + '.asc'] = b'evil:' + hashlib.sha256(evil).hexdigest().encode()
        self.assert_refused(files)

    def test_an_unsigned_manifest_is_never_accepted(self):
        files = base.build_release()
        del files[MANIFEST + '.asc']
        files[SUMS + '.asc'] = b'evil:'  # nothing else vouches for the manifest either
        self.assert_refused(files)

    def test_a_replaced_binary_is_refused(self):
        files = base.build_release()
        files['app.zip'] = b'replaced'
        self.assert_refused(files)

    def test_an_assets_manifest_that_nothing_authenticates_is_refused(self):
        files = base.build_release()
        files[ASSETS] = b'{"assets": []}\n'
        files[ASSETS + '.asc'] = b'evil:'
        files[SUMS + '.asc'] = b'evil:'
        self.assert_refused(files)

    def test_a_forged_checksum_file_cannot_vouch_for_documents(self):
        files = base.build_release()
        files[MANIFEST] = b'{"releaseTag": "%s", "evil": 1}\n' % TAG.encode()
        files[SUMS] = metadata.sums.build_sums(
            [metadata.assets.Asset(n, len(d), hashlib.sha256(d).hexdigest()) for n, d in files.items()
             if n not in (SUMS, SUMS + '.asc')]).encode()
        files[SUMS + '.asc'] = b'evil:' + hashlib.sha256(files[SUMS]).hexdigest().encode()
        files[MANIFEST + '.asc'] = b'evil:'
        self.assert_refused(files)

    def test_an_unlisted_extra_asset_is_refused(self):
        files = base.build_release()
        files['evil.exe'] = b'MZ'
        self.assert_refused(files)

    def test_an_incomplete_upload_of_anything_but_a_refreshed_document_is_refused(self):
        def half_uploaded(gh):
            gh.states['app.zip'] = 'starter'
        self.assert_refused(base.build_release(), 'incomplete upload', half_uploaded)

    def test_a_signed_release_without_its_key_asset_is_not_an_interrupted_refresh(self):
        files = base.build_release()
        del files[metadata.assets.SIGNING_KEY_NAME]
        del files[SUMS]
        self.assert_refused(files, 'incompletely signed')

    def test_a_manifest_for_another_release_is_refused(self):
        gh = crashed_release(3)
        other = json.dumps({'releaseTag': 'another', 'components': []}).encode()
        gh.files[MANIFEST] = other
        self.assert_refused(dict(gh.files))

    def test_a_missing_manifest_or_assets_manifest_names_the_manual_step(self):
        for point, what in ((4, 'assistant manifest'), (10, 'assets manifest')):
            with self.subTest(point=point):
                gh = crashed_release(point)
                with self.assertRaisesRegex(recovery.UntrustedRelease, what):
                    reconcile_state(gh)

    def test_missing_checksums_are_rebuilt_from_the_signed_documents(self):
        files = base.build_release()
        del files[SUMS], files[SUMS + '.asc']
        gh = MicroGitHub(files)
        self.assertEqual(reconcile_state(gh)[0], recovery.RECOVERABLE)
        provider = base.FakeProvider()
        base.refresh(gh, provider, same)
        self.assertEqual(reconcile_state(gh)[0], recovery.HEALTHY)
        self.assertEqual({n for n, _ in provider.signed}, {SUMS})

    def test_a_missing_manifest_signature_is_restored_only_when_the_signed_checksums_list_the_manifest(self):
        files = base.build_release()
        del files[MANIFEST + '.asc']
        gh = MicroGitHub(files)
        self.assertEqual(reconcile_state(gh)[0], recovery.RECOVERABLE)
        base.refresh(gh, base.FakeProvider(), same)
        self.assertEqual(reconcile_state(gh)[0], recovery.HEALTHY)


class Reconcile(unittest.TestCase):
    def reconcile(self, gh_release, strict=fake_strict):
        class Github(base.Github):
            def get(self, path, missing=False):
                if path == f'repos/{sync.APP}/releases/latest':
                    return gh_release
                return super().get(path, missing)

            def asset(self, tag, name, repo):
                result = super().asset(tag, name, repo)
                return {**result, 'libraryReleaseTag': base.DB} if name == MANIFEST else result

        dispatched = []

        def authenticated(release, sha):
            gh = self.gh
            names = sorted(trust.SIGNED_FILES & {a['name'] for a in release['assets'] if a['state'] == 'uploaded'})
            return recovery.authenticated_release(release, sha, provider_factory=Verifier, strict=strict,
                                                  download=lambda directory: gh.download(TAG, directory, names))
        with mock.patch.object(sync, 'authenticated_release', authenticated), mock.patch.object(
                sync, 'released_commit', return_value=SOURCE):
            result = sync.reconcile(Github(current=True, vectors=True, busy=True), read_token='', dispatch_token='t',
                                    dispatch=lambda path, **request: dispatched.append(request))
        return result, dispatched

    def test_a_recoverable_release_reports_repair_even_when_nothing_else_changed(self):
        self.gh = crashed_release(7)
        result, dispatched = self.reconcile(self.gh.release(7))
        self.assertEqual((result['state'], result['repair'], result['signed']), ('recoverable', 'true', 'true'))
        self.assertEqual(dispatched, [])

    def test_a_healthy_release_asks_for_no_repair(self):
        self.gh = MicroGitHub(base.build_release())
        result, _ = self.reconcile(self.gh.release(7))
        self.assertEqual((result['state'], result['repair']), ('healthy', 'false'))

    def test_an_untrusted_release_stops_before_any_dispatch(self):
        files = base.build_release()
        files['app.zip'] = b'replaced'
        self.gh = MicroGitHub(files)
        with self.assertRaises(recovery.UntrustedRelease):
            self.reconcile(self.gh.release(7))

    def test_the_job_prints_an_error_annotation_and_fails(self):
        with mock.patch.object(sync, 'reconcile', side_effect=recovery.UntrustedRelease('Manual action is required')), \
                mock.patch('builtins.print') as out, self.assertRaises(SystemExit) as exit_:
            sync.main()
        self.assertEqual(exit_.exception.code, 1)
        self.assertIn('::error::Manual action is required', out.call_args[0][0])

    def test_a_legacy_release_keeps_the_unsigned_path(self):
        result = sync.reconcile(base.Github(current=True, vectors=True), read_token='', dispatch_token='t')
        self.assertEqual((result['state'], result['repair'], result['signed']), ('legacy', 'false', 'false'))


def evaluate(expression, context):
    """Evaluate a workflow `if:` (only `needs.*`, `github.ref`, `vars.*`, ==, !=, &&, ||, parentheses)."""
    source = re.sub(r"((?:needs|steps)\.[\w.]+|github\.ref|vars\.\w+)", lambda m: f"ctx[{m.group(1)!r}]", expression)
    return bool(eval(source.replace('&&', ' and ').replace('||', ' or '), {'ctx': context}))


class WorkflowReachesTheRecoveryPath(unittest.TestCase):
    def setUp(self):
        text = (ROOT / '.github/workflows/library-release-sync.yml').read_text(encoding='utf-8')
        self.workflow = yaml.safe_load(text)
        self.jobs = self.workflow['jobs']

    def context(self, result, needed='true', ref='refs/heads/dev', production='true'):
        result = {'index_append': 'false', 'append_pending': 'false', 'semantic_refresh': 'false', **result}
        context = {f'needs.reconcile.outputs.{key}': value for key, value in result.items()}
        context.update({'needs.plan_refresh.outputs.needed': needed, 'github.ref': ref,
                        'vars.SIGNING_USE_PRODUCTION_ENVIRONMENT': production})
        return context

    def recoverable_result(self):
        state = reconcile_state(crashed_release(7))[0]
        return {'app_tag': TAG, 'app_sha': SOURCE, 'library_tag': base.DB, 'refresh': 'false',
                'signed': 'true', 'state': state, 'repair': str(state == recovery.RECOVERABLE).lower()}

    def test_the_reconcile_job_publishes_every_output_the_later_jobs_read(self):
        outputs = self.jobs['reconcile']['outputs']
        self.assertTrue({'refresh', 'repair', 'state', 'signed', 'app_tag', 'app_sha', 'library_tag'} <= outputs.keys())
        produced = sync.reconcile(base.Github(current=True, vectors=True), read_token='', dispatch_token='t').keys()
        for name, expression in outputs.items():
            self.assertEqual(expression, '${{ steps.sync.outputs.%s }}' % name)
            self.assertIn(name, produced)
        used = set(re.findall(r'needs\.reconcile\.outputs\.(\w+)', json.dumps(self.jobs)))
        self.assertLessEqual(used, set(outputs))

    def test_an_interrupted_release_flows_reconcile_then_plan_then_refresh(self):
        context = self.context(self.recoverable_result())
        self.assertEqual(context['needs.reconcile.outputs.refresh'], 'false')
        self.assertTrue(evaluate(self.jobs['plan_refresh']['if'], context))
        self.assertTrue(evaluate(self.jobs['refresh_assistant']['if'], context))
        self.assertEqual(self.jobs['refresh_assistant']['needs'], ['reconcile', 'plan_refresh'])
        self.assertEqual(self.jobs['plan_refresh']['needs'], 'reconcile')

    def test_the_plan_decides_that_the_interrupted_release_needs_a_repair(self):
        gh = crashed_release(7)
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            gh.download(TAG, directory, recovery.UPLOAD_ORDER)
            shutil.copyfile(directory / MANIFEST, directory / (MANIFEST + '.original'))
            self.assertTrue(metadata.prepare(gh.release(7), directory, provider=base.FakeProvider(), dry_run=True))

    def test_a_healthy_unchanged_release_runs_neither_job(self):
        result = {'app_tag': TAG, 'app_sha': SOURCE, 'library_tag': base.DB, 'refresh': 'false',
                  'signed': 'true', 'state': 'healthy', 'repair': 'false'}
        context = self.context(result)
        self.assertFalse(evaluate(self.jobs['plan_refresh']['if'], context))
        self.assertFalse(evaluate(self.jobs['refresh_assistant']['if'], context))

    def test_the_signing_job_still_needs_the_plan_the_dev_branch_and_the_production_switch(self):
        result = self.recoverable_result()
        condition = self.jobs['refresh_assistant']['if']
        self.assertFalse(evaluate(condition, self.context(result, needed='false')))
        self.assertFalse(evaluate(condition, self.context(result, ref='refs/heads/other')))
        self.assertFalse(evaluate(condition, self.context(result, production='false')))

    def test_a_repair_keeps_the_published_manifest_and_a_refresh_computes_a_new_one(self):
        for job in ('plan_refresh', 'refresh_assistant'):
            self.assertEqual(self.jobs[job]['env']['REFRESH_WANTED'], '${{ needs.reconcile.outputs.semantic_refresh }}')
        repair = next(step for step in self.jobs['refresh_assistant']['steps']
                      if step.get('name') == 'Download the authenticated metadata for repair')
        self.assertEqual(repair['env']['REFRESH_WANTED'], 'false')

    def test_the_production_environment_guard_covers_repairs(self):
        steps = {step.get('name'): step for step in self.jobs['reconcile']['steps']}
        guard = steps['Require the production environment for signed library refreshes']['if']
        context = {'steps.sync.outputs.refresh': 'false', 'steps.sync.outputs.repair': 'true',
                   'steps.sync.outputs.signed': 'true', 'github.ref': 'refs/heads/dev',
                   'vars.SIGNING_USE_PRODUCTION_ENVIRONMENT': 'false'}
        source = re.sub(r"(steps\.[\w.]+|github\.ref|vars\.\w+)", lambda m: f"ctx[{m.group(1)!r}]", guard)
        self.assertTrue(eval(source.replace('&&', ' and ').replace('||', ' or '), {'ctx': context}))

    def test_one_plan_completes_repair_append_and_semantic_work_in_the_same_run(self):
        cases = (
            ('repair', False, False, ('true', 'false', 'false', 'false')),
            ('repair', True, True, ('true', 'true', 'false', 'true')),
            ('pending', True, True, ('false', 'false', 'true', 'true')),
            ('pending', True, False, ('false', 'false', 'true', 'false')),
            ('healthy', True, False, ('false', 'true', 'false', 'false')),
        )
        for mode, current, vectors, expected in cases:
            with self.subTest(mode=mode, vectors=vectors):
                gh = base.Github(current=current, vectors=vectors, busy=True)
                latest = gh.get(f'repos/{sync.APP}/releases/latest')
                manifest = base.app_manifest()
                manifest['components'].append({'id': 'otzaria-windows-x64'})
                manifest['installerCapabilities'] = {'deferredLibraryIndex': {
                    'schemaVersion': 1, 'installers': ['otzaria-windows-x64']}}
                if mode == 'pending':
                    latest['assets'].append({'name': sync.RECEIPT})
                    manifest['components'].append({'id': 'library-index'})
                get = gh.get
                with (mock.patch.object(gh, 'get', side_effect=lambda path, **kw:
                      latest if path == f'repos/{sync.APP}/releases/latest' else get(path, **kw)),
                      mock.patch.object(sync, 'signing_class', return_value='signed'),
                      mock.patch.object(sync, 'authenticated_release',
                          return_value=(recovery.RECOVERABLE if mode == 'repair' else recovery.HEALTHY, manifest),
                          side_effect=recovery.UntrustedRelease('interrupted append') if mode == 'pending' else None),
                      mock.patch.object(sync, 'recoverable_manifest', return_value=manifest)):
                    result = sync.reconcile(gh, read_token='', dispatch_token='t')
                flags = ('repair', 'index_append', 'append_pending', 'semantic_refresh')
                self.assertEqual(tuple(result[key] for key in flags), expected)
                context = self.context(result)
                plan, publish = self.jobs['plan_refresh'], self.jobs['refresh_assistant']
                self.assertTrue(evaluate(plan['if'], context))
                self.assertTrue(evaluate(publish['if'], context))
                self.assertEqual(plan['permissions'], {'contents': 'read'})
                self.assertNotIn('environment', plan)
                self.assertNotIn('secrets.', json.dumps(plan))
                self.assertNotIn('publish_deferred_library_index.py', json.dumps(plan))
                for step in plan['steps']:
                    if step.get('uses') == './.github/actions/setup-flutter' or step.get('run', '').startswith('flutter '):
                        self.assertFalse(evaluate(step['if'], context))
                decision = next(step['run'] for step in plan['steps'] if step.get('id') == 'plan')
                with tempfile.TemporaryDirectory() as temporary:
                    output = Path(temporary) / 'output'
                    completed = subprocess.run([shutil.which('bash'), '-c', decision], text=True,
                        capture_output=True, timeout=10, env={
                            'PATH': '', 'GITHUB_OUTPUT': str(output), 'RUNNER_TEMP': temporary,
                            'INDEX_APPEND': result['index_append'], 'APPEND_PENDING': result['append_pending'],
                            'REPAIR': result['repair']})
                    self.assertEqual(completed.returncode, 0, completed.stderr)
                    self.assertEqual(output.read_text(), 'needed=true\n')
                stages = []
                step_context = {**context, 'steps.index_append.outputs.needed':
                    str(result['index_append'] == 'true' or result['append_pending'] == 'true').lower()}
                for step in publish['steps']:
                    command = step.get('run', '')
                    if command.startswith('python3 tool/release/'):
                        if evaluate(step['if'], step_context):
                            stages.append(command)
                    if step.get('uses') == './.github/actions/setup-flutter':
                        self.assertEqual(evaluate(step['if'], context),
                                         result['semantic_refresh'] == 'true' or result['index_append'] == 'true')
                repair_at = [i for i, command in enumerate(stages) if 'assistant-repair' in command]
                append_at = [i for i, command in enumerate(stages) if 'index-append' in command]
                semantic_at = [i for i, command in enumerate(stages) if 'assistant-refresh' in command]
                self.assertEqual(bool(repair_at), result['repair'] == 'true')
                self.assertEqual(bool(semantic_at), result['semantic_refresh'] == 'true')
                if result['index_append'] == 'true' or result['append_pending'] == 'true':
                    self.assertEqual(len(append_at), 2)
                    if repair_at:
                        self.assertLess(repair_at[-1], append_at[0])
                    if semantic_at:
                        self.assertLess(append_at[-1], semantic_at[0])
                else:
                    self.assertEqual(append_at, [])


BASH = shutil.which('bash')


@unittest.skipUnless(BASH and shutil.which('timeout'), 'needs bash and timeout')
class PrepareAssistantRefreshScript(unittest.TestCase):
    """prepare_assistant_refresh.sh with stand-ins for gh, flutter, dart and python3."""
    SCRIPT = ROOT / 'tool/release/prepare_assistant_refresh.sh'

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.bin, self.runner, self.log = self.root / 'bin', self.root / 'runner', self.root / 'calls.log'
        for directory in (self.bin, self.runner):
            directory.mkdir()
        self.assets = ['otzaria-release-manifest.json', 'otzaria-release-manifest.json.asc', 'SHA256SUMS']
        self.write_gh()
        for tool in ('flutter', 'dart'):
            self.stub(tool, f'echo "{tool} $*" >> "$CALLS"\n')
        self.stub('python3', f'exec "{Path(sys.executable).as_posix()}" "$@"\n')
        (self.root / 'released-app/assets/semantic').mkdir(parents=True)
        (self.root / 'released-app/assets/semantic/catalog.json').write_text('{}')

    def stub(self, name, body):
        path = self.bin / name
        path.write_text('#!/usr/bin/env bash\n' + body, newline='\n')
        path.chmod(path.stat().st_mode | stat.S_IEXEC)

    def write_gh(self, *, api_failures=0, download_failures=0, hang=None, states=None):
        states = states or {}
        rows = ','.join('{"name":"%s","state":"%s"}' % (name, states.get(name, 'uploaded')) for name in self.assets)
        self.stub('gh', f'''count() {{ n=$(cat "$CALLS.$1" 2>/dev/null || echo 0); echo $((n + 1)) | tee "$CALLS.$1" > /dev/null; echo $((n + 1)); }}
echo "gh $*" >> "$CALLS"
case "$1" in
  api)
    n=$(count api)
    [ "{hang or ''}" = api ] && sleep 30
    [ "$n" -le {api_failures} ] && exit 1
    echo '{{"assets":[{rows}]}}' ;;
  release)
    n=$(count download)
    [ "{hang or ''}" = download ] && sleep 30
    [ "$n" -le {download_failures} ] && exit 1
    while [ $# -gt 0 ]; do
      case "$1" in --dir) dir="$2" ;; --pattern) name="$2" ;; esac
      shift
    done
    echo "content of $name" > "$dir/$name" ;;
esac
''')

    def run_script(self, **env):
        environment = {**os.environ, 'PATH': f'{self.bin.as_posix()}{os.pathsep}{os.environ["PATH"]}',
                       'CALLS': self.log.as_posix(), 'RUNNER_TEMP': self.runner.as_posix(),
                       'APP_TAG': '1.2.3+4', 'LIBRARY_TAG': 'v1-1', 'GITHUB_REPOSITORY': 'o/r', 'GH_TOKEN': 'x',
                       'GH_TIMEOUT': '10', 'GH_ATTEMPTS': '3', 'GH_RETRY_DELAY': '0', **env}
        started = time.monotonic()
        result = subprocess.run([BASH, str(self.SCRIPT)], cwd=self.root, env=environment, capture_output=True,
                                text=True, timeout=90)
        self.elapsed = time.monotonic() - started
        return result

    def calls(self, prefix):
        return [line for line in (self.log.read_text().splitlines() if self.log.exists() else []) if line.startswith(prefix)]

    def test_a_refresh_downloads_the_documents_and_computes_the_new_manifest(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.calls('gh release download')), 3)
        self.assertEqual(self.calls('flutter pub get'), [])
        self.assertEqual(len(self.calls('dart ')), 2)
        self.assertTrue((self.runner / 'assistant-refresh/otzaria-release-manifest.json.original').is_file())

    def test_a_repair_keeps_the_published_manifest_and_does_not_run_the_dart_tools(self):
        result = self.run_script(REFRESH_WANTED='false', LIBRARY_TAG='')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.calls('flutter'), self.calls('dart ')), ([], []))
        work = self.runner / 'assistant-refresh'
        self.assertEqual((work / 'otzaria-release-manifest.json').read_bytes(),
                         (work / 'otzaria-release-manifest.json.original').read_bytes())

    def test_a_half_uploaded_document_is_not_downloaded(self):
        self.write_gh(states={'SHA256SUMS': 'starter'})
        self.assertEqual(self.run_script(REFRESH_WANTED='false').returncode, 0)
        self.assertFalse(any('SHA256SUMS' in call for call in self.calls('gh release download')))

    def test_a_missing_manifest_stops_with_the_manual_step(self):
        self.assets.remove('otzaria-release-manifest.json')
        self.write_gh()
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('restore it by hand', result.stderr)
        self.assertEqual(self.calls('gh release download'), [])

    def test_transient_failures_are_retried_with_a_pause_and_then_succeed(self):
        self.write_gh(api_failures=2, download_failures=2)
        result = self.run_script(REFRESH_WANTED='false')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.calls('gh api')), 3)
        self.assertEqual(len(self.calls('gh release download')), 3 + 2)
        self.assertEqual(result.stderr.count('failed; retrying'), 4)

    def test_retries_are_bounded_and_the_error_is_reported(self):
        self.write_gh(api_failures=99)
        result = self.run_script(GH_ATTEMPTS='2')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(self.calls('gh api')), 2)
        self.assertIn('failed after 2 attempts', result.stderr)
        self.assertEqual(self.calls('gh release download'), [])
        self.write_gh(download_failures=99)
        shutil.rmtree(self.runner / 'assistant-refresh')
        self.log.unlink()
        for counter in self.root.glob('calls.log.*'):
            counter.unlink()
        self.assertNotEqual(self.run_script(GH_ATTEMPTS='2').returncode, 0)
        self.assertEqual(len(self.calls('gh release download')), 2)

    def test_a_hanging_call_is_killed_by_the_timeout_and_retried(self):
        for hanging in ('api', 'download'):
            with self.subTest(hanging=hanging):
                for stale in self.root.glob('calls.log*'):
                    stale.unlink()
                shutil.rmtree(self.runner / 'assistant-refresh', ignore_errors=True)
                self.write_gh(hang=hanging)
                result = self.run_script(GH_TIMEOUT='4', GH_ATTEMPTS='2')
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('failed after 2 attempts', result.stderr)
                self.assertLess(self.elapsed, 30)
                self.assertEqual(len(self.calls('gh api' if hanging == 'api' else 'gh release download')), 2)


class GitHubClientTimeouts(unittest.TestCase):
    def test_partial_download_files_are_removed_before_the_next_attempt(self):
        names = ['SHA256SUMS', 'SHA256SUMS.asc']
        attempts = []
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)

            def run(command, **kwargs):
                attempts.append(1)
                self.assertFalse(any((directory / name).exists() for name in names))
                (directory / names[0]).write_bytes(b'incomplete' if len(attempts) == 1 else b'complete')
                if len(attempts) == 1:
                    raise subprocess.TimeoutExpired(command, 1)
                (directory / names[1]).write_bytes(b'signature')

            with mock.patch.object(metadata.subprocess, 'run', run):
                metadata.GitHub(sleep=lambda seconds: None).download(TAG, directory, iter(names))
            self.assertEqual((directory / names[0]).read_bytes(), b'complete')
            self.assertEqual((directory / names[1]).read_bytes(), b'signature')
        self.assertEqual(len(attempts), 2)

    def test_the_download_has_a_timeout_and_is_retried(self):
        calls = []

        def run(command, **kwargs):
            calls.append(kwargs)
            if len(calls) < 3:
                raise subprocess.TimeoutExpired(command, 1)
        with tempfile.TemporaryDirectory() as temporary, mock.patch.object(metadata.subprocess, 'run', run):
            metadata.GitHub(sleep=lambda seconds: None).download('tag', Path(temporary), ['SHA256SUMS'])
        self.assertEqual(len(calls), 3)
        self.assertTrue(all(kwargs['timeout'] == metadata.READ_TIMEOUT for kwargs in calls))

    def test_the_reconcile_download_has_a_timeout_and_is_retried_a_bounded_number_of_times(self):
        release = {'tag_name': TAG, 'assets': [{'name': n, 'size': 1, 'state': 'uploaded'} for n in trust.SIGNED_FILES]}
        pauses = []
        with mock.patch.object(recovery.subprocess, 'run',
                               side_effect=subprocess.TimeoutExpired('gh', 1)) as run,                 self.assertRaises(subprocess.TimeoutExpired):
            recovery.authenticated_release(release, SOURCE, provider_factory=Verifier, sleep=pauses.append)
        self.assertEqual(run.call_count, recovery.DOWNLOAD_ATTEMPTS)
        self.assertEqual(pauses, [5, 10])
        self.assertTrue(all(call.kwargs['timeout'] == recovery.DOWNLOAD_TIMEOUT for call in run.call_args_list))


if __name__ == '__main__':
    unittest.main()
