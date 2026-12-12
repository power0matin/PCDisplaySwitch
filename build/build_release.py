#!/usr/bin/env python3
"""Builds PCDisplaySwitch.exe and the release archives behind an evidence-based quality gate.

Requires: python3, mono-mcs (C# compiler) + mono runtime, PowerShell 7 (pwsh).
Optional: Windows signtool.exe and a user-supplied code-signing certificate (see RELEASE_CHECKLIST.md).

Channel rules (computed, never declared):
  Preview            static suites passed
  Release Candidate  Preview + valid Windows PowerShell 5.1 runtime evidence for this exact source digest
  Stable             Release Candidate + every gate PASS (hardware, signing, pins, license, artwork)
"""
import argparse, hashlib, json, os, re, shutil, subprocess, sys, tempfile, zipfile
from datetime import datetime, timezone

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
OUT = os.path.abspath(os.environ.get('PCDS_OUT', os.path.join(ROOT, '..', 'dist')))
PWSH = os.environ.get('PWSH', 'pwsh')
MCS = os.environ.get('PCDS_MCS', 'mcs')
MONO = os.environ.get('PCDS_MONO', 'mono')

PRODUCT = 'PCDisplaySwitch'
PUBLISHER = 'Matin Shahabadi'
MAINTAINER_WEBSITE = 'https://matinshahabadi.ir/'
MAINTAINER_GITHUB = 'https://github.com/power0matin'
EXCLUDE_DIRS = {'launcher', 'build', 'tests', '__pycache__', 'GitHub-Final', 'dist'}
SOURCE_SCAN_EXCLUDE_DIRS = {'.git', '__pycache__', 'GitHub-Final', 'dist'}
SOURCE_ARCHIVE_EXCLUDE_DIRS = {'.git', '__pycache__', 'GitHub-Final', 'dist'}
ARTWORK_RIGHTS_FILES = (
    'assets/workspace-hero.jpg', 'assets/pc-mode.png', 'assets/console-mode.png',
    'assets/logo.png', 'assets/logo-symbol.png', 'assets/logo.svg', 'assets/pcdisplayswitch.ico',
)
EXCLUDE_FILES = {'BUILD_MANIFEST.json'}
EXCLUDE_SUFFIXES = ('.patch',)
GENERATED_FILES = ('BUILD_MANIFEST.json', 'QA_STATIC_RESULTS.json', 'TEST_REPORT.md')
ZIP_DATE = (2026, 12, 12, 0, 0, 0)

CHANNELS = ('Preview', 'Release Candidate', 'Stable')
TEST_SCHEMA = 'pcds-test-results/1'
HARDWARE_SCHEMA = 'pcds-hardware-results/1'
REQUIRED_WINDOWS_TESTS = (
    'WPF XAML runtime load',
    'pc-mode.png has transparent canvas pixels',
    'console-mode.png has transparent canvas pixels',
    'logo.png has transparent canvas pixels',
    'Windows PowerShell 5.1 parses all shipped scripts',
    'Launcher verifies its embedded payload (--verify-runtime)',
    'Package files match BUILD_MANIFEST.json',
)
REQUIRED_HARDWARE_IDS = (
    'ddc-detection', 'input-dp', 'input-hdmi', 'safe-mode', 'strict-mode', 'snapshot-recovery',
    'disconnect-reconnect', 'sleep-resume', 'topology-restore', 'resolution-refresh-preserved',
)
DOC_FILES = ['README.md', 'README_FA.md', 'CHANGELOG.md', 'TEST_REPORT.md', 'THIRD_PARTY_NOTICES.md', 'OFL.txt', 'LICENSE', 'PRIVACY.md', 'SECURITY.md',
             'LICENSE-STATUS.md', 'ARTWORK-RIGHTS.md', 'RELEASE_CHECKLIST.md', 'WINDOWS_VALIDATION.md',
             'RELEASE_NOTES_FA.md', 'UPGRADE_NOTES_FA.md', 'WEBSITE-PUBLISHING.md', 'BUILD_MANIFEST.json']
PACKAGE_REQUIRED = ['PCDisplaySwitch.exe', 'Install.cmd', 'Uninstall.cmd', 'SHA256SUMS.txt'] + DOC_FILES
FORBIDDEN_SOURCE_SUFFIXES = ('.pfx', '.p12', '.pem', '.key', '.snk', '.cer', '.pdb', '.zip', '.exe', '.dll', '.pyc')
PRIVATE_KEY_RE = re.compile(r'-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----')


class BuildError(Exception):
    """A build gate failed. The build must stop; nothing may be downgraded to a warning."""


# --------------------------------------------------------------------------- helpers
def sha(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def read_text(rel, root=None):
    with open(os.path.join(root or ROOT, rel), encoding='utf-8-sig') as f:
        return f.read()


def payload_files(root=None):
    root = root or ROOT
    out = []
    for r, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in EXCLUDE_DIRS and not d.startswith('.')]
        for f in files:
            rel = os.path.relpath(os.path.join(r, f), root).replace(os.sep, '/')
            if rel in EXCLUDE_FILES or f.endswith('.exe') or f.startswith('.') or f.lower().endswith(EXCLUDE_SUFFIXES):
                continue
            out.append(rel)
    return sorted(out)


def source_files(root=None):
    """List source-archive files while excluding Git metadata, caches and local build outputs."""
    root = root or ROOT
    out = []
    for r, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in SOURCE_ARCHIVE_EXCLUDE_DIRS]
        for name in files:
            rel = os.path.relpath(os.path.join(r, name), root).replace(os.sep, '/')
            if name.endswith('.pyc') or name.lower().endswith(EXCLUDE_SUFFIXES):
                continue
            out.append(rel)
    return sorted(out)


def package_digest(entries):
    """SHA-256 over sorted 'path<TAB>sha256' lines, excluding regenerated report files.
    Test-PCDisplaySwitch.ps1 computes the same value from BUILD_MANIFEST.json."""
    lines = sorted('%s\t%s\n' % (e['path'], e['sha256'].lower()) for e in entries if e['path'] not in GENERATED_FILES)
    return sha_bytes(''.join(lines).encode('utf-8'))


# --------------------------------------------------------------------------- version consistency
def read_version(root=None):
    text = read_text('PCDisplaySwitch.ps1', root)
    a = re.search(r"(?m)^\$AppVersion\s*=\s*'(\d+\.\d+\.\d+)'", text)
    b = re.search(r"(?m)^\$AppDisplayVersion\s*=\s*'(\d+\.\d+\.\d+)'", text)
    if not a or not b or a.group(1) != b.group(1):
        raise BuildError('PCDisplaySwitch.ps1 must declare one consistent $AppVersion/$AppDisplayVersion.')
    return a.group(1)


def check_version_consistency(version, root=None):
    problems = []
    for rel, needle in (('README_FA.md', '# PCDisplaySwitch ' + version), ('RELEASE_NOTES_FA.md', 'PCDisplaySwitch ' + version),
                        ('UPGRADE_NOTES_FA.md', 'PCDisplaySwitch ' + version), ('WEBSITE-PUBLISHING.md', 'PCDisplaySwitch ' + version),
                        ('CHANGELOG.md', '## ' + version)):
        if needle not in read_text(rel, root):
            problems.append('%s does not mention version %s' % (rel, version))
    launcher = read_text('launcher/PCDisplaySwitch.Launcher.cs', root)
    if re.search(r'AssemblyVersion\("|AssemblyFileVersion\("|const string AppVersion', launcher):
        problems.append('launcher declares its own version literal')
    installer = read_text('Install-PCDisplaySwitch.ps1', root)
    if re.search(r"(?m)^\s*version\s*=\s*'\d", installer) or re.search(r"(?m)^\s*channel\s*=\s*'", installer):
        problems.append('installer hardcodes version or channel')
    if problems:
        raise BuildError('Version/channel declarations are inconsistent:\n  ' + '\n  '.join(problems))


# --------------------------------------------------------------------------- test-result validation
def validate_results(doc, returncode, expected_version=None):
    """Validate a pcds-test-results/1 document and the process exit code. Returns a summary dict.
    Raises BuildError for anything that is not a trustworthy result; unknown outcomes are never skips."""
    if returncode is None:
        raise BuildError('Test process did not report an exit code.')
    if not isinstance(doc, dict) or doc.get('schema') != TEST_SCHEMA:
        raise BuildError('Test results are missing or have an unexpected schema.')
    tests = doc.get('tests')
    if not isinstance(tests, list) or not tests:
        raise BuildError('Test results contain no tests; an empty run is not a pass.')
    counts = {'PASS': 0, 'FAIL': 0, 'SKIP': 0}
    for t in tests:
        if not isinstance(t, dict) or not t.get('name') or t.get('status') not in counts or t.get('area') not in ('static', 'windows_runtime'):
            raise BuildError('Malformed test record: %r' % (t,))
        counts[t['status']] += 1
        if t['status'] == 'SKIP':
            if t['area'] == 'static' and t.get('kind') != 'mode':
                raise BuildError('Static test %r was skipped for an unaccepted reason (%r).' % (t['name'], t.get('kind')))
            if t['area'] == 'windows_runtime' and t.get('kind') not in ('platform', 'host', 'artifact'):
                raise BuildError('Windows-runtime test %r was skipped for an unaccepted reason.' % t['name'])
    summary = doc.get('summary') or {}
    if (summary.get('pass'), summary.get('fail'), summary.get('skip'), summary.get('total')) != (counts['PASS'], counts['FAIL'], counts['SKIP'], len(tests)):
        raise BuildError('Test summary does not match the individual results.')
    if returncode != 0 and counts['FAIL'] == 0:
        raise BuildError('Test process exited with code %s but reported no failure; treating as a failure.' % returncode)
    if returncode == 0 and counts['FAIL'] != 0:
        raise BuildError('Test process exited 0 although %d test(s) failed.' % counts['FAIL'])
    if counts['FAIL']:
        names = [t['name'] + (': ' + t['reason'] if t.get('reason') else '') for t in tests if t['status'] == 'FAIL']
        raise BuildError('Test failures:\n  ' + '\n  '.join(names))
    if expected_version and doc.get('app_version') != expected_version:
        raise BuildError('Test results are for version %r, expected %r.' % (doc.get('app_version'), expected_version))
    return {'counts': counts, 'tests': tests}


def run_powershell_tests(results_path, expected_version=None):
    if not shutil.which(PWSH):
        raise BuildError('PowerShell 7 is required for static PowerShell checks; install pwsh and ensure it is on PATH.')
    cmd = [PWSH, '-NoProfile', '-File', os.path.join(ROOT, 'Test-PCDisplaySwitch.ps1'), '-ResultsPath', results_path, '-Mode', 'Source']
    p = subprocess.run(cmd, capture_output=True, text=True, encoding='utf-8')
    if not os.path.isfile(results_path):
        raise BuildError('PowerShell test run produced no result file (exit code %s).\n%s' % (p.returncode, (p.stdout + p.stderr)[-2000:]))
    with open(results_path, encoding='utf-8-sig') as f:
        try:
            doc = json.load(f)
        except ValueError as e:
            raise BuildError('PowerShell test result file is not valid JSON: %s' % e)
    return validate_results(doc, p.returncode, expected_version), doc


def parse_line_tests(output):
    """Parse 'TEST PASS|FAIL <name>' lines of the C# test harness."""
    tests = []
    for line in output.splitlines():
        m = re.match(r'^TEST (PASS|FAIL) (.+)$', line.strip())
        if m:
            tests.append((m.group(1), m.group(2)))
    return tests


def run_launcher_tests(workdir):
    if not shutil.which(MONO) or not shutil.which(MCS):
        raise BuildError('Launcher integrity tests cannot run: mono and mcs are required.')
    exe = os.path.join(workdir, 'payload-tests.exe')
    subprocess.check_call([MCS, '-sdk:4.5', '-main:PCDisplaySwitch.PayloadIntegrityTests', '-r:System.IO.Compression.dll', '-r:System.Windows.Forms.dll',
                           '-r:System.Drawing.dll', '-out:' + exe, os.path.join(ROOT, 'launcher', 'PCDisplaySwitch.Launcher.cs'),
                           os.path.join(ROOT, 'launcher', 'PayloadIntegrity.cs'), os.path.join(ROOT, 'tests', 'launcher', 'PayloadIntegrityTests.cs')])
    p = subprocess.run([MONO, exe], capture_output=True, text=True)
    tests = parse_line_tests(p.stdout)
    summary = re.search(r'^SUMMARY pass=(\d+) fail=(\d+)$', p.stdout, re.M)
    if not tests or not summary:
        raise BuildError('Launcher integrity tests produced no parseable result (exit code %s).\n%s' % (p.returncode, (p.stdout + p.stderr)[-1500:]))
    passed = sum(1 for s, _ in tests if s == 'PASS')
    failed = [n for s, n in tests if s == 'FAIL']
    if (passed, len(failed)) != (int(summary.group(1)), int(summary.group(2))):
        raise BuildError('Launcher test summary does not match its test lines.')
    if p.returncode != 0 or failed:
        raise BuildError('Launcher integrity test failures:\n  ' + '\n  '.join(failed or ['exit code %s' % p.returncode]))
    return {'name': 'launcher-payload-integrity', 'tool': 'mono', 'status': 'PASS', 'pass': passed, 'fail': 0, 'skip': 0}


def run_build_tests():
    p = subprocess.run([sys.executable, '-m', 'unittest', 'discover', '-s', os.path.join(ROOT, 'tests', 'build'), '-p', 'test_*.py'],
                       capture_output=True, text=True, cwd=ROOT)
    m = re.search(r'Ran (\d+) tests?', p.stderr)
    if p.returncode != 0 or not m:
        raise BuildError('Build-gate unit tests failed:\n' + p.stderr[-2000:])
    n = int(m.group(1))
    sk = re.search(r'skipped=(\d+)', p.stderr)
    skipped = int(sk.group(1)) if sk else 0
    return {'name': 'build-gate-unit-tests', 'tool': 'python-unittest', 'status': 'PASS', 'pass': n - skipped, 'fail': 0, 'skip': skipped}


# --------------------------------------------------------------------------- Windows / hardware evidence
def validate_windows_evidence(doc, digest, version):
    """Accept Windows runtime evidence only if complete, from Windows PowerShell 5.1, and bound to this source digest."""
    if not isinstance(doc, dict):
        raise BuildError('Windows evidence is not a JSON object.')
    result = validate_results(doc, 0 if (doc.get('summary') or {}).get('fail') == 0 else 1, version)
    env = doc.get('environment') or {}
    if not (env.get('is_windows') is True and env.get('windows_powershell_51') is True):
        raise BuildError('Windows evidence was not produced by Windows PowerShell 5.1.')
    if doc.get('mode') != 'Package':
        raise BuildError('Windows evidence must come from the installed/extracted package (Package mode), not a source tree.')
    if doc.get('package_digest') != digest:
        raise BuildError('Windows evidence belongs to a different source digest (%s, expected %s).' % (doc.get('package_digest'), digest))
    if result['counts']['SKIP'] != 0:
        raise BuildError('Windows evidence contains skipped tests; skipped tests are not validation.')
    passed = {t['name'] for t in result['tests'] if t['status'] == 'PASS'}
    missing = [n for n in REQUIRED_WINDOWS_TESTS if n not in passed]
    if missing:
        raise BuildError('Windows evidence is missing required passing tests: ' + ', '.join(missing))
    return {'status': 'PASS', 'pass': result['counts']['PASS'], 'fail': 0, 'skip': 0,
            'powershell_version': env.get('powershell_version'), 'os_version': env.get('os_version'), 'generated_at': doc.get('generated_at')}


def validate_hardware_evidence(doc, digest, version):
    if not isinstance(doc, dict) or doc.get('schema') != HARDWARE_SCHEMA:
        raise BuildError('Hardware evidence has an unexpected schema.')
    if doc.get('app_version') != version or doc.get('package_digest') != digest:
        raise BuildError('Hardware evidence is not bound to this version and source digest.')
    for field in ('tester', 'date'):
        v = str(doc.get(field, ''))
        if not v.strip() or v.startswith('FILL'):
            raise BuildError('Hardware evidence field %r is not filled in.' % field)
    hw = doc.get('hardware') or {}
    if not all(str(hw.get(k, '')).strip() and not str(hw.get(k)).startswith('FILL') for k in ('monitor_model', 'gpu_and_driver', 'cable_adapter_dock')):
        raise BuildError('Hardware evidence must describe the monitor, GPU/driver and cable/adapter/dock.')
    statuses = {r.get('id'): r.get('status') for r in doc.get('results', []) if isinstance(r, dict)}
    bad = [i for i in REQUIRED_HARDWARE_IDS if statuses.get(i) != 'PASS']
    if bad:
        raise BuildError('Hardware evidence has required items that are not PASS: ' + ', '.join('%s=%s' % (i, statuses.get(i, 'missing')) for i in bad))
    return {'status': 'PASS', 'tester': doc['tester'], 'date': doc['date'], 'hardware': hw}


# --------------------------------------------------------------------------- gates
def parse_cmm_pins(root=None):
    t = read_text('PCDisplaySwitch.ps1', root)

    def g(name):
        m = re.search(r"(?m)^\$%s\s*=\s*'([^']*)'" % name, t)
        return m.group(1) if m else None
    return g('CmmPinnedVersion'), g('CmmPinnedZipSha256'), g('CmmPinnedExeSha256')


def compute_gates(static_ok, windows, hardware, signing, root=None):
    gates = {}
    gates['static_tests'] = {'status': 'PASS' if static_ok else 'FAIL', 'detail': 'PowerShell package checks, launcher integrity tests, build-gate tests.'}
    gates['windows_runtime'] = {'status': windows['status'], 'detail': windows.get('detail', 'Windows PowerShell 5.1 results for this source digest.')}
    gates['hardware_validation'] = {'status': hardware['status'], 'detail': hardware.get('detail', 'Physical monitor/console/PC acceptance results.')}
    gates['authenticode_signing'] = {'status': signing['gate'], 'detail': signing['detail']}
    ver, zsha, esha = parse_cmm_pins(root)
    pinned = bool(ver) and bool(re.fullmatch(r'[0-9a-f]{64}', zsha or '')) and bool(re.fullmatch(r'[0-9a-f]{64}', esha or ''))
    if (zsha or esha or ver) and not pinned:
        gates['controlmymonitor_pin'] = {'status': 'FAIL', 'detail': 'ControlMyMonitor pin is malformed or incomplete.'}
    else:
        gates['controlmymonitor_pin'] = {'status': 'PASS' if pinned else 'UNRESOLVED',
                                         'detail': ('Pinned version %s.' % ver) if pinned else 'Unpinned: no independently verified SHA-256 available.'}
    lic = read_text('LICENSE-STATUS.md', root)
    license_path = os.path.join(root or ROOT, 'LICENSE')
    license_text = read_text('LICENSE', root) if os.path.isfile(license_path) else ''
    selected_mit = bool(
        re.search(r'(?m)^MIT License\s*$', license_text)
        and 'Copyright (c) 2026 Matin Shahabadi' in license_text
        and re.search(r'(?im)^\s*(?:\*\*)?Project license:\s*MIT(?:\*\*)?\s*$', lic)
        and 'UNASSIGNED' not in lic.upper()
    )
    gates['project_license'] = {
        'status': 'PASS' if selected_mit else 'UNRESOLVED',
        'detail': ('MIT is documented for project-owned source and artwork; third-party terms remain separate.'
                   if selected_mit else 'A matching MIT LICENSE and LICENSE-STATUS declaration are required.')
    }
    art = read_text('ARTWORK-RIGHTS.md', root)
    m = re.search(r'(?m)^Status:\s*(\w+)', art)
    evidence = re.search(r'(?m)^Evidence:\s*\S', art)
    listed = all(('`%s`' % rel) in art for rel in ARTWORK_RIGHTS_FILES)
    files_present = all(os.path.isfile(os.path.join(root or ROOT, rel)) for rel in ARTWORK_RIGHTS_FILES)
    owner_created = 'created by the project owner' in art.lower()
    confirmed = bool(m and m.group(1).upper() == 'CONFIRMED' and evidence and listed and files_present and owner_created)
    gates['artwork_rights'] = {
        'status': 'PASS' if confirmed else 'UNRESOLVED',
        'detail': ('Owner confirmation covers all seven artwork files.'
                   if confirmed else 'Owner confirmation, evidence, and all seven artwork files must be recorded.')
    }
    return gates


def determine_channel(gates, requested=None):
    """Highest channel the evidence supports; abort if a higher one was requested."""
    failed = [k for k, g in gates.items() if g['status'] == 'FAIL']
    if failed or gates['static_tests']['status'] != 'PASS':
        raise BuildError('Failed gates: ' + ', '.join(failed or ['static_tests']))
    if all(g['status'] == 'PASS' for g in gates.values()):
        best = 'Stable'
    elif gates['windows_runtime']['status'] == 'PASS':
        best = 'Release Candidate'
    else:
        best = 'Preview'
    if requested:
        if requested not in CHANNELS:
            raise BuildError('Unknown channel %r.' % requested)
        if CHANNELS.index(requested) > CHANNELS.index(best):
            open_gates = ', '.join('%s=%s' % (k, g['status']) for k, g in gates.items() if g['status'] != 'PASS')
            raise BuildError('%s was requested but the evidence only supports %s. Open gates: %s' % (requested, best, open_gates))
        return requested
    return best


# --------------------------------------------------------------------------- signing
class SigningConfig(object):
    def __init__(self, cert_path=None, password=None, signtool=None, timestamp_url=None, expected_signer=None):
        self.cert_path, self.password, self.signtool = cert_path, password or '', signtool
        self.timestamp_url = timestamp_url or 'http://timestamp.digicert.com'
        self.expected_signer = expected_signer or PUBLISHER

    @classmethod
    def from_env(cls, env=None):
        env = os.environ if env is None else env
        return cls(env.get('PCDS_SIGNING_CERT_PATH') or None, env.get('PCDS_SIGNING_CERT_PASSWORD'), env.get('PCDS_SIGNTOOL_PATH') or None,
                   env.get('PCDS_TIMESTAMP_URL'), env.get('PCDS_EXPECTED_SIGNER'))

    @property
    def requested(self):
        return bool(self.cert_path)

    def redact(self, text):
        return text.replace(self.password, '***') if self.password else text

    def prepare(self, source_root=None):
        """Validate configuration before anything is built. Never reads or prints secrets."""
        if not self.requested:
            return {'gate': 'UNRESOLVED', 'detail': 'No code-signing certificate supplied; the build is unsigned.', 'planned': False}
        cert = os.path.abspath(self.cert_path)
        if not os.path.isfile(cert):
            raise BuildError('PCDS_SIGNING_CERT_PATH does not point to a file.')
        root = os.path.realpath(source_root or ROOT)
        if os.path.realpath(cert).startswith(root + os.sep):
            raise BuildError('The signing certificate must live outside the source tree so it can never be committed or archived.')
        tool = self.signtool or shutil.which('signtool') or shutil.which('signtool.exe')
        if not tool or not os.path.isfile(tool):
            raise BuildError('A certificate was supplied but signtool.exe was not found (set PCDS_SIGNTOOL_PATH).')
        if not self.timestamp_url.lower().startswith(('http://', 'https://')):
            raise BuildError('The RFC 3161 timestamp URL is invalid.')
        self.signtool = tool
        return {'gate': 'PASS', 'detail': 'Signing planned; the result is verified after signing and the build aborts if it fails.', 'planned': True}

    def sign(self, exe, runner=subprocess.run):
        cmd = [self.signtool, 'sign', '/fd', 'SHA256', '/f', os.path.abspath(self.cert_path), '/tr', self.timestamp_url, '/td', 'SHA256',
               '/d', PRODUCT, '/du', MAINTAINER_WEBSITE]
        if self.password:
            cmd += ['/p', self.password]
        cmd.append(exe)
        p = runner(cmd, capture_output=True, text=True)
        if p.returncode != 0:
            raise BuildError('signtool sign failed (exit %s): %s' % (p.returncode, self.redact((p.stdout or '') + (p.stderr or ''))[-1500:]))

    def verify(self, exe, runner=subprocess.run, powershell=None):
        p = runner([self.signtool, 'verify', '/pa', '/v', exe], capture_output=True, text=True)
        if p.returncode != 0 or 'Successfully verified' not in (p.stdout or ''):
            raise BuildError('Signature verification failed: ' + self.redact((p.stdout or '') + (p.stderr or ''))[-1500:])
        ps = powershell or os.environ.get('PCDS_POWERSHELL') or ('powershell' if os.name == 'nt' else PWSH)
        script = ("$s=Get-AuthenticodeSignature -LiteralPath '%s'; [pscustomobject]@{Status=[string]$s.Status;Subject=$s.SignerCertificate.Subject;"
                  "Thumbprint=$s.SignerCertificate.Thumbprint;Timestamped=($null -ne $s.TimeStamperCertificate)}|ConvertTo-Json" % exe.replace("'", "''"))
        q = runner([ps, '-NoProfile', '-Command', script], capture_output=True, text=True)
        try:
            info = json.loads(q.stdout)
        except ValueError:
            raise BuildError('Could not read the signer identity after signing.')
        return self.check_identity(info)

    def check_identity(self, info):
        if info.get('Status') != 'Valid':
            raise BuildError('Authenticode status is %r, not Valid.' % info.get('Status'))
        if not info.get('Timestamped'):
            raise BuildError('The signature carries no RFC 3161 timestamp.')
        subject = info.get('Subject') or ''
        pattern = r'(?:^|, )(?:CN|O)="?%s"?(?:,|$)' % re.escape(self.expected_signer)
        if not re.search(pattern, subject, re.I):
            raise BuildError('Signer identity %r does not match the expected publisher %r; the publisher is NOT marked verified.' % (subject, self.expected_signer))
        return {'status': 'signed-verified', 'publisher_verified': True, 'signer_subject': subject, 'thumbprint': info.get('Thumbprint'),
                'hash_algorithm': 'SHA256', 'timestamp_service': self.timestamp_url}


# --------------------------------------------------------------------------- source tree hygiene
def scan_source_tree(root=None, secret_values=()):
    root = root or ROOT
    problems = []
    for r, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in SOURCE_SCAN_EXCLUDE_DIRS]
        for f in files:
            full = os.path.join(r, f)
            rel = os.path.relpath(full, root).replace(os.sep, '/')
            lower_name = f.lower()
            is_env_file = lower_name == '.env' or lower_name.startswith('.env.') or lower_name.endswith('.env')
            if f.lower().endswith(FORBIDDEN_SOURCE_SUFFIXES) or is_env_file:
                problems.append('forbidden file in source tree: ' + rel)
                continue
            if os.path.getsize(full) < 2000000 and not f.lower().endswith(('.png', '.jpg', '.ttf', '.ico')):
                with open(full, 'rb') as fh:
                    data = fh.read().decode('utf-8', 'ignore')
                if PRIVATE_KEY_RE.search(data):
                    problems.append('private key material in ' + rel)
                for v in secret_values:
                    if v and len(v) >= 6 and v in data:
                        problems.append('secret value found in ' + rel)
    if problems:
        raise BuildError('Source tree is not clean:\n  ' + '\n  '.join(problems))


# --------------------------------------------------------------------------- generated documents
def write_utf8_sig(path, text):
    with open(path, 'w', encoding='utf-8-sig', newline='') as f:
        f.write(text)


def now():
    return datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def write_qa(version, suites, ps_doc):
    static_tests = [t for t in ps_doc['tests'] if t['area'] == 'static']
    win_tests = [t for t in ps_doc['tests'] if t['area'] == 'windows_runtime']
    qa = {
        'project': PRODUCT, 'version': version, 'generated_at': now(),
        'validation_environment': 'PowerShell 7 on Linux (static/package checks), Mono C# compiler and runtime (launcher); Windows PowerShell 5.1/WPF not available.',
        'static': {'status': 'PASS', 'suites': suites,
                   'powershell_static': {'pass': sum(1 for t in static_tests if t['status'] == 'PASS'), 'fail': 0,
                                         'skip_by_mode': [t['name'] for t in static_tests if t['status'] == 'SKIP']}},
        'windows_runtime_in_this_run': {'status': 'NOT_RUN', 'reason': 'Executed on a non-Windows host; these checks were skipped, not passed.',
                                        'not_run': [t['name'] + ': ' + t.get('reason', '') for t in win_tests if t['status'] == 'SKIP']},
        'hardware': {'status': 'NOT_RUN'},
    }
    write_utf8_sig(os.path.join(ROOT, 'QA_STATIC_RESULTS.json'), json.dumps(qa, ensure_ascii=False, indent=2))
    return qa


def write_report(version, channel, qa, gates, windows, hardware, signing_line):
    suites = '\n'.join('- `%s` (%s): **%s** — pass %d, fail %d, skip %d' % (s['name'], s['tool'], s['status'], s['pass'], s['fail'], s['skip'])
                       for s in qa['static']['suites'])
    rows = '\n'.join('| %s | %s | %s |' % (k, g['status'], g['detail']) for k, g in gates.items())
    not_run = '\n'.join('  - ' + n for n in qa['windows_runtime_in_this_run']['not_run']) or '  - (none)'
    if windows['status'] == 'PASS':
        wintxt = 'Evidence accepted: %d passed on PowerShell %s (%s).' % (windows['pass'], windows.get('powershell_version'), windows.get('os_version'))
    else:
        wintxt = 'NOT_RUN — no Windows PowerShell 5.1 evidence was supplied for this source digest.'
    if hardware['status'] == 'PASS':
        hwtxt = 'Evidence accepted from %s on %s (owner attestation).' % (hardware.get('tester'), hardware.get('date'))
    else:
        hwtxt = 'NOT_RUN — no hardware acceptance evidence was supplied. No hardware result has been simulated or assumed.'
    report = '''# PCDisplaySwitch %s — Test Report

**Release channel: %s.** The channel is computed from the evidence below; it is not a claim of readiness beyond it.

## Static validation (executed in the build environment)

%s

Windows PowerShell 5.1, WPF and hardware are **not** available to the build environment. Results are PASS, FAIL, SKIP or NOT_RUN; a skipped or not-run check is never counted as a pass.

## Windows runtime validation: %s

%s

Checks skipped in the build run because they need Windows:
%s

## Hardware validation: %s

%s

## Code signing

%s

## Gates

| Gate | Status | Detail |
| --- | --- | --- |
%s

See `RELEASE_CHECKLIST.md` for the owner actions that close each open gate and `WINDOWS_VALIDATION.md` for the Windows and hardware procedures.
''' % (version, channel, suites, windows['status'], wintxt, not_run, hardware['status'], hwtxt, signing_line, rows)
    write_utf8_sig(os.path.join(ROOT, 'TEST_REPORT.md'), report)


def build_manifest(version, channel, entries, digest, qa, gates, windows, hardware, signing_plan):
    return {
        'name': PRODUCT, 'version': version, 'display_version': version, 'release_channel': channel,
        'publisher': {'name': PUBLISHER, 'metadata_only': True,
                      'note': 'File metadata names the maintainer. It is not a verified Windows publisher; see signing in RELEASE_MANIFEST.json.'},
        'platform': 'Windows 10/11 x64',
        'runtime': 'PCDisplaySwitch.exe (.NET Framework 4.x launcher) -> Windows PowerShell 5.1 + WPF + WinForms components built into Windows',
        'artifact_type': 'Single-file executable launcher embedding the PowerShell/WPF application and its integrity manifest; per-user installer via Install.cmd',
        'installer': 'Install.cmd -> PCDisplaySwitch.exe --install -> Install-PCDisplaySwitch.ps1',
        'uninstaller': 'Uninstall.cmd -> PCDisplaySwitch.exe --uninstall -> Uninstall-PCDisplaySwitch.ps1',
        'install_scope': 'Current Windows user under %LOCALAPPDATA%\\Programs\\PCDisplaySwitch',
        'user_data': '%LOCALAPPDATA%\\PCDisplaySwitch; preserved on ordinary uninstall',
        'font': {'family': 'Dastkhat', 'release': 'v1.220',
                 'distribution': 'bundled and cached per-user; downloaded from the official GitHub source only if the bundled file fails verification',
                 'license': 'SIL Open Font License 1.1'},
        'validation': {
            'static': {'status': 'PASS', 'suites': qa['static']['suites']},
            'windows_runtime': {k: v for k, v in windows.items() if k != 'detail'},
            'hardware': {k: v for k, v in hardware.items() if k != 'detail'},
        },
        'gates': gates,
        'signing_policy': {'requested_at_build': signing_plan['planned'],
                           'note': 'The final signature state is recorded in RELEASE_MANIFEST.json after signing; this embedded manifest cannot contain it.'},
        'package_digest': digest,
        'application_license': 'MIT License — applies to PCDisplaySwitch source code and the seven owner-created artwork files; third-party components retain their own applicable licenses and terms. See LICENSE, LICENSE-STATUS.md and THIRD_PARTY_NOTICES.md.',
        'files': entries,
        'maintainer_website': MAINTAINER_WEBSITE, 'maintainer_github_profile': MAINTAINER_GITHUB,
        'about_page': True,
        'hardware_target': 'Two physical displays: one DDC/CI input-switchable display and one Windows desktop display; selected by stable physical identity',
    }


# --------------------------------------------------------------------------- archives and launcher
def make_zip(path, entries, prefix=''):
    with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for arc, src in entries:
            zi = zipfile.ZipInfo(prefix + arc, date_time=ZIP_DATE)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o644 << 16
            with open(src, 'rb') as f:
                z.writestr(zi, f.read())


def payload_manifest_text(files):
    lines = ['PCDS-PAYLOAD-MANIFEST/1']
    for rel in files:
        full = os.path.join(ROOT, rel)
        lines.append('%s\t%d\t%s' % (sha(full), os.path.getsize(full), rel))
    return '\n'.join(lines) + '\n'


def informational_version(version, channel):
    return version if channel == 'Stable' else '%s-%s' % (version, {'Preview': 'preview', 'Release Candidate': 'rc'}[channel])


def compile_launcher(version, channel, payload_zip, manifest_file, exe, workdir):
    info = os.path.join(workdir, 'AssemblyInfo.Version.generated.cs')
    with open(info, 'w', encoding='utf-8', newline='\n') as f:
        f.write('using System.Reflection;\n[assembly: AssemblyVersion("%s.0")]\n[assembly: AssemblyFileVersion("%s.0")]\n[assembly: AssemblyInformationalVersion("%s")]\n'
                % (version, version, informational_version(version, channel)))
    subprocess.check_call([MCS, '-sdk:4.5', '-target:winexe', '-optimize+', '-out:' + exe,
                           '-win32icon:' + os.path.join(ROOT, 'assets', 'pcdisplayswitch.ico'),
                           '-resource:%s,payload.zip' % payload_zip, '-resource:%s,payload.manifest' % manifest_file,
                           '-r:System.Windows.Forms.dll', '-r:System.IO.Compression.dll', '-r:System.Drawing.dll',
                           os.path.join(ROOT, 'launcher', 'PCDisplaySwitch.Launcher.cs'), os.path.join(ROOT, 'launcher', 'PayloadIntegrity.cs'), info])


def launcher_smoke_test(exe, workdir):
    """Run the finished launcher under Mono: it must extract, verify and re-verify its embedded runtime, and repair corruption."""
    if not shutil.which(MONO):
        raise BuildError('Launcher smoke test requires mono.')
    home = os.path.join(workdir, 'smoke-home')
    os.makedirs(home)
    env = dict(os.environ, HOME=home, XDG_DATA_HOME=os.path.join(home, 'data'))

    def run():
        return subprocess.run([MONO, exe, '--verify-runtime'], env=env, capture_output=True, text=True, timeout=180)
    first = run()
    runtime_root = os.path.join(home, 'data', PRODUCT, 'runtime')
    dirs = os.listdir(runtime_root) if os.path.isdir(runtime_root) else []
    if first.returncode != 0 or len(dirs) != 1 or not re.search(r'-[0-9a-f]{64}$', dirs[0]):
        raise BuildError('Launcher smoke test failed on first run (exit %s): %s' % (first.returncode, (first.stdout + first.stderr)[-1000:]))
    target = os.path.join(runtime_root, dirs[0])
    victim = os.path.join(target, 'PCDisplaySwitch.ps1')
    with open(victim, 'ab') as f:
        f.write(b'\n# tamper')
    second = run()
    with open(victim, 'rb') as f:
        repaired = b'# tamper' not in f.read()
    if second.returncode != 0 or not repaired:
        raise BuildError('Launcher smoke test: a corrupted cached runtime was not rejected and rebuilt.')
    os.remove(os.path.join(target, '.complete'))
    third = run()
    if third.returncode != 0 or not os.path.isfile(os.path.join(target, '.complete')):
        raise BuildError('Launcher smoke test: a missing completion marker was not repaired.')
    return {'name': 'launcher-smoke-mono', 'tool': 'mono', 'status': 'PASS', 'pass': 3, 'fail': 0, 'skip': 0}


# --------------------------------------------------------------------------- final verification
def verify_release(out, version, expected):
    """Re-hash every artifact and compare with what was recorded; inspect archive contents."""
    problems = []
    for name, digest in expected['artifacts'].items():
        p = os.path.join(out, name)
        if not os.path.isfile(p) or sha(p) != digest:
            problems.append('artifact hash mismatch: ' + name)
    sums = {}
    with open(os.path.join(out, 'SHA256SUMS.txt'), encoding='utf-8') as f:
        for line in f:
            h, n = line.rstrip('\n').split('  ', 1)
            sums[n] = h
    if sums != expected['artifacts']:
        problems.append('SHA256SUMS.txt does not match the artifacts')
    win = os.path.join(out, 'PCDisplaySwitch-%s-win-x64.zip' % version)
    prefix = 'PCDisplaySwitch-%s/' % version
    with zipfile.ZipFile(win) as z:
        names = {n[len(prefix):] for n in z.namelist() if n.startswith(prefix)}
        for req in PACKAGE_REQUIRED:
            if req not in names:
                problems.append('release package is missing ' + req)
        inner = {}
        for line in z.read(prefix + 'SHA256SUMS.txt').decode('utf-8').splitlines():
            h, n = line.split('  ', 1)
            inner[n] = h
        for n, h in inner.items():
            if sha_bytes(z.read(prefix + n)) != h:
                problems.append('package SHA256SUMS mismatch: ' + n)
        if sha_bytes(z.read(prefix + 'PCDisplaySwitch.exe')) != expected['artifacts']['PCDisplaySwitch.exe']:
            problems.append('exe in the package differs from the standalone exe')
        manifest = json.loads(z.read(prefix + 'BUILD_MANIFEST.json').decode('utf-8-sig'))
        if manifest['version'] != version or manifest['release_channel'] != expected['channel']:
            problems.append('BUILD_MANIFEST.json version/channel does not match the build')
    src = os.path.join(out, 'PCDisplaySwitch-%s-source.zip' % version)
    with zipfile.ZipFile(src) as z:
        for n in z.namelist():
            normalized = '/' + n.replace('\\', '/')
            if (n.lower().endswith(FORBIDDEN_SOURCE_SUFFIXES) or '__pycache__' in n
                    or '/dist/' in normalized or '/GitHub-Final/' in normalized or '/.git/' in normalized):
                problems.append('source archive contains an unwanted file: ' + n)
    if problems:
        raise BuildError('Release verification failed:\n  ' + '\n  '.join(problems))


# --------------------------------------------------------------------------- main
def load_json(path):
    with open(path, encoding='utf-8-sig') as f:
        return json.load(f)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--windows-results', default=os.environ.get('PCDS_WINDOWS_RESULTS'),
                    help='results JSON from Test-PCDisplaySwitch.ps1 on Windows PowerShell 5.1')
    ap.add_argument('--hardware-results', default=os.environ.get('PCDS_HARDWARE_RESULTS'), help='filled qa/hardware-results.template.json')
    ap.add_argument('--channel', default=os.environ.get('PCDS_REQUESTED_CHANNEL'), choices=[None] + [c.lower().replace(' ', '-') for c in CHANNELS],
                    help='request a channel; the build fails if the evidence does not support it')
    args = ap.parse_args(argv)
    requested = next((c for c in CHANNELS if c.lower().replace(' ', '-') == args.channel), None) if args.channel else None

    version = read_version()
    check_version_consistency(version)
    signing = SigningConfig.from_env()
    signing_plan = signing.prepare()
    scan_source_tree(secret_values=[signing.password])

    work = tempfile.mkdtemp(prefix='pcds-build-')
    try:
        # 1. static validation: every suite must actually run and pass
        ps_summary, ps_doc = run_powershell_tests(os.path.join(work, 'ps-results.json'), version)
        c = ps_summary['counts']
        suites = [{'name': 'powershell-package-checks', 'tool': 'pwsh', 'status': 'PASS', 'pass': c['PASS'], 'fail': 0, 'skip': c['SKIP']},
                  run_launcher_tests(work), run_build_tests()]
        qa = write_qa(version, suites, ps_doc)

        # 2. Windows / hardware evidence, bound to the source digest
        digest = package_digest([{'path': p, 'sha256': sha(os.path.join(ROOT, p))} for p in payload_files()])
        windows = {'status': 'NOT_RUN', 'detail': 'No Windows PowerShell 5.1 evidence supplied.'}
        if args.windows_results:
            windows = validate_windows_evidence(load_json(args.windows_results), digest, version)
        hardware = {'status': 'NOT_RUN', 'detail': 'No hardware acceptance evidence supplied.'}
        if args.hardware_results:
            hardware = validate_hardware_evidence(load_json(args.hardware_results), digest, version)

        gates = compute_gates(True, windows, hardware, signing_plan)
        channel = determine_channel(gates, requested)
        print('Channel: %s' % channel)

        # 3. generated documents (excluded from the digest), manifest, payload
        if signing_plan['planned']:
            signing_line = 'Signing requested; the result is verified after the build and recorded in RELEASE_MANIFEST.json.'
        else:
            signing_line = 'Unsigned. Authenticode signing is pending: no certificate was supplied. The publisher is not verified.'
        write_report(version, channel, qa, gates, windows, hardware, signing_line)
        files = payload_files()
        entries = [{'path': p, 'size_bytes': os.path.getsize(os.path.join(ROOT, p)), 'sha256': sha(os.path.join(ROOT, p))} for p in files]
        if package_digest(entries) != digest:
            raise BuildError('Source files changed during the build.')
        manifest = build_manifest(version, channel, entries, digest, qa, gates, windows, hardware, signing_plan)
        write_utf8_sig(os.path.join(ROOT, 'BUILD_MANIFEST.json'), json.dumps(manifest, ensure_ascii=False, indent=2))

        shutil.rmtree(OUT, ignore_errors=True)
        os.makedirs(OUT)
        payload_list = sorted(set(payload_files() + ['BUILD_MANIFEST.json']))
        payload = os.path.join(work, 'payload.zip')
        make_zip(payload, [(p, os.path.join(ROOT, p)) for p in payload_list])
        pm = os.path.join(work, 'payload.manifest')
        with open(pm, 'w', encoding='utf-8', newline='\n') as f:
            f.write(payload_manifest_text(payload_list))
        exe = os.path.join(OUT, 'PCDisplaySwitch.exe')
        compile_launcher(version, channel, payload, pm, exe, work)

        # 4. sign and verify, then smoke-test the finished file
        signing_result = {'status': 'unsigned', 'publisher_verified': False, 'reason': 'No code-signing certificate supplied.'}
        if signing_plan['planned']:
            signing.sign(exe)
            signing_result = signing.verify(exe)
        suites.append(launcher_smoke_test(exe, work))

        # 5. package, hash after signing, verify
        stage = os.path.join(work, 'stage')
        os.makedirs(stage)
        shutil.copy(exe, stage)
        for d in ['Install.cmd', 'Uninstall.cmd'] + DOC_FILES:
            shutil.copy(os.path.join(ROOT, d), stage)
        with open(os.path.join(stage, 'SHA256SUMS.txt'), 'w', newline='\n') as f:
            for k in sorted(os.listdir(stage)):
                if k != 'SHA256SUMS.txt':
                    f.write('%s  %s\n' % (sha(os.path.join(stage, k)), k))
        win = os.path.join(OUT, 'PCDisplaySwitch-%s-win-x64.zip' % version)
        make_zip(win, [(f, os.path.join(stage, f)) for f in sorted(os.listdir(stage))], prefix='PCDisplaySwitch-%s/' % version)
        srcz = os.path.join(OUT, 'PCDisplaySwitch-%s-source.zip' % version)
        src_entries = [(rel, os.path.join(ROOT, rel)) for rel in source_files()]
        make_zip(srcz, src_entries, prefix='PCDisplaySwitch-%s-source/' % version)

        artifacts = {os.path.basename(p): sha(p) for p in (exe, win, srcz)}
        with open(os.path.join(OUT, 'SHA256SUMS.txt'), 'w', newline='\n') as f:
            for k, v in artifacts.items():
                f.write('%s  %s\n' % (v, k))
        release = {
            'name': PRODUCT, 'version': version, 'release_channel': channel, 'generated_at': now(),
            'publisher': {'name': PUBLISHER, 'verified': bool(signing_result.get('publisher_verified'))},
            'signing': signing_result,
            'validation': {'static': {'status': 'PASS', 'suites': suites}, 'windows_runtime': {k: v for k, v in windows.items() if k != 'detail'},
                           'hardware': {k: v for k, v in hardware.items() if k != 'detail'}},
            'gates': gates, 'package_digest': digest,
            'artifacts': [{'file': k, 'sha256': v, 'size_bytes': os.path.getsize(os.path.join(OUT, k))} for k, v in artifacts.items()],
        }
        with open(os.path.join(OUT, 'RELEASE_MANIFEST.json'), 'w', encoding='utf-8', newline='\n') as f:
            json.dump(release, f, ensure_ascii=False, indent=2)
        verify_release(OUT, version, {'artifacts': artifacts, 'channel': channel})
        print(json.dumps({'channel': channel, 'artifacts': artifacts}, indent=2))
        print('static suites:', ', '.join('%s=%s(%d)' % (s['name'], s['status'], s['pass']) for s in suites))
        print('open gates:', ', '.join('%s=%s' % (k, g['status']) for k, g in gates.items() if g['status'] != 'PASS') or 'none')
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == '__main__':
    try:
        main()
    except BuildError as e:
        print('BUILD FAILED: ' + str(e), file=sys.stderr)
        sys.exit(1)
