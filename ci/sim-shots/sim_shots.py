#!/usr/bin/env python3
"""Simulator screenshots for a test branch. PERSONAL CI, NOT FOR UPSTREAM (lives on sim/* branches only).

Run by .github/workflows/sim-shots.yml on a Mac runner:  python3 -I ci/sim-shots/sim_shots.py .sim-shots.yml
It builds the app for the iOS Simulator (unsigned, Debug), boots a named simulator, installs and launches the app,
runs the steps of .sim-shots.yml and saves screenshots (PNG, scaled down) plus a summary into $SIMSHOTS_OUT/artifact.

.sim-shots.yml (a small YAML subset: "key: value" lines and "- item" lists; # starts a comment):
  project: ios/App.xcodeproj      (or workspace: X.xcworkspace)
  scheme: App
  configuration: Debug            (default Debug)
  app: App.app                    (optional: which .app of the build products; default: the one named like the scheme)
  generate: xcodegen generate     (optional: run before the build, e.g. for XcodeGen projects)
  prebuild:                       (optional: shell commands run in the repo root before the build, in order)
    - make ios-libs
  build_settings:                 (optional: extra KEY=VALUE build settings)
    - SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG SIMSHOTS
  device: iPhone 17 Pro           (simulator model; several: "iPhone 17 Pro, iPad Pro 13-inch (M5)"; a close name is
                                   matched to the newest such model; default iPhone 17 Pro)
  appearance: light               (light or dark)
  status_bar: clean               (clean = 9:41, full battery; off = as it is)
  software_keyboard: false        (true: show the on-screen keyboard instead of the Mac's hardware keyboard)
  launch_args: -SomeFlag YES      (arguments for every launch)
  max_px: 1400                    (screenshots are scaled down so the longest side is at most this)
  steps:                          (run in order on each device after the app is installed and launched once)
    - wait 3
    - shot home

Steps. Host steps (simctl, always available):
  shot <name>                 screenshot of the whole simulator screen -> NN-<device>-<name>.png
  wait <seconds>              pause (at most 120)
  launch [args...]            quit and start the app again (with launch_args plus these args)
  terminate                   quit the app
  openurl <url>               open a URL (deep link or https) in the simulator
  appearance light|dark       switch dark mode
  location <lat>,<lon>        set the simulated location
  statusbar clean|off         override or clear the status bar
  run <script> [args...]      run a script of this repo (env SIMSHOTS_UDID, SIMSHOTS_BUNDLE_ID, SIMSHOTS_APP)
UI steps (XCUITest; the harness in ci/sim-shots/harness is built only when one of these is used):
  tap <target>                tap an element (accessibility identifier or label; else label containing the text)
  tap @<x>,<y>                tap a point; x, y from 0 to 1 across the app's window (0.5,0.5 = centre)
  doubletap <target|@x,y>     double tap
  longpress <target|@x,y> [s] press and hold (default 1 s)
  type <text>                 type into the focused field
  swipe up|down|left|right [<target>]
  drag @x1,y1 @x2,y2 [s]      press at the first point, drag to the second (default 0.5 s hold first)
  rotate portrait|landscape|landscape-left|landscape-right|upside-down
  waitfor <target> [s]        wait until an element exists (default 10 s)
  home                        press the home button
  tree                        save the accessibility tree of the app (ui-tree-NN.txt) to find labels
A failing step is recorded and the next step runs; the job then ends red. When a target is not found the
accessibility tree is saved automatically. Output: PNGs, summary.md, manifest.json, app-log-<device>.txt
(the app's log), crash-*.txt (crash reports), build-errors.txt (when the build fails).
Caches: DerivedData lives in $SIMSHOTS_CACHE (default ~/Library/Caches/sim-shots/<owner_repo>) and survives runs.
"""
import datetime, glob, json, os, plistlib, re, shlex, shutil, signal, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.getcwd()
REPO = os.environ.get('GITHUB_REPOSITORY', 'local/repo')
OUT = os.path.abspath(os.environ.get('SIMSHOTS_OUT') or os.path.join(ROOT, 'build/sim-shots'))
ART = os.path.join(OUT, 'artifact')
CACHE = os.path.abspath(os.environ.get('SIMSHOTS_CACHE') or os.path.expanduser('~/Library/Caches/sim-shots/' + re.sub(r'[^A-Za-z0-9._-]', '_', REPO)))
HOST_STEPS = {'shot', 'wait', 'launch', 'terminate', 'openurl', 'appearance', 'location', 'statusbar', 'run'}
UI_STEPS = {'tap', 'doubletap', 'longpress', 'type', 'swipe', 'drag', 'rotate', 'waitfor', 'home', 'tree'}
T0 = time.time()
timings, notes, results = {}, [], []
ok_all = True


def log(*a):
    print(' '.join(str(x) for x in a), flush=True)


def run(cmd, timeout=600, check=False, quiet=False, env=None, cwd=None, out=None):
    """Run a command; returns (code, output). out=<file> writes the output there instead of keeping it."""
    if not quiet: log('$', ' '.join(shlex.quote(c) for c in cmd) if isinstance(cmd, list) else cmd)
    e = dict(os.environ); e.update(env or {})
    try:
        if out:
            with open(out, 'w') as f:
                r = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, timeout=timeout, env=e, cwd=cwd or ROOT, shell=isinstance(cmd, str), stdin=subprocess.DEVNULL)
            text = ''
        else:
            r = subprocess.run(cmd, capture_output=True, text=True, errors='replace', timeout=timeout, env=e, cwd=cwd or ROOT, shell=isinstance(cmd, str), stdin=subprocess.DEVNULL)
            text = (r.stdout or '') + (r.stderr or '')
    except subprocess.TimeoutExpired:
        if check: raise SystemExit(f'timed out after {timeout}s: {cmd}')
        return 124, f'timed out after {timeout}s'
    if check and r.returncode != 0:
        raise SystemExit(f'failed ({r.returncode}): {cmd}\n{text[-3000:]}')
    return r.returncode, text


# ---- config -------------------------------------------------------------------------------------------------------------
def unquote(v):
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in '"\'': return v[1:-1]
    return v


def strip_comment(line):
    q = None
    for i, c in enumerate(line):
        if q:
            if c == q: q = None
        elif c in '"\'': q = c
        elif c == '#' and (i == 0 or line[i - 1] in ' \t'): return line[:i]
    return line


def load_config(path):
    cfg, key = {}, None
    with open(path, encoding='utf-8') as f:
        for n, raw in enumerate(f, 1):
            line = strip_comment(raw.rstrip('\n')).rstrip()
            if not line.strip(): continue
            s = line.strip()
            if s.startswith('- '):
                if key is None or not isinstance(cfg.get(key), list): raise SystemExit(f'{path}:{n}: a "- " item outside a list')
                cfg[key].append(unquote(s[2:])); continue
            m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(.*)$', s)
            if not m or line[0] in ' \t': raise SystemExit(f'{path}:{n}: expected "key: value" or "- item": {s[:80]}')
            key, val = m.group(1), m.group(2).strip()
            cfg[key] = unquote(val) if val else []
    return cfg


def as_list(v): return v if isinstance(v, list) else ([v] if v else [])


def truthy(v): return str(v).strip().lower() in ('1', 'true', 'yes', 'on')


def parse_steps(lines):
    steps = []
    for n, line in enumerate(lines, 1):
        try: parts = shlex.split(line)
        except ValueError as e: raise SystemExit(f'step {n} "{line}": {e}')
        if not parts: continue
        op = parts[0].lower()
        if op not in HOST_STEPS | UI_STEPS: raise SystemExit(f'step {n} "{line}": unknown step "{op}" (see ci/sim-shots/sim_shots.py)')
        steps.append({'n': n, 'op': op, 'args': parts[1:], 'line': line})
    return steps


# ---- simulators ---------------------------------------------------------------------------------------------------------
def vkey(s): return [int(x) for x in re.findall(r'\d+', s or '')]


def simctl_json():
    code, out = run(['xcrun', 'simctl', 'list', '-j'], timeout=120, quiet=True)
    if code: raise SystemExit('xcrun simctl list failed:\n' + out[-2000:])
    return json.loads(out)


def pick_type(want, types):
    names = {t['name']: t['identifier'] for t in types}
    lower = {n.lower(): n for n in names}
    if want.lower() in lower: return lower[want.lower()], names[lower[want.lower()]], None
    close = [n for n in names if want.lower() in n.lower()]
    if not close:
        fam = 'iPad' if 'ipad' in want.lower() else 'iPhone'
        close = [n for n in names if re.fullmatch(fam + r' \d+ Pro', n)] or [n for n in names if n.startswith(fam)]
    if not close: raise SystemExit(f'no simulator model like "{want}"; models: {", ".join(sorted(names))}')
    best = sorted(close, key=lambda n: (vkey(n), -len(n)), reverse=True)[0]
    return best, names[best], f'"{want}" is not a simulator model here; used {best}'


def pick_device(want, data):
    name, tid, note = pick_type(want, data.get('devicetypes', []))
    rts = [r for r in data.get('runtimes', []) if r.get('isAvailable', True) and (r.get('platform') == 'iOS' or r.get('name', '').startswith('iOS'))]
    rts.sort(key=lambda r: vkey(r.get('version')), reverse=True)
    rt = next((r for r in rts if r.get('supportedDeviceTypes') is None or any(s.get('identifier') == tid for s in r['supportedDeviceTypes'])), None)
    if not rt: raise SystemExit(f'no iOS simulator runtime supports {name}')
    label = f'sim-shots {name}'
    udid = next((d['udid'] for d in data.get('devices', {}).get(rt['identifier'], []) if d.get('name') == label and d.get('isAvailable', True)), None)
    created = False
    if not udid:
        code, out = run(['xcrun', 'simctl', 'create', label, tid, rt['identifier']], timeout=180)
        if code: raise SystemExit(f'simctl create failed: {out[-1000:]}')
        udid, created = out.strip().splitlines()[-1].strip(), True
    return {'name': name, 'runtime': rt.get('name') or rt['identifier'], 'udid': udid, 'slug': re.sub(r'[^a-z0-9]+', '-', name.lower()).strip('-'), 'created': created, 'note': note}


# ---- build --------------------------------------------------------------------------------------------------------------
def build(cfg, dev_udid):
    dd = os.path.join(CACHE, 'DerivedData')
    os.makedirs(dd, exist_ok=True)
    conf = cfg.get('configuration') or 'Debug'
    if cfg.get('generate'):
        t = time.time(); code, out = run(cfg['generate'], timeout=600)
        log(out[-3000:])
        if code: fail_build('generate', out)
        timings['generate_s'] = round(time.time() - t, 1)
    t = time.time()
    for c in as_list(cfg.get('prebuild')):
        code, out = run(c, timeout=1800, env={'SIMSHOTS_CACHE': CACHE})
        log(out[-4000:])
        if code: fail_build(f'prebuild "{c}"', out)
    timings['prebuild_s'] = round(time.time() - t, 1)
    where = ['-workspace', cfg['workspace']] if cfg.get('workspace') else ['-project', cfg['project']]
    cmd = ['xcodebuild', 'build', *where, '-scheme', cfg['scheme'], '-configuration', conf, '-destination', f'id={dev_udid}',
           '-derivedDataPath', dd, 'CODE_SIGNING_ALLOWED=NO', 'COMPILER_INDEX_STORE_ENABLE=NO', *as_list(cfg.get('build_settings'))]
    t = time.time(); blog = os.path.join(OUT, 'build.log')
    code, _ = run(cmd, timeout=2400, out=blog)
    timings['build_s'] = round(time.time() - t, 1)
    text = open(blog, errors='replace').read()
    if code: fail_build('xcodebuild build', text)
    prods = os.path.join(dd, 'Build/Products', f'{conf}-iphonesimulator')
    want = cfg.get('app') or (cfg['scheme'] + '.app')
    app = os.path.join(prods, want)
    if not os.path.isdir(app):
        apps = [a for a in glob.glob(os.path.join(prods, '*.app'))]
        if len(apps) != 1: fail_build('find the app', f'no {want} in {prods}; apps there: {[os.path.basename(a) for a in apps]} (set "app:" in .sim-shots.yml)')
        app = apps[0]
    info = plistlib.load(open(os.path.join(app, 'Info.plist'), 'rb'))
    return app, info['CFBundleIdentifier'], info.get('CFBundleExecutable', '')


def fail_build(what, text):
    lines = text.splitlines()
    errs = [l for l in lines if re.search(r'error:|\*\* BUILD FAILED|fatal|FAILED', l)]
    body = '\n'.join(errs[-80:]) + '\n\n--- last lines ---\n' + '\n'.join(lines[-80:])
    open(os.path.join(ART, 'build-errors.txt'), 'w').write(f'{what} failed\n\n{body}\n')
    log(f'::error::{what} failed'); log(body)
    finish(False, f'{what} failed: see build-errors.txt')


# ---- the UI-test harness ------------------------------------------------------------------------------------------------
def build_harness():
    hdir = os.path.join(HERE, 'harness')
    if not shutil.which('xcodegen'):
        raise SystemExit('::error::UI steps need xcodegen on the runner, and it is not installed. On the Mac: brew install xcodegen (ask the owner).')
    t = time.time()
    code, out = run(['xcodegen', 'generate', '--quiet'], cwd=hdir, timeout=300)
    if code: fail_build('xcodegen (harness)', out)
    dd = os.path.join(CACHE, 'DerivedData-harness')
    hlog = os.path.join(OUT, 'harness-build.log')
    code, _ = run(['xcodebuild', 'build-for-testing', '-project', os.path.join(hdir, 'SimShotsHarness.xcodeproj'), '-scheme', 'SimShotsHarness',
                   '-destination', 'generic/platform=iOS Simulator', '-derivedDataPath', dd, 'COMPILER_INDEX_STORE_ENABLE=NO'], timeout=1200, out=hlog)
    timings['harness_build_s'] = round(time.time() - t, 1)
    if code: fail_build('harness build', open(hlog, errors='replace').read())
    return hdir, dd


# ---- one device ---------------------------------------------------------------------------------------------------------
class Device:
    def __init__(self, d, cfg, app, bundle, exe, shotno):
        self.d, self.cfg, self.app, self.bundle, self.exe, self.shotno = d, cfg, app, bundle, exe, shotno
        self.u = d['udid']; self.logproc = None; self.logf = None; self.started = time.time()

    def sc(self, *a, timeout=120): return run(['xcrun', 'simctl', *a], timeout=timeout)

    def launch(self, extra=()):
        args = shlex.split(self.cfg.get('launch_args') or '') + list(extra)
        code, out = self.sc('launch', '--terminate-running-process', self.u, self.bundle, *args, timeout=120)
        if code: raise RuntimeError('launch failed: ' + out.strip()[-300:])

    def shot(self, name):
        self.shotno[0] += 1
        name = re.sub(r'[^A-Za-z0-9._-]+', '-', name or 'shot').strip('-')[:60] or 'shot'
        fn = f'{self.shotno[0]:02d}-{self.d["slug"]}-{name}.png'
        p = os.path.join(ART, fn)
        code, out = self.sc('io', self.u, 'screenshot', '--type=png', p, timeout=60)
        if code or not os.path.exists(p): raise RuntimeError('screenshot failed: ' + out.strip()[-300:])
        mx = int(self.cfg.get('max_px') or 1400)
        run(['sips', '-Z', str(mx), p], timeout=60, quiet=True)
        return fn

    def host_step(self, s):
        op, a = s['op'], s['args']
        if op == 'shot': return 'saved ' + self.shot(' '.join(a))
        if op == 'wait':
            time.sleep(min(120.0, float(a[0]) if a else 1.0)); return 'ok'
        if op == 'launch': self.launch(a); return 'ok'
        if op == 'terminate': self.sc('terminate', self.u, self.bundle); return 'ok'
        if op == 'openurl':
            if not a: raise RuntimeError('openurl needs a URL')
            code, out = self.sc('openurl', self.u, a[0])
            if code: raise RuntimeError(out.strip()[-300:])
            return 'ok'
        if op == 'appearance':
            mode = (a[0] if a else 'light').lower()
            if mode not in ('light', 'dark'): raise RuntimeError('appearance light or dark')
            self.sc('ui', self.u, 'appearance', mode); return 'ok'
        if op == 'location':
            if not a or not re.fullmatch(r'-?\d+(\.\d+)?,-?\d+(\.\d+)?', a[0]): raise RuntimeError('location <lat>,<lon>')
            self.sc('location', self.u, 'set', a[0]); return 'ok'
        if op == 'statusbar':
            self.status_bar((a[0] if a else 'clean').lower() != 'off'); return 'ok'
        if op == 'run':
            if not a: raise RuntimeError('run needs a script path')
            p = os.path.normpath(a[0])
            if p.startswith('..') or os.path.isabs(p) or not os.path.isfile(os.path.join(ROOT, p)): raise RuntimeError(f'run: {a[0]} is not a file of this repo')
            code, out = run(['bash', p, *a[1:]], timeout=300, env={'SIMSHOTS_UDID': self.u, 'SIMSHOTS_BUNDLE_ID': self.bundle, 'SIMSHOTS_APP': self.app})
            log(out[-3000:])
            if code: raise RuntimeError(f'{a[0]} exited {code}: ' + out.strip()[-300:])
            return 'ok'
        raise RuntimeError('not a host step')

    def status_bar(self, on):
        if on:
            self.sc('status_bar', self.u, 'override', '--time', '9:41', '--dataNetwork', 'wifi', '--wifiMode', 'active', '--wifiBars', '3',
                    '--cellularMode', 'active', '--cellularBars', '4', '--batteryState', 'charged', '--batteryLevel', '100')
        else: self.sc('status_bar', self.u, 'clear')

    def prepare(self):
        t = time.time()
        run(['xcrun', 'simctl', 'boot', self.u], timeout=300)            # "already booted" is fine
        code, out = run(['xcrun', 'simctl', 'bootstatus', self.u, '-b'], timeout=600)
        if code: raise RuntimeError('simulator did not boot: ' + out.strip()[-500:])
        timings.setdefault('boot_s', []).append(round(time.time() - t, 1))
        self.sc('ui', self.u, 'appearance', (self.cfg.get('appearance') or 'light').lower())
        if (self.cfg.get('status_bar') or 'clean').lower() != 'off': self.status_bar(True)
        self.sc('uninstall', self.u, self.bundle)                         # fresh app data on every run
        code, out = self.sc('install', self.u, self.app, timeout=300)
        if code: raise RuntimeError('install failed: ' + out.strip()[-500:])
        pred = f'subsystem == "{self.bundle}" OR process == "{self.exe}"' if self.exe else f'subsystem == "{self.bundle}"'
        self.logf = open(os.path.join(OUT, f'app-log-{self.d["slug"]}.txt'), 'w')
        self.logproc = subprocess.Popen(['xcrun', 'simctl', 'spawn', self.u, 'log', 'stream', '--style', 'compact', '--level', 'debug', '--predicate', pred],
                                        stdout=self.logf, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, start_new_session=True)
        self.started = time.time()
        self.launch()

    def run_steps(self, steps, harness):
        t = time.time()
        if any(s['op'] in UI_STEPS for s in steps): self.run_ui(steps, harness)
        else:
            for s in steps: self.record(s, *self.try_host(s))
        timings.setdefault('steps_s', []).append(round(time.time() - t, 1))

    def try_host(self, s):
        try: return True, self.host_step(s)
        except Exception as e: return False, f'{type(e).__name__}: {e}'

    def record(self, s, good, text):
        global ok_all
        ok_all &= good
        results.append({'device': self.d['name'], 'step': s['n'], 'line': s['line'], 'ok': good, 'result': str(text)[:300]})
        log(f'[{self.d["slug"]}] step {s["n"]} {s["line"]!r}: {"ok" if good else "FAILED"} {text if text != "ok" else ""}')

    def run_ui(self, steps, harness):
        hdir, dd = harness
        work = os.path.join(CACHE, 'ui-run', self.d['slug'])
        shutil.rmtree(work, ignore_errors=True); os.makedirs(work)
        plan = {'bundleId': self.bundle, 'hostTimeout': 330,
                'steps': [{'i': k, 'kind': 'ui' if s['op'] in UI_STEPS or s['op'] == 'wait' else 'host', 'op': s['op'], 'args': s['args']} for k, s in enumerate(steps)]}
        json.dump(plan, open(os.path.join(work, 'steps.json'), 'w'))
        tlog = os.path.join(OUT, f'ui-test-{self.d["slug"]}.log')
        env = dict(os.environ, TEST_RUNNER_SIMSHOTS_DIR=work)
        p = subprocess.Popen(['xcodebuild', 'test-without-building', '-project', os.path.join(hdir, 'SimShotsHarness.xcodeproj'), '-scheme', 'SimShotsHarness',
                              '-destination', f'id={self.u}', '-derivedDataPath', dd, '-resultBundlePath', os.path.join(OUT, f'ui-{self.d["slug"]}.xcresult')],
                             stdout=open(tlog, 'w'), stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, env=env, cwd=ROOT)
        done, deadline = set(), time.time() + 300 + 120 * len(steps)
        while True:
            for k, s in enumerate(steps):
                if k in done or not os.path.exists(os.path.join(work, f'req-{k}')): continue
                good, text = self.try_host(s)
                done.add(k)
                with open(os.path.join(work, f'done-{k}.tmp'), 'w') as f: f.write(('ok\t' if good else 'error\t') + str(text))
                os.replace(os.path.join(work, f'done-{k}.tmp'), os.path.join(work, f'done-{k}'))
            if p.poll() is not None: break
            if time.time() > deadline: p.kill(); notes.append(f'{self.d["name"]}: UI test killed after the time limit'); break
            time.sleep(0.2)
        # results written by the harness, one line per step: "<i>\t<ok|error>\t<text>"
        got = {}
        try:
            for l in open(os.path.join(work, 'ui-results.txt'), errors='replace'):
                k, _, rest = l.rstrip('\n').partition('\t')
                st, _, text = rest.partition('\t')
                if k.isdigit(): got[int(k)] = (st == 'ok', text or st)
        except OSError: pass
        for k, s in enumerate(steps):
            if k in got: self.record(s, *got[k])
            else: self.record(s, False, 'not run (the UI test stopped before this step; see ui-test-' + self.d['slug'] + '.log)')
        for f in sorted(glob.glob(os.path.join(work, 'tree-*.txt'))):
            shutil.copy(f, os.path.join(ART, f'ui-{self.d["slug"]}-{os.path.basename(f)}'))
        if p.returncode not in (0, None) and not got:
            lines = open(tlog, errors='replace').read().splitlines()
            notes.append(f'{self.d["name"]}: UI test run failed (exit {p.returncode}): ' + ' | '.join(l for l in lines if 'error' in l.lower())[-600:])

    def finish(self):
        running = False
        code, out = run(['xcrun', 'simctl', 'spawn', self.u, 'launchctl', 'list'], timeout=60, quiet=True)
        if code == 0: running = f'UIKitApplication:{self.bundle}' in out
        if not running: notes.append(f'{self.d["name"]}: the app was NOT running at the end (crashed, quit, or a step terminated it)')
        if self.logproc:
            try: os.killpg(self.logproc.pid, signal.SIGTERM)
            except OSError: pass
            if self.logf: self.logf.close()
        lf = os.path.join(OUT, f'app-log-{self.d["slug"]}.txt')
        if os.path.exists(lf):
            data = open(lf, 'rb').read()[-300_000:]
            open(os.path.join(ART, os.path.basename(lf)), 'wb').write(data)
        for f in glob.glob(os.path.expanduser('~/Library/Logs/DiagnosticReports/*.ips')):
            b = os.path.basename(f)
            if self.exe and b.startswith(self.exe) and os.path.getmtime(f) >= self.started:
                txt = open(f, errors='replace').read()[:200_000]
                open(os.path.join(ART, f'crash-{self.d["slug"]}-{b}.txt'), 'w').write(txt)
                notes.append(f'{self.d["name"]}: crash report {b}')
        if not truthy(self.cfg.get('keep_booted')):
            self.sc('shutdown', self.u, timeout=120)
        return running


# ---- summary ------------------------------------------------------------------------------------------------------------
MANIFEST = {}


def finish(good, why=''):
    timings['total_s'] = round(time.time() - T0, 1)
    shots = sorted(f for f in os.listdir(ART) if f.endswith('.png')) if os.path.isdir(ART) else []
    man = dict(MANIFEST, ok=bool(good and ok_all), why=why, timings=timings, notes=notes, steps=results, shots=shots,
               commit=os.environ.get('GITHUB_SHA', ''), branch=os.environ.get('GITHUB_REF_NAME', ''), run_id=os.environ.get('GITHUB_RUN_ID', ''),
               at=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'))
    json.dump(man, open(os.path.join(ART, 'manifest.json'), 'w'), indent=1)
    md = [f'### Sim shots: {"OK" if man["ok"] else "FAILED"}', '']
    if why: md += [f'- {why}']
    for d in man.get('devices', []): md.append(f'- Device: {d["name"]} ({d["runtime"]}){" (new simulator)" if d.get("created") else ""}' + (f'; {d["note"]}' if d.get('note') else ''))
    md.append('- Timings (s): ' + ', '.join(f'{k} {v}' for k, v in timings.items()))
    for n in notes: md.append(f'- Note: {n}')
    md += ['', '| device | step | result |', '|---|---|---|']
    for r in results: md.append(f'| {r["device"]} | `{r["line"]}` | {"ok" if r["ok"] else "**FAILED**"} {r["result"] if r["result"] != "ok" else ""} |')
    md += ['', 'Screenshots: ' + (', '.join(shots) or '(none)'), '']
    open(os.path.join(ART, 'summary.md'), 'w').write('\n'.join(md))
    if os.environ.get('GITHUB_STEP_SUMMARY'):
        with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as f: f.write('\n'.join(md) + '\n')
    log('\n'.join(md))
    sys.exit(0 if man['ok'] else 1)


def main():
    global ok_all
    cfgpath = sys.argv[1] if len(sys.argv) > 1 else '.sim-shots.yml'
    shutil.rmtree(OUT, ignore_errors=True); os.makedirs(ART); os.makedirs(CACHE, exist_ok=True)
    if not os.path.exists(cfgpath): finish(False, f'{cfgpath} is missing')
    cfg = load_config(cfgpath)
    if not cfg.get('scheme') or not (cfg.get('project') or cfg.get('workspace')): finish(False, f'{cfgpath} needs "scheme:" and "project:" (or "workspace:")')
    steps = parse_steps(as_list(cfg.get('steps')) or ['wait 4', 'shot launch'])
    if truthy(cfg.get('software_keyboard')):
        run(['defaults', 'write', 'com.apple.iphonesimulator', 'ConnectHardwareKeyboard', '-bool', 'false'], timeout=30)
    data = simctl_json()
    wants = [w.strip() for w in (cfg.get('device') or 'iPhone 17 Pro').split(',') if w.strip()][:4]
    devs = [pick_device(w, data) for w in wants]
    MANIFEST['devices'] = devs
    for d in devs: run(['xcrun', 'simctl', 'boot', d['udid']], timeout=300)   # boots while the app builds
    app, bundle, exe = build(cfg, devs[0]['udid'])
    MANIFEST.update(bundle_id=bundle, app=os.path.basename(app))
    harness = build_harness() if any(s['op'] in UI_STEPS for s in steps) else None
    shotno = [0]
    for d in devs:
        dv = Device(d, cfg, app, bundle, exe, shotno)
        try:
            dv.prepare()
            dv.run_steps(steps, harness)
        except Exception as e:
            ok_all = False; notes.append(f'{d["name"]}: {type(e).__name__}: {e}')
        finally:
            try: dv.finish()
            except Exception as e: notes.append(f'{d["name"]}: cleanup: {e}')
    finish(True)


if __name__ == '__main__':
    main()
