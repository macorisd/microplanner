import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlparse
import android_release as release


class ReleaseTests(unittest.TestCase):
    def fake_api(self, method, path, data=None, binary=False):
        self.calls.append((method, path))
        if path == '/actions/runs/1':
            return {'conclusion': 'success', 'event': 'pull_request',
                    'path': '.github/workflows/version-release.yml',
                    'head_repository': {'full_name': release.REPO}, 'head_sha': 'a' * 40}
        if path.startswith('/commits/'):
            return [{'number': 3, 'merged_at': '2026-10-22', 'base': {'ref': 'main'}}]
        if path == '/pulls/3':
            metadata = {'schema': 1, 'version': '0.2.0', 'tagPrefix': 'v',
                        'mainBranch': 'main', 'branch': 'feature/android-releases'}
            return {'merged': True, 'merge_commit_sha': 'a' * 40,
                    'base': {'ref': 'main', 'repo': {'full_name': release.REPO}},
                    'head': {'sha': 'b' * 40, 'ref': 'feature/android-releases',
                             'repo': {'full_name': release.REPO}},
                    'body': '<!-- release-metadata ' + json.dumps(metadata) + ' -->'}
        if path == '/git/ref/tags/v0.2.0':
            return {'object': {'type': 'tag', 'sha': 'c' * 40}}
        if path == '/git/tags/' + 'c' * 40:
            return {'object': {'type': 'commit', 'sha': 'a' * 40}}
        if path == '/compare/' + 'a' * 40 + '...main':
            return {'merge_base_commit': {'sha': 'a' * 40}}
        if path == '/releases/tags/v0.2.0':
            raise HTTPError(path, 404, 'Not found', {}, None)
        if path == '/releases?per_page=100&page=1':
            return []
        raise AssertionError((method, path))

    def setUp(self):
        self.calls = []

    def test_draft_lookup_uses_paginated_list_when_tag_endpoint_returns_404(self):
        draft = {'id': 42, 'tag_name': 'v0.2.0', 'draft': True}
        def api(method, path, *args, **kwargs):
            if path == '/releases?per_page=100&page=1':
                return [{'tag_name': 'v0.1.0'}] * 100
            if path == '/releases?per_page=100&page=2':
                return [draft]
            return self.fake_api(method, path, *args, **kwargs)
        with patch.object(release, 'api', api):
            self.assertEqual(release.release_for('v0.2.0'), draft)

    def test_ambiguous_draft_retry_is_rejected(self):
        def api(method, path, *args, **kwargs):
            if path.startswith('/releases?'):
                return [{'tag_name': 'v0.2.0', 'draft': True}] * 2
            return self.fake_api(method, path, *args, **kwargs)
        with patch.object(release, 'api', api), self.assertRaisesRegex(ValueError, 'Multiple releases'):
            release.release_for('v0.2.0')

    def test_sdk_36_and_37_certificate_formats_are_accepted(self):
        for signer in ('Signer #1', 'V2 Signer:', 'V3 Signer:', 'V3.1 Signer:',
                       'Signer (minSdkVersion=24, maxSdkVersion=32)',
                       'Signer (minSdkVersion=33, maxSdkVersion=2147483647)',
                       'Signer (minSdkVersion=33 (dev release=true), maxSdkVersion=2147483647)'):
            for digest in (release.SHA1, release.SHA1.upper()):
                with self.subTest(signer=signer, digest=digest):
                    release.verify_certificate(f'{signer} certificate SHA-1 digest: {digest}\n')

    def test_every_apk_signer_must_match_the_persistent_identity(self):
        expected = f'Signer #1 certificate SHA-1 digest: {release.SHA1}\n'
        wrong = '0' * 40
        for output in ('', f'Signer #1 certificate SHA-1 digest: {wrong}\n',
                       expected + f'Signer #2 certificate SHA-1 digest: {wrong}\n',
                       expected + 'Signer #2 certificate SHA-1 digest: malformed\n',
                       expected + f'V2 Signer: certificate SHA-1 digest: {wrong}\n',
                       expected + f'Signer (minSdkVersion=33, maxSdkVersion=2147483647) certificate SHA-1 digest: {wrong}\n',
                       f'Source Stamp Signer certificate SHA-1 digest: {release.SHA1}\n',
                       f'Signer #1 public key SHA-1 digest: {release.SHA1}\n'):
            with self.subTest(output=output), self.assertRaisesRegex(ValueError, 'signing certificate'):
                release.verify_certificate(output)

    def test_workflow_run_builds_merge_commit_instead_of_source_head(self):
        event = {'repository': {'full_name': release.REPO}, 'workflow_run': {'id': 1}}
        with patch.object(release, 'api', self.fake_api):
            result = release.resolve(event)
        self.assertEqual(result['sha'], 'a' * 40)
        self.assertEqual(result['tag'], 'v0.2.0')
        self.assertEqual(result['skip'], 'false')

    def test_unmerged_source_does_not_build_or_use_signing_secrets(self):
        def api(method, path, *args, **kwargs):
            return [] if path.startswith('/commits/') else self.fake_api(method, path, *args, **kwargs)
        with patch.object(release, 'api', api):
            self.assertEqual(release.resolve({'repository': {'full_name': release.REPO},
                                            'workflow_run': {'id': 1}}), {'skip': 'true'})

    def test_historical_target_run_still_resolves_its_source_head(self):
        def api(method, path, *args, **kwargs):
            value = self.fake_api(method, path, *args, **kwargs)
            return {**value, 'event': 'pull_request_target', 'head_sha': 'b' * 40} if path == '/actions/runs/1' else value
        with patch.object(release, 'api', api):
            result = release.resolve({'repository': {'full_name': release.REPO},
                                      'workflow_run': {'id': 1}})
        self.assertEqual(result['sha'], 'a' * 40)

    def test_run_must_match_the_actual_merged_pr_and_base_repository(self):
        for change in ({'head_sha': 'd' * 40}, {'base_repository': 'attacker/fork'}):
            with self.subTest(change=change):
                def api(method, path, *args, **kwargs):
                    value = self.fake_api(method, path, *args, **kwargs)
                    if path == '/actions/runs/1' and 'head_sha' in change:
                        value = {**value, 'head_sha': change['head_sha']}
                    if path == '/pulls/3' and 'base_repository' in change:
                        value = {**value, 'base': {'ref': 'main', 'repo': {'full_name': change['base_repository']}}}
                    return value
                with patch.object(release, 'api', api):
                    self.assertEqual(release.resolve({'repository': {'full_name': release.REPO},
                                                      'workflow_run': {'id': 1}}), {'skip': 'true'})

    def test_untrusted_origin_and_failed_run_are_rejected(self):
        for changed in ({'conclusion': 'failure'}, {'event': 'push'}, {'event': 'workflow_dispatch'},
                        {'path': '.github/workflows/checks.yml'},
                        {'head_repository': {'full_name': 'attacker/fork'}}):
            def api(method, path, *args, **kwargs):
                return {**self.fake_api(method, path, *args, **kwargs), **changed}
            with patch.object(release, 'api', api), self.assertRaises(ValueError):
                release.resolve({'repository': {'full_name': release.REPO}, 'workflow_run': {'id': 1}})

    def test_tag_must_be_annotated_and_reachable_from_main(self):
        for changed_path, response in (
                ('/git/ref/tags/v0.2.0', {'object': {'type': 'commit', 'sha': 'a' * 40}}),
                ('/compare/' + 'a' * 40 + '...main', {'merge_base_commit': {'sha': 'd' * 40}})):
            def api(method, path, *args, **kwargs):
                return response if path == changed_path else self.fake_api(method, path, *args, **kwargs)
            with patch.object(release, 'api', api), self.assertRaises(ValueError):
                release.verified_commit('v0.2.0')

    def test_invalid_tag_and_repository_are_rejected_before_output(self):
        for tag in ('v0.2.0\nsha=malicious', 'v00.2.0', 'main', '../../secret'):
            with self.assertRaises(ValueError):
                release.verified_commit(tag)
        with self.assertRaises(ValueError):
            release.resolve({'repository': {'full_name': 'attacker/fork'}})

    def test_published_asset_checksums_and_prerelease_flag_are_required(self):
        apk, checksum = release.names('v0.2.0')
        digest = hashlib.sha256(b'apk').hexdigest()
        record = {'prerelease': True, 'assets': [
            {'name': apk, 'id': 1, 'digest': 'sha256:' + digest}, {'name': checksum, 'id': 2}]}
        with patch.object(release, 'api', return_value=f'{digest}  {apk}\n'.encode()):
            release.verify_published(record, 'v0.2.0')
        with patch.object(release, 'api', return_value=b'wrong'), self.assertRaises(ValueError):
            release.verify_published(record, 'v0.2.0')
        record['prerelease'] = False
        with self.assertRaises(ValueError):
            release.verify_published(record, 'v0.2.0')

    def test_different_existing_draft_asset_is_never_overwritten(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            apk, checksum = release.names('v0.2.0')
            (directory / apk).write_bytes(b'new-apk')
            (directory / checksum).write_text(hashlib.sha256(b'new-apk').hexdigest() + f'  {apk}\n', newline='\n')
            draft = {'id': 1, 'draft': True, 'assets': [{'name': apk, 'digest': 'sha256:other'}]}
            with patch.object(release, 'verified_commit', return_value='a' * 40), \
                    patch.object(release, 'release_for', return_value=draft), \
                    patch.object(release, 'api') as api, self.assertRaisesRegex(ValueError, 'Different asset'):
                release.publish('v0.2.0', directory)
            api.assert_not_called()

    def test_failed_upload_stays_draft_and_retry_only_uploads_missing_asset(self):
        state = {'release': None, 'files': {}, 'uploads': [], 'fail_checksum': True}
        apk, checksum = release.names('v0.2.0')

        def record():
            if state['release'] is None:
                return None
            return {**state['release'], 'assets': [
                {'name': name, 'id': index, 'digest': 'sha256:' + hashlib.sha256(data).hexdigest()}
                for index, (name, data) in enumerate(state['files'].items(), 1)]}

        def api(method, path, data=None, binary=False):
            # The real tag endpoint hides drafts, even after their assets upload.
            if method == 'GET' and path == '/releases/tags/v0.2.0':
                if state['release'] is None or state['release']['draft']:
                    raise HTTPError(path, 404, 'Not found', {}, None)
                return record()
            if method == 'GET' and path.startswith('/releases?'):
                return [] if state['release'] is None else [record()]
            if method == 'POST' and path == '/releases':
                self.assertTrue(data['draft'])
                state['release'] = {'id': 1, 'tag_name': data['tag_name'], 'draft': True, 'prerelease': True,
                                    'upload_url': 'https://uploads.github.com/release{?name}'}
                return record()
            if method == 'POST' and path.startswith('https://uploads.github.com/'):
                name = parse_qs(urlparse(path).query)['name'][0]
                state['uploads'].append(name)
                if name == checksum and state['fail_checksum']:
                    state['fail_checksum'] = False
                    raise RuntimeError('Interrupted checksum upload')
                state['files'][name] = data
                return {}
            if method == 'GET' and path.startswith('/releases/assets/'):
                index = int(path.rsplit('/', 1)[1]) - 1
                return list(state['files'].values())[index]
            if method == 'GET' and path == '/releases/1':
                return record()
            if method == 'PATCH':
                self.assertEqual(set(state['files']), {apk, checksum})
                state['release'].update(data)
                return record()
            raise AssertionError((method, path))

        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            (directory / apk).write_bytes(b'original-apk')
            (directory / checksum).write_text(hashlib.sha256(b'original-apk').hexdigest() + f'  {apk}\n', newline='\n')
            with patch.object(release, 'verified_commit', return_value='a' * 40), \
                    patch.object(release, 'api', api):
                with self.assertRaisesRegex(RuntimeError, 'Interrupted'):
                    release.publish('v0.2.0', directory)
                self.assertTrue(state['release']['draft'])
                self.assertEqual(set(state['files']), {apk})
                release.publish('v0.2.0', directory)
                self.assertFalse(state['release']['draft'])
                self.assertEqual(state['uploads'].count(apk), 1)
                self.assertEqual(state['uploads'].count(checksum), 2)
                # A successful publication is immutable even if a later build differs.
                (directory / apk).write_bytes(b'different-rebuild')
                (directory / checksum).write_text(hashlib.sha256(b'different-rebuild').hexdigest() + f'  {apk}\n', newline='\n')
                release.publish('v0.2.0', directory)
                self.assertEqual(state['files'][apk], b'original-apk')
                self.assertEqual(len(state['uploads']), 3)

    def test_tag_change_between_resolution_and_publication_is_rejected(self):
        with patch.object(release, 'verified_commit', return_value='b' * 40), \
                patch.dict('os.environ', {'RELEASE_SHA': 'a' * 40}), \
                self.assertRaisesRegex(ValueError, 'tag changed'):
            release.publish('v0.2.0', Path('unused'))


if __name__ == '__main__':
    unittest.main()
