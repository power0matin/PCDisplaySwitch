import copy, json, os, sys, tempfile, unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', '..', 'build'))
import build_release as br  # noqa: E402


def make_test(name, status='PASS', area='static', kind='', reason=''):
    return {'name': name, 'status': status, 'area': area, 'kind': kind, 'reason': reason}


def make_doc(tests, version='1.2.3', **extra):
    counts = {'PASS': 0, 'FAIL': 0, 'SKIP': 0}
    for t in tests:
        counts[t['status']] = counts.get(t['status'], 0) + 1
    doc = {'schema': br.TEST_SCHEMA, 'app_version': version, 'mode': 'Source', 'environment': {},
           'summary': {'pass': counts['PASS'], 'fail': counts['FAIL'], 'skip': counts['SKIP'], 'total': len(tests)}, 'tests': tests}
    doc.update(extra)
    return doc


class BuildToolAvailability(unittest.TestCase):
    def test_missing_pwsh_is_reported_as_a_build_error(self):
        with mock.patch.object(br.shutil, 'which', return_value=None):
            with self.assertRaisesRegex(br.BuildError, 'PowerShell 7.*pwsh'):
                br.run_powershell_tests(os.path.join(tempfile.gettempdir(), 'unused-pwsh-results.json'))


class ResultValidation(unittest.TestCase):
    def test_all_pass(self):
        r = br.validate_results(make_doc([make_test('a'), make_test('b')]), 0, '1.2.3')
        self.assertEqual(r['counts']['PASS'], 2)

    def test_nonzero_exit_code_is_rejected_even_without_failures(self):
        with self.assertRaises(br.BuildError):
            br.validate_results(make_doc([make_test('a')]), 3)

    def test_zero_exit_with_failures_is_rejected(self):
        with self.assertRaises(br.BuildError):
            br.validate_results(make_doc([make_test('a'), make_test('b', 'FAIL')]), 0)

    def test_failure_is_reported(self):
        with self.assertRaises(br.BuildError) as c:
            br.validate_results(make_doc([make_test('broken', 'FAIL', reason='boom')]), 1)
        self.assertIn('broken', str(c.exception))

    def test_missing_or_empty_results_are_not_a_pass(self):
        for doc in (None, {}, make_doc([])):
            with self.assertRaises(br.BuildError):
                br.validate_results(doc, 0)

    def test_summary_must_match_tests(self):
        doc = make_doc([make_test('a')]); doc['summary']['pass'] = 5
        with self.assertRaises(br.BuildError):
            br.validate_results(doc, 0)

    def test_unknown_status_is_never_a_skip(self):
        with self.assertRaises(br.BuildError):
            br.validate_results(make_doc([make_test('a', 'UNKNOWN')]), 0)

    def test_static_skip_needs_an_accepted_kind(self):
        with self.assertRaises(br.BuildError):
            br.validate_results(make_doc([make_test('a', 'SKIP', kind='whatever')]), 0)
        r = br.validate_results(make_doc([make_test('a', 'SKIP', kind='mode')]), 0)
        self.assertEqual(r['counts']['SKIP'], 1)

    def test_platform_skip_only_for_windows_runtime(self):
        with self.assertRaises(br.BuildError):
            br.validate_results(make_doc([make_test('a', 'SKIP', 'static', 'platform')]), 0)
        br.validate_results(make_doc([make_test('w', 'SKIP', 'windows_runtime', 'platform')]), 0)

    def test_version_mismatch(self):
        with self.assertRaises(br.BuildError):
            br.validate_results(make_doc([make_test('a')], version='9.9.9'), 0, '1.2.3')


def windows_doc(digest, **over):
    tests = [make_test(n, area='windows_runtime') for n in br.REQUIRED_WINDOWS_TESTS]
    doc = make_doc(tests, mode='Package', package_digest=digest,
                   environment={'is_windows': True, 'windows_powershell_51': True, 'powershell_version': '5.1.1', 'os_version': 'Win'})
    doc.update(over)
    return doc


class Evidence(unittest.TestCase):
    D = 'a' * 64

    def test_valid_windows_evidence(self):
        self.assertEqual(br.validate_windows_evidence(windows_doc(self.D), self.D, '1.2.3')['status'], 'PASS')

    def test_wrong_digest(self):
        with self.assertRaises(br.BuildError):
            br.validate_windows_evidence(windows_doc('b' * 64), self.D, '1.2.3')

    def test_not_powershell_51(self):
        doc = windows_doc(self.D); doc['environment']['windows_powershell_51'] = False
        with self.assertRaises(br.BuildError):
            br.validate_windows_evidence(doc, self.D, '1.2.3')

    def test_source_mode_rejected(self):
        with self.assertRaises(br.BuildError):
            br.validate_windows_evidence(windows_doc(self.D, mode='Source'), self.D, '1.2.3')

    def test_skips_rejected(self):
        doc = windows_doc(self.D)
        doc['tests'][0] = make_test('WPF XAML runtime load', 'SKIP', 'windows_runtime', 'host')
        doc['summary'] = {'pass': len(doc['tests']) - 1, 'fail': 0, 'skip': 1, 'total': len(doc['tests'])}
        with self.assertRaises(br.BuildError):
            br.validate_windows_evidence(doc, self.D, '1.2.3')

    def test_missing_required_test(self):
        doc = windows_doc(self.D); doc['tests'].pop(); doc['summary']['pass'] -= 1; doc['summary']['total'] -= 1
        with self.assertRaises(br.BuildError):
            br.validate_windows_evidence(doc, self.D, '1.2.3')

    def hardware(self, **over):
        doc = {'schema': br.HARDWARE_SCHEMA, 'app_version': '1.2.3', 'package_digest': self.D, 'tester': 'T', 'date': '2026-01-01',
               'hardware': {'monitor_model': 'm', 'gpu_and_driver': 'g', 'cable_adapter_dock': 'c'},
               'results': [{'id': i, 'status': 'PASS'} for i in br.REQUIRED_HARDWARE_IDS]}
        doc.update(over)
        return doc

    def test_hardware_ok(self):
        self.assertEqual(br.validate_hardware_evidence(self.hardware(), self.D, '1.2.3')['status'], 'PASS')

    def test_hardware_template_is_rejected(self):
        here = os.path.join(os.path.dirname(__file__), '..', '..', 'qa', 'hardware-results.template.json')
        with open(here, encoding='utf-8-sig') as f:
            with self.assertRaises(br.BuildError):
                br.validate_hardware_evidence(json.load(f), self.D, '1.2.3')

    def test_hardware_failed_item(self):
        doc = self.hardware(); doc['results'][1]['status'] = 'FAIL'
        with self.assertRaises(br.BuildError):
            br.validate_hardware_evidence(doc, self.D, '1.2.3')


def gates(**over):
    g = {k: {'status': 'PASS', 'detail': ''} for k in ('static_tests', 'windows_runtime', 'hardware_validation', 'authenticode_signing',
                                                    'controlmymonitor_pin', 'project_license', 'artwork_rights')}
    for k, v in over.items():
        g[k] = {'status': v, 'detail': ''}
    return g


class Channel(unittest.TestCase):
    def test_stable_requires_every_gate(self):
        self.assertEqual(br.determine_channel(gates()), 'Stable')
        for name in ('windows_runtime', 'hardware_validation', 'authenticode_signing', 'controlmymonitor_pin', 'project_license', 'artwork_rights'):
            self.assertNotEqual(br.determine_channel(gates(**{name: 'UNRESOLVED'})), 'Stable', name)

    def test_missing_windows_is_preview(self):
        self.assertEqual(br.determine_channel(gates(windows_runtime='NOT_RUN', hardware_validation='NOT_RUN')), 'Preview')

    def test_preview_remains_preview_while_mandatory_validation_is_incomplete(self):
        pending = gates(windows_runtime='NOT_RUN', hardware_validation='NOT_RUN',
                        authenticode_signing='UNRESOLVED', controlmymonitor_pin='UNRESOLVED')
        self.assertEqual(br.determine_channel(pending), 'Preview')

    def test_explicit_preview_request_does_not_upgrade_to_release_candidate(self):
        evidence = gates(hardware_validation='NOT_RUN', authenticode_signing='UNRESOLVED',
                         controlmymonitor_pin='UNRESOLVED')
        self.assertEqual(br.determine_channel(evidence, 'Preview'), 'Preview')

    def test_stable_is_impossible_while_mandatory_validation_is_incomplete(self):
        for name, status in (('windows_runtime', 'NOT_RUN'), ('hardware_validation', 'NOT_RUN'),
                             ('authenticode_signing', 'UNRESOLVED'), ('controlmymonitor_pin', 'UNRESOLVED')):
            with self.subTest(gate=name):
                self.assertNotEqual(br.determine_channel(gates(**{name: status})), 'Stable')

    def test_windows_without_hardware_is_release_candidate(self):
        self.assertEqual(br.determine_channel(gates(hardware_validation='NOT_RUN')), 'Release Candidate')

    def test_requesting_stable_with_open_gates_fails(self):
        with self.assertRaises(br.BuildError) as c:
            br.determine_channel(gates(project_license='UNRESOLVED'), 'Stable')
        self.assertIn('project_license', str(c.exception))

    def test_failed_gate_aborts(self):
        with self.assertRaises(br.BuildError):
            br.determine_channel(gates(controlmymonitor_pin='FAIL'))

    def test_downgrade_request_allowed(self):
        self.assertEqual(br.determine_channel(gates(), 'Preview'), 'Preview')


class SourceGates(unittest.TestCase):
    ROOT = br.ROOT

    def test_current_source_confirms_mit_license_and_all_artwork_rights(self):
        g = br.compute_gates(True, {'status': 'NOT_RUN'}, {'status': 'NOT_RUN'}, {'gate': 'UNRESOLVED', 'detail': ''})
        self.assertEqual(g['project_license']['status'], 'PASS')
        self.assertEqual(g['artwork_rights']['status'], 'PASS')
        self.assertEqual(g['windows_runtime']['status'], 'NOT_RUN')
        self.assertEqual(g['hardware_validation']['status'], 'NOT_RUN')
        self.assertEqual(g['authenticode_signing']['status'], 'UNRESOLVED')
        self.assertEqual(g['controlmymonitor_pin']['status'], 'UNRESOLVED')
        self.assertEqual(br.determine_channel(g), 'Preview')

    def test_manifest_application_license_is_mit_with_separate_third_party_terms(self):
        g = br.compute_gates(True, {'status': 'NOT_RUN'}, {'status': 'NOT_RUN'}, {'gate': 'UNRESOLVED', 'detail': ''})
        manifest = br.build_manifest('1.0.4', 'Preview', [], 'a' * 64,
                                     {'static': {'suites': []}}, g,
                                     {'status': 'NOT_RUN'}, {'status': 'NOT_RUN'}, {'planned': False})
        self.assertIn('MIT License', manifest['application_license'])
        self.assertIn('third-party components retain', manifest['application_license'])
        self.assertNotIn('UNASSIGNED', manifest['application_license'])
        self.assertEqual(manifest['release_channel'], 'Preview')

    def test_package_digest_ignores_generated_files_only(self):
        e = [{'path': 'a', 'sha256': '1' * 64}, {'path': 'TEST_REPORT.md', 'sha256': '2' * 64}]
        e2 = [{'path': 'a', 'sha256': '1' * 64}, {'path': 'TEST_REPORT.md', 'sha256': '3' * 64}]
        e3 = [{'path': 'a', 'sha256': '4' * 64}]
        self.assertEqual(br.package_digest(e), br.package_digest(e2))
        self.assertNotEqual(br.package_digest(e), br.package_digest(e3))

    def test_version_declared_once(self):
        v = br.read_version()
        br.check_version_consistency(v)


class SourceLayout(unittest.TestCase):
    def test_source_and_payload_lists_exclude_local_outputs_and_git_metadata(self):
        with tempfile.TemporaryDirectory() as root:
            for rel in ('.git/config', 'GitHub-Final/RELEASE-ASSETS/old.exe',
                        'dist/old.zip', '__pycache__/module.pyc', '.github/workflows/build.yml',
                        '.gitattributes', 'README.md', 'PCDisplaySwitch.ps1', 'PCDisplaySwitch-v1.0.4-audit-fixes.patch'):
                path = os.path.join(root, rel)
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, 'wb') as f:
                    f.write(b'x')
            source = br.source_files(root)
            self.assertIn('.github/workflows/build.yml', source)
            self.assertIn('.gitattributes', source)
            self.assertIn('README.md', source)
            self.assertNotIn('.git/config', source)
            self.assertNotIn('PCDisplaySwitch-v1.0.4-audit-fixes.patch', source)
            self.assertFalse(any('GitHub-Final' in p or p.startswith('dist/') or '__pycache__' in p for p in source))
            payload = br.payload_files(root)
            self.assertIn('README.md', payload)
            self.assertIn('PCDisplaySwitch.ps1', payload)
            self.assertNotIn('PCDisplaySwitch-v1.0.4-audit-fixes.patch', payload)
            self.assertFalse(any('GitHub-Final' in p or p.startswith('dist/') for p in payload))

    def test_source_scan_skips_git_and_local_release_output_directories(self):
        with tempfile.TemporaryDirectory() as root:
            for rel in ('.git/config.zip', 'GitHub-Final/app.exe', 'dist/archive.zip', 'source.txt'):
                path = os.path.join(root, rel)
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, 'wb') as f:
                    f.write(b'safe')
            br.scan_source_tree(root)

    def test_source_scan_rejects_environment_files(self):
        with tempfile.TemporaryDirectory() as root:
            with open(os.path.join(root, '.env.production'), 'w', encoding='utf-8') as f:
                f.write('TOKEN=example')
            with self.assertRaises(br.BuildError):
                br.scan_source_tree(root)

    def test_license_is_required_in_release_package_contract(self):
        self.assertIn('LICENSE', br.DOC_FILES)
        self.assertIn('LICENSE', br.PACKAGE_REQUIRED)
        self.assertIn('README.md', br.DOC_FILES)
        self.assertIn('README.md', br.PACKAGE_REQUIRED)


class FakeProc(object):
    def __init__(self, rc=0, out='', err=''):
        self.returncode, self.stdout, self.stderr = rc, out, err


class Signing(unittest.TestCase):
    def test_unsigned_when_no_certificate(self):
        plan = br.SigningConfig().prepare()
        self.assertFalse(plan['planned'])
        self.assertEqual(plan['gate'], 'UNRESOLVED')

    def test_certificate_inside_source_tree_is_refused(self):
        with tempfile.TemporaryDirectory() as root:
            cert = os.path.join(root, 'x.pfx'); open(cert, 'wb').close()
            with self.assertRaises(br.BuildError):
                br.SigningConfig(cert, 'pw', 'signtool').prepare(source_root=root)

    def test_missing_signtool(self):
        with tempfile.TemporaryDirectory() as d, tempfile.TemporaryDirectory() as root:
            cert = os.path.join(d, 'x.pfx'); open(cert, 'wb').close()
            with self.assertRaises(br.BuildError):
                br.SigningConfig(cert, 'pw', os.path.join(d, 'no-signtool.exe')).prepare(source_root=root)

    def test_sign_uses_sha256_and_rfc3161_and_never_leaks_password(self):
        seen = {}

        def runner(cmd, **kw):
            seen['cmd'] = cmd
            return FakeProc(1, 'bad password hunter2-secret', '')
        cfg = br.SigningConfig('c.pfx', 'hunter2-secret', 'signtool')
        with self.assertRaises(br.BuildError) as c:
            cfg.sign('app.exe', runner)
        self.assertIn('/fd', seen['cmd']); self.assertIn('SHA256', seen['cmd']); self.assertIn('/tr', seen['cmd']); self.assertIn('/td', seen['cmd'])
        self.assertNotIn('hunter2-secret', str(c.exception))

    def test_identity_checks(self):
        cfg = br.SigningConfig()
        ok = {'Status': 'Valid', 'Subject': 'CN=Matin Shahabadi, O=Matin Shahabadi, C=IR', 'Thumbprint': 'AB', 'Timestamped': True}
        self.assertTrue(cfg.check_identity(ok)['publisher_verified'])
        for bad in (dict(ok, Status='NotSigned'), dict(ok, Timestamped=False), dict(ok, Subject='CN=Someone Else'),
                    dict(ok, Subject='CN=Not Matin Shahabadi Ltd'), dict(ok, Subject='')):
            with self.assertRaises(br.BuildError):
                cfg.check_identity(bad)

    def test_verify_requires_signtool_success(self):
        cfg = br.SigningConfig('c.pfx', '', 'signtool')
        with self.assertRaises(br.BuildError):
            cfg.verify('app.exe', runner=lambda cmd, **kw: FakeProc(1, 'nope'))
        with self.assertRaises(br.BuildError):
            cfg.verify('app.exe', runner=lambda cmd, **kw: FakeProc(0, 'no marker'))


class SourceScan(unittest.TestCase):
    def test_flags_keys_and_stale_outputs(self):
        with tempfile.TemporaryDirectory() as root:
            with open(os.path.join(root, 'ok.txt'), 'w') as f:
                f.write('fine')
            br.scan_source_tree(root)
            with open(os.path.join(root, 'stale.exe'), 'wb') as f:
                f.write(b'MZ')
            with self.assertRaises(br.BuildError):
                br.scan_source_tree(root)
            os.remove(os.path.join(root, 'stale.exe'))
            with open(os.path.join(root, 'k.txt'), 'w') as f:
                f.write('-----BEGIN ' + 'PRIVATE KEY-----')
            with self.assertRaises(br.BuildError):
                br.scan_source_tree(root)
            os.remove(os.path.join(root, 'k.txt'))
            with open(os.path.join(root, 'n.txt'), 'w') as f:
                f.write('password=topsecret123')
            with self.assertRaises(br.BuildError):
                br.scan_source_tree(root, secret_values=['topsecret123'])


if __name__ == '__main__':
    unittest.main()
