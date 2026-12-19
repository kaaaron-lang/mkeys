#!/usr/bin/env python3
"""Vial firmware from QMK source, on the user's own computer. Used by Mkeys (Linux under WSL, macOS).

  vialgen.py check                      are the build tools there?
  vialgen.py setup                      download them (pinned versions) to ~/.mkeys-build
  vialgen.py build <id> <source> <out> [definition.json]
                                        id = vvvvpppp of the connected keyboard; source = folder or .zip

QMK source contains makefiles and C code that run while building. The build therefore runs
without network, without the user's files, and on a throw-away copy of the tree.
Lines starting with "@" are for the program: "@step text", "@done file", "@fail reason"."""
import sys, os, re, json, glob, shutil, subprocess, hashlib, platform, secrets, tempfile, urllib.request, zipfile, signal, threading, time, fcntl

MAC = sys.platform == 'darwin'
ROOT = os.path.join(os.path.expanduser('~'), '.mkeys-build')
TREE, TOOLS, PY = os.path.join(ROOT, 'vial-qmk'), os.path.join(ROOT, 'tools'), os.path.join(ROOT, 'py')
COMMIT = 'dd43959ae5c08d8a28d38a1acf7b04e86b14a344'
SUBS = ['lib/chibios', 'lib/chibios-contrib', 'lib/lufa', 'lib/vusb', 'lib/printf', 'lib/pico-sdk', 'lib/lvgl']
TC = 'https://github.com/qmk/qmk_toolchains/releases/download/v15.2.0-1/qmk_toolchains-gcc15.2.0-host_%s.tar.zst'
TC_SUM = {'linuxX64': '6b136919e3526f3f373e91f7d011a006e968a3169262d33cf6efa3e6c605c3ca', 'linuxARM64': '19fc33fcdb1f578f09d12a077f6478faafa1349ab6d60e5c4036f1dc0d034a5f',
          'macosARM64': 'e0be63992dc2fd87d8a0fa03e2e27e37f889dcbac41dc9096764f44601fdb63a', 'macosX64': 'b52bc70c44aeb3aff1ac15b0f1986bc649264dd1a966d7a514401c32cfd219c0'}
PIP = ['qmk==1.2.0', 'milc==2.1.0', 'argcomplete==3.6.3', 'colorama==0.4.6', 'dotty-dict==1.3.1', 'hjson==3.1.0', 'jsonschema==4.25.1', 'pygments==2.21.0', 'zstandard==0.25.0']
PIPW = ('https://files.pythonhosted.org/packages/de/f0/c81e05b613866b76d2d1066490adf1a3dbc4ee9d9c839961c3fc8a6997af/pip-26.0.1-py3-none-any.whl', 'bdb1b08f4274833d62c1aa29e20907365a2ceb950410df15fc9521bad440122b')
MAKE = {'linuxX64': ('http://archive.ubuntu.com/ubuntu/pool/main/m/make-dfsg/make_4.3-4.1build2_amd64.deb', '1fe6a815b56c7b6e9ce4086a363f09444bbd0a0d30e230c453d0b78e44b57a99'),
        'linuxARM64': ('http://ports.ubuntu.com/ubuntu-ports/pool/main/m/make-dfsg/make_4.3-4.1build2_arm64.deb', '3bbbf5d426bc68fc232fc4e20f135aaf3eb76a514839acf82eeffa0dce9c81d4')}
VERSION = '1'
SLIM = 'QMK_SETTINGS = no\nTAP_DANCE_ENABLE = no\nCOMBO_ENABLE = no\nKEY_OVERRIDE_ENABLE = no\nCONSOLE_ENABLE = no\nCOMMAND_ENABLE = no\nLTO_ENABLE = yes\n'

class Fail(Exception): pass
CHILD, JOBS, HELD = [], [], []
def watch():
    """--watch: the program holds our stdin open; when it goes away, so does the build"""
    def w():
        try:
            while os.read(0, 1): pass
        except OSError: pass
        for p in CHILD:
            try: os.killpg(p, signal.SIGKILL)
            except OSError: pass
        for d in list(JOBS): subprocess.run(['chmod', '-R', 'u+rwX', d], stderr=subprocess.DEVNULL); shutil.rmtree(d, ignore_errors=True)
        os._exit(3)
    threading.Thread(target=w, daemon=True).start()
def step(t): print('@step ' + t, flush=True)
def host(): return ('macos' if MAC else 'linux') + ('ARM64' if platform.machine() in ('arm64', 'aarch64') else 'X64')
def run(cmd, **k):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors='replace', **k)
    if p.returncode: raise Fail('%s failed: %s' % (' '.join(cmd[:3]), p.stdout[-400:].strip()))
    return p.stdout

# ---- build tools ----
def lock(how):
    """setup changes the shared tools, so nothing else may run then; builds may run side by side"""
    os.makedirs(ROOT, exist_ok=True); f = open(os.path.join(ROOT, 'lock'), 'w'); HELD.append(f)
    try: fcntl.flock(f, how | fcntl.LOCK_NB)
    except OSError: raise Fail('Another Mkeys build or setup is running. Try again when it is done.')
def ready():
    try: return open(os.path.join(ROOT, 'ready')).read() == VERSION
    except OSError: return False
def missing():
    """programs the system itself must provide"""
    m = [] if sys.version_info >= (3, 9) else ['Python 3.9 or newer']
    return m + [x for x in (('git', 'make') if MAC else ('git', 'unshare', 'setpriv', 'dpkg-deb')) if not shutil.which(x)]
def fetch(url, sha, to, name):
    """download and compare with the known checksum"""
    h = hashlib.sha256()
    try:
        with urllib.request.urlopen(url, timeout=60) as r, open(to, 'wb') as o:
            n, total, last = 0, int(r.headers.get('Content-Length') or 0), -1
            while True:
                b = r.read(1 << 20)
                if not b: break
                o.write(b); h.update(b); n += len(b); p = n * 100 // total if total else 0
                if p // 5 != last: last = p // 5; step('%s  %d%%' % (name, p))
    except OSError as e: raise Fail('Download failed: %s (%s)' % (name, e))
    if h.hexdigest() != sha: os.remove(to); raise Fail('Download does not match its checksum: ' + name)
def setup():
    lock(fcntl.LOCK_EX)
    if ready(): return
    m = missing()
    if m: raise Fail('missing: ' + ', '.join(m))
    os.makedirs(ROOT, exist_ok=True); h = host()
    if shutil.disk_usage(ROOT).free < 8 << 30: raise Fail('8 GB of free space is needed.')
    step('Python packages'); shutil.rmtree(PY, ignore_errors=True); w = os.path.join(ROOT, 'pip.whl'); fetch(PIPW[0], PIPW[1], w, 'Python packages')
    run([sys.executable, os.path.join(w, 'pip'), '-q', '--disable-pip-version-check', '--no-input', 'install', '--no-cache-dir', '--target', PY] + PIP); os.remove(w)
    if not os.path.isdir(os.path.join(TOOLS, 'ok')):
        shutil.rmtree(TOOLS, ignore_errors=True); os.makedirs(TOOLS); f = os.path.join(ROOT, 'tc.tar.zst'); fetch(TC % h, TC_SUM[h], f, 'Compilers'); step('Compilers  unpacking')
        run([sys.executable, '-c', 'import sys;sys.path.insert(0,sys.argv[3])\nimport zstandard,tarfile\nwith open(sys.argv[1],"rb") as f, zstandard.ZstdDecompressor().stream_reader(f) as z, tarfile.open(fileobj=z,mode="r|") as t: t.extractall(sys.argv[2])', f, TOOLS, PY]); os.remove(f)
        if not MAC: d = os.path.join(ROOT, 'make.deb'); fetch(MAKE[h][0], MAKE[h][1], d, 'make'); run(['dpkg-deb', '-x', d, os.path.join(TOOLS, 'deb')]); os.remove(d)
        os.mkdir(os.path.join(TOOLS, 'ok'))
    # git leaves lock files and half a repository when it is stopped: start again unless the last setup was finished
    mark = os.path.join(ROOT, 'ready')
    if os.path.exists(mark): os.remove(mark)
    elif os.path.isdir(TREE): shutil.rmtree(TREE, ignore_errors=True)
    step('vial-qmk'); g = ['git', '-C', TREE, '-c', 'advice.detachedHead=false']
    if not os.path.isdir(os.path.join(TREE, '.git')): os.makedirs(TREE, exist_ok=True); run(['git', 'init', '-q', TREE]); run(g + ['remote', 'add', 'origin', 'https://github.com/vial-kb/vial-qmk'])
    run(g + ['fetch', '-q', '--depth', '1', 'origin', COMMIT]); run(g + ['checkout', '-q', '-f', 'FETCH_HEAD'])
    for s in SUBS: step('vial-qmk  ' + s); run(g + ['submodule', 'update', '-q', '--init', '--depth', '1', s])
    open(os.path.join(ROOT, 'ready'), 'w').write(VERSION)

# ---- reading the source ----
def jload(p):
    try: t = open(p, encoding='utf-8', errors='replace').read()
    except OSError: return {}
    try: d = json.loads(t)
    except ValueError:
        try: d = json.loads(re.sub(r',(\s*[}\]])', r'\1', re.sub(r'("(?:\\.|[^"\\])*")|//[^\n]*|/\*.*?\*/', lambda m: m.group(1) or '', t, flags=re.S)))
        except ValueError: return {}
    return d if isinstance(d, dict) else {}
def num(v):
    try: return int(v, 0) if isinstance(v, str) else int(v)
    except (ValueError, TypeError): return None
def merge(a, b):
    for k, v in b.items(): a[k] = merge(dict(a[k]), v) if isinstance(v, dict) and isinstance(a.get(k), dict) else v
    return a
def facts(base, rel):
    """info.json / keyboard.json / config.h of a keyboard folder and the folders above it"""
    info, h, p = {}, {}, base
    for part in [''] + rel.split('/'):
        p = os.path.join(p, part) if part else p
        if not part: continue
        merge(info, jload(os.path.join(p, 'info.json'))); merge(info, jload(os.path.join(p, 'keyboard.json')))
        try: c = open(os.path.join(p, 'config.h'), encoding='utf-8', errors='replace').read()
        except OSError: c = ''
        h.update(re.findall(r'^[ \t]*#[ \t]*define[ \t]+(VENDOR_ID|PRODUCT_ID)[ \t]+(0x[0-9A-Fa-f]+|\d+)', c, re.M))
    u = info.get('usb') if isinstance(info.get('usb'), dict) else {}
    v, q = num(u.get('vid')), num(u.get('pid'))
    return (v if v is not None else num(h.get('VENDOR_ID'))), (q if q is not None else num(h.get('PRODUCT_ID'))), info

LIMIT_FILES, LIMIT_BYTES = 200000, 3 << 30
def unpack(src, to):
    with zipfile.ZipFile(src) as z:
        l = z.infolist()
        if len(l) > LIMIT_FILES or sum(i.file_size for i in l) > LIMIT_BYTES: raise Fail('The zip file is too large.')
        for i in l:
            if (i.external_attr >> 16) & 0o170000 == 0o120000: continue      # links are not followed
            z.extract(i, to)
NAME = re.compile(r'^[A-Za-z0-9_][A-Za-z0-9_-]*$')
def find(top, want):
    """keyboard folders whose USB IDs are the wanted ones -> (folder that stands for keyboards/, path below it, info)"""
    hit, seen = [], set(); n = 0; whole = None; a = os.path.abspath(top).split(os.sep)
    if 'keyboards' in a:      # a folder inside a whole qmk_firmware: the folders above it belong to the keyboard too
        k = os.sep.join(a[:len(a) - a[::-1].index('keyboards')])
        if k != os.path.abspath(top) and os.path.isdir(os.path.join(os.path.dirname(k), 'quantum')): whole = k
    for d, sub, files in os.walk(top):
        sub[:] = sorted(x for x in sub if not os.path.islink(os.path.join(d, x)) and x not in ('keymaps', '.git', '.build', 'lib', 'node_modules')); n += 1
        if n > LIMIT_FILES: raise Fail('The folder is too large. Choose the keyboard\'s own folder.')
        if not {'keyboard.json', 'info.json', 'rules.mk', 'config.h'} & set(files): continue
        parts = os.path.relpath(d, top).replace(os.sep, '/').split('/')
        if whole: base, rel = whole, os.path.relpath(os.path.abspath(d), whole).replace(os.sep, '/')
        elif parts == ['.']: base, rel = os.path.dirname(os.path.abspath(top)), os.path.basename(os.path.abspath(top))
        elif 'keyboards' in parts: i = len(parts) - 1 - parts[::-1].index('keyboards'); base, rel = os.path.join(top, *parts[:i + 1]), '/'.join(parts[i + 1:])
        elif os.path.exists(os.path.join(top, 'keymaps')) or {'keyboard.json', 'info.json', 'rules.mk', 'config.h'} & set(os.listdir(top)): base, rel = os.path.dirname(os.path.abspath(top)), '/'.join([os.path.basename(os.path.abspath(top))] + parts)
        else: base, rel = top, '/'.join(parts)
        if not rel: continue
        v, p, info = facts(base, rel)
        if v is None or p is None: continue
        seen.add('%04X:%04X' % (v, p))
        if (v, p) == want: hit.append((base, rel, info, 'keyboard.json' in files or 'rules.mk' in files))
    return hit, seen

def safe(rel): return '/'.join((re.sub(r'[^a-z0-9_]', '_', x.lower()) or 'x') if not NAME.match(x) else x.lower() for x in rel.split('/'))

# ---- vial.json ----
def from_via(d):
    rows = []
    for row in d['layouts']['keymap']:
        if not isinstance(row, list): continue
        o = []
        for it in row:
            if isinstance(it, str):
                p = it.split('\n')
                if len(p) > 9 and re.match(r'^[eE]\d+\s*$', p[9]): p[9] = ''      # encoder marks are written differently in Vial
                it = '\n'.join(p).rstrip('\n')
            o.append(it)
        rows.append(o)
    t = json.dumps([d.get('menus', ''), d.get('lighting', '')]); light = 'none'
    if 'qmk_rgblight' in t and 'qmk_backlight' in t: light = 'qmk_backlight_rgblight'
    elif 'qmk_rgblight' in t: light = 'qmk_rgblight'
    elif 'qmk_backlight' in t: light = 'qmk_backlight'
    v = {'name': d.get('name', ''), 'vendorId': d.get('vendorId'), 'productId': d.get('productId'), 'lighting': light, 'matrix': d['matrix'], 'layouts': {'keymap': rows}}
    if d['layouts'].get('labels'): v['layouts']['labels'] = d['layouts']['labels']
    if d.get('customKeycodes'): v['customKeycodes'] = d['customKeycodes']
    return v
def matrix_of(info):
    s = info.get('matrix_size') or {}
    if num(s.get('rows')) and num(s.get('cols')): return num(s['rows']), num(s['cols'])
    m = info.get('matrix_pins') or {}; r, c = m.get('rows'), m.get('cols')
    if isinstance(r, list) and isinstance(c, list): return len(r) * (2 if (info.get('split') or {}).get('enabled') else 1), len(c)
    return None
def from_info(info, want):
    """no VIA definition: the key positions QMK itself has"""
    ls = {k: v['layout'] for k, v in (info.get('layouts') or {}).items() if isinstance(v, dict) and isinstance(v.get('layout'), list) and v['layout'] and all(isinstance(q, dict) and isinstance(q.get('matrix'), list) and len(q['matrix']) == 2 for q in v['layout'])}
    if not ls: return None
    keys = ls.get('LAYOUT_all') or max(ls.values(), key=len)
    m = matrix_of(info) or (max(q['matrix'][0] for q in keys) + 1, max(q['matrix'][1] for q in keys) + 1)
    rows, cy = [], 0.0
    for y in sorted({float(q.get('y', 0)) for q in keys}):
        row, cx, first = [], 0.0, True
        for q in sorted((q for q in keys if float(q.get('y', 0)) == y), key=lambda q: float(q.get('x', 0))):
            x, w, h = float(q.get('x', 0)), float(q.get('w', 1)), float(q.get('h', 1)); a = {}
            if first and abs(y - cy) > 1e-6: a['y'] = round(y - cy, 4)
            if abs(x - cx) > 1e-6: a['x'] = round(x - cx, 4)
            if w != 1: a['w'] = w
            if h != 1: a['h'] = h
            if a: row.append(a)
            row.append('%d,%d' % tuple(q['matrix'])); cx = x + w; first = False
        rows.append(row); cy = y + 1
    return {'name': str(info.get('keyboard_name') or ''), 'vendorId': '0x%04X' % want[0], 'productId': '0x%04X' % want[1], 'lighting': 'none', 'matrix': {'rows': m[0], 'cols': m[1]}, 'layouts': {'keymap': rows}}
def unlock(v):
    """two keys to hold for unlocking: top left, and the right end of the third line (usually Esc + Enter)"""
    ks, y, R, C = [], 0.0, num(v['matrix']['rows']), num(v['matrix']['cols'])
    for row in v['layouts']['keymap']:
        x = 0.0; w = 1.0
        for it in row:
            if isinstance(it, dict): x = float(it.get('rx', x)) + float(it.get('x', 0)); y = float(it.get('ry', y)) + float(it.get('y', 0)); w = float(it.get('w', 1)); continue
            p = it.split('\n'); m = re.match(r'^(\d+),(\d+)$', p[0].strip()); opt = p[3].strip() if len(p) > 3 else ''
            if m and (not opt or opt.endswith(',0')) and int(m[1]) < R and int(m[2]) < C: ks.append((round(y), x, (int(m[1]), int(m[2]))))
            x += w; w = 1.0
        y += 1
    if len({k[2] for k in ks}) < 2: raise Fail('The key positions could not be read from the definition.')
    ys = sorted({k[0] for k in ks}); a = min(k for k in ks if k[0] == ys[0]); b = max(k for k in ks if k[0] == ys[min(2, len(ys) - 1)])
    if a[2] == b[2]: b = max(k for k in ks if k[2] != a[2])
    return a[2], b[2]

def fit(v, real):
    """Vial reads the keymap by this size, so it must be the firmware's own. Returns True if it was changed."""
    have = (num(v['matrix']['rows']), num(v['matrix']['cols']))
    if not real or real == have: return False
    if real[0] < have[0] or real[1] < have[1]: raise Fail('The definition (%dx%d) does not fit the source (%dx%d).' % (have + real))
    v['matrix'] = {'rows': real[0], 'cols': real[1]}; return True
def built_for(job, want):
    """the USB IDs the compiler really used; not being able to tell is a failure"""
    known = False
    for f in glob.glob(os.path.join(job, 'tree' if MAC else 'up', '.build', 'obj_*', 'src', 'info_config.h')):
        if os.path.islink(f): continue
        t = open(f, errors='replace').read(200000); m = [re.search(r'define[ \t]+%s[ \t]+(0x[0-9A-Fa-f]+|\d+)' % x, t) for x in ('VENDOR_ID', 'PRODUCT_ID')]
        if not all(m): continue
        known = True
        if (num(m[0][1]), num(m[1][1])) != want: raise Fail('The source built for %04X:%04X, not for this keyboard.' % (num(m[0][1]), num(m[1][1])))
    if not known: raise Fail('The USB IDs of the built firmware could not be checked, so it was not kept.')
def built_matrix(job):
    """the size the compiler really used"""
    for f in glob.glob(os.path.join(job, 'tree' if MAC else 'up', '.build', 'obj_*', 'src', 'info_config.h')):
        if os.path.islink(f): continue
        t = open(f, errors='replace').read(200000); m = [re.search(r'define[ \t]+MATRIX_%s[ \t]+(\d+)' % x, t) for x in ('ROWS', 'COLS')]
        if all(m): return int(m[0][1]), int(m[1][1])
    return None

# dfu-suffix (dfu-util) is the one tool the compilers package lacks; QMK only appends the 16-byte suffix with it
SUFFIX = '''#!/usr/bin/env python3
import sys, struct, zlib
a = sys.argv[1:]; o = {'-v': 0xffff, '-p': 0xffff, '-d': 0xffff}; f = None; i = 0
while i < len(a):
    if a[i] in o: o[a[i]] = int(a[i + 1], 16); i += 2
    elif a[i] == '-a': f = a[i + 1]; i += 2
    else: i += 1
b = open(f, 'rb').read() + struct.pack('<HHHH3sB', o['-d'], o['-p'], o['-v'], 0x0100, b'UFD', 16)
open(f, 'wb').write(b + struct.pack('<I', zlib.crc32(b) ^ 0xffffffff))
'''
# Linux: a network namespace does not cover AF_VSOCK, which under WSL reaches Windows. Only ordinary socket families are
# allowed, io_uring (which can open sockets by itself) and other system-call tables are not.
GUARD = '''import ctypes, struct, sys, os, platform
A, SOCK = {'x86_64': (0xC000003E, 41), 'aarch64': (0xC00000B7, 198)}[platform.machine()]
E, K, OK = 0x00050001, 0x80000000, 0x7fff0000
F = [(0x20,0,0,4), (0x15,1,0,A), (6,0,0,K), (0x20,0,0,0), (0x35,0,1,0x40000000), (6,0,0,K), (0x15,6,0,425), (0x15,0,4,SOCK), (0x20,0,0,16),
     (0x15,2,0,1), (0x15,1,0,2), (0x15,0,1,10), (6,0,0,OK), (6,0,0,E)]
# 6: io_uring_setup -> 13, 7: not socket -> 12, 9..11: unix, inet, inet6 -> 12, anything else -> 13
b = b''.join(struct.pack('<HBBI', *f) for f in F); buf = ctypes.create_string_buffer(b, len(b))
class P(ctypes.Structure): _fields_ = [('n', ctypes.c_ushort), ('f', ctypes.c_void_p)]
c = ctypes.CDLL(None, use_errno=True); pr = P(len(F), ctypes.cast(buf, ctypes.c_void_p))
if c.prctl(38, 1, 0, 0, 0) or c.prctl(22, 2, ctypes.byref(pr), 0, 0): sys.exit('could not close the build off')
os.execv(sys.argv[1], sys.argv[1:])
'''
# ---- the build itself, shut in ----
INNER = r'''set -e
R=$1 J=$2 T=$3; export HOME=$J/home
mount -t overlay overlay -o "lowerdir=$R/vial-qmk,upperdir=$J/up,workdir=$J/work" "$J/tree"
K=${T%%[/:]*}; mkdir -p "$J/tree/keyboards/$K"; mount --bind "$J/kb/$K" "$J/tree/keyboards/$K"
B=$J/box; mkdir -p $B; mount -t tmpfs tmpfs $B; mkdir -p $B/{b,t,p,usr,etc,dev,proc,tmp,home}
mount --rbind "$J/tree" $B/b; for d in tools:t py:p; do mount --bind "$R/${d%:*}" $B/${d#*:}; mount -o remount,bind,ro $B/${d#*:}; done
mount --rbind /usr $B/usr; mount -o remount,bind,ro $B/usr
for l in bin sbin lib lib64; do [ -L /$l ] && cp -P /$l $B/$l || { [ -d /$l ] && mkdir $B/$l && mount --rbind /$l $B/$l; } || true; done
for f in null zero urandom random; do : > $B/dev/$f; mount --bind /dev/$f $B/dev/$f; done; ln -s /proc/self/fd $B/dev/fd
mount -t proc proc $B/proc; mount -t tmpfs tmpfs $B/tmp
cp /etc/ld.so.cache $B/etc/ 2>/dev/null || true; [ -d /etc/alternatives ] && cp -dR /etc/alternatives $B/etc/ || true
mkdir $B/old; cd $B; pivot_root . old; cd /; umount -l /old; rmdir /old
cd /b; exec /usr/bin/setpriv --no-new-privs --bounding-set=-all --inh-caps=-all env -i PATH=$(ls -d /t/qmk_toolchains*/bin):/t/bin:/p/bin:/usr/bin:/bin HOME=/home LANG=C.UTF-8 PYTHONPATH=/p QMK_HOME=/b SKIP_GIT=yes SKIP_VERSION=yes /usr/bin/python3 -I -c "$4" /t/deb/usr/bin/make "$T" -j"$(nproc)"
'''
PROFILE = '''(version 1)(allow default)(deny network*)(deny file-write*)(allow file-write* (subpath "%(j)s") (subpath "/private/tmp/mkeys-none") (literal "/dev/null") (literal "/dev/zero") (literal "/dev/tty") (regex #"^/dev/fd/"))
(deny file-read*)(allow file-read-metadata)(allow file-read* (literal "/") (subpath "/usr") (subpath "/bin") (subpath "/sbin") (subpath "/System") (subpath "/Library/Developer") (subpath "/Library/Apple") (subpath "/private/var/db") (subpath "/private/var/select") (subpath "/private/etc") (subpath "/dev") (subpath "%(x)s") (subpath "%(j)s") (subpath "%(r)s"))(deny mach-lookup)(deny appleevent-send)(deny signal (target others))(deny process-info* (target others))'''
def make(job, target):
    if MAC:
        tree = os.path.join(job, 'tree'); r = os.path.realpath(ROOT); j = os.path.realpath(job); tc = glob.glob(os.path.join(r, 'tools', 'qmk_toolchains*', 'bin'))[0]
        tmp = os.path.join(j, 'tmp'); os.makedirs(tmp, exist_ok=True); dev = run(['xcode-select', '-p']).strip()
        real = subprocess.run(['xcrun', '-f', 'make'], stdout=subprocess.PIPE, text=True).stdout.strip() or '/usr/bin/make'
        env = {'PATH': ':'.join([tc, os.path.join(r, 'tools', 'bin'), os.path.join(r, 'py', 'bin'), os.path.dirname(real), '/usr/bin', '/bin', '/usr/sbin', '/sbin']), 'HOME': os.path.join(j, 'home'), 'TMPDIR': tmp, 'LANG': 'en_US.UTF-8', 'DEVELOPER_DIR': dev, 'QMK_HOME': os.path.join(j, 'tree'), 'PYTHONPATH': os.path.join(r, 'py'), 'SKIP_GIT': 'yes', 'SKIP_VERSION': 'yes'}
        cmd = ['/usr/bin/sandbox-exec', '-p', PROFILE % {'j': j, 'r': r, 'x': os.path.realpath(dev[:-len('/Contents/Developer')] if dev.endswith('/Contents/Developer') else dev)}, real, target, '-j%d' % (os.cpu_count() or 2)]
    else:
        tree = os.path.join(job, 'up'); env = {'PATH': '/usr/sbin:/usr/bin:/sbin:/bin'}
        cmd = ['unshare', '--user', '--map-root-user', '--mount', '--net', '--ipc', '--uts', '--pid', '--fork', '--kill-child', '--propagation', 'private', 'bash', '-c', INNER, 'mk', ROOT, job, target, GUARD]
    log = b''; p = subprocess.Popen(cmd, cwd=os.path.join(job, 'tree') if MAC else '/', env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True); CHILD.append(p.pid)
    signal.signal(signal.SIGALRM, lambda *a: os.killpg(p.pid, signal.SIGKILL)); signal.alarm(1800)
    try:
        for line in p.stdout: log = (log + line)[-400000:]
        p.wait()
    finally:
        signal.alarm(0); CHILD.clear()
        try: os.killpg(p.pid, signal.SIGKILL)      # anything the source left running
        except OSError: pass
    fs = [f for e in ('uf2', 'bin', 'hex') for f in glob.glob(os.path.join(tree, '*.' + e)) if os.path.isfile(f) and not os.path.islink(f) and os.path.getsize(f) < 32 << 20]
    return p.returncode == 0 and fs, re.sub(r'\x1b\[[0-9;]*[mK]', '', log.decode('utf-8', 'replace'))
def canbox():
    """is the closed-off build possible here?"""
    if MAC: return os.path.exists('/usr/bin/sandbox-exec')
    return subprocess.run(['unshare', '--user', '--map-root-user', '--mount', '--net', '--pid', '--fork', 'true'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0

def build(idh, src, out, defn):
    if not re.match(r'^[0-9a-fA-F]{8}$', idh): raise Fail('bad id')
    lock(fcntl.LOCK_SH)
    if not ready(): raise Fail('The build tools are not set up.')
    if not canbox(): raise Fail('This system cannot run the build closed off from your files, so it was not started.')
    for d in glob.glob(os.path.join(ROOT, 'job-*')):      # left by a crash
        if time.time() - os.path.getmtime(d) > 7200: subprocess.run(['chmod', '-R', 'u+rwX', d], stderr=subprocess.DEVNULL); shutil.rmtree(d, ignore_errors=True)
    want = (int(idh[:4], 16), int(idh[4:], 16)); job = tempfile.mkdtemp(prefix='job-', dir=ROOT); JOBS.append(job); logs = ''
    try:
        step('Reading the source'); top = src; f = os.path.join(TOOLS, 'bin', 'dfu-suffix'); os.makedirs(os.path.dirname(f), exist_ok=True)
        if not os.path.exists(f) or open(f).read() != SUFFIX:
            with open(f + '.%d' % os.getpid(), 'w') as o: o.write(SUFFIX)
            os.chmod(o.name, 0o700); os.replace(o.name, f)
        if os.path.isfile(src):
            if not zipfile.is_zipfile(src): raise Fail('Choose a folder or a .zip file.')
            top = os.path.join(job, 'src'); unpack(src, top)
            inner = os.listdir(top)
            if len(inner) == 1 and os.path.isdir(os.path.join(top, inner[0])): top = os.path.join(top, inner[0])
        elif not os.path.isdir(src): raise Fail('The source was not found.')
        hit, seen = find(top, want)
        if not hit:
            if seen: raise Fail('No keyboard with %04X:%04X in this source. It has: %s%s' % (want + (', '.join(sorted(seen)[:6]), ' …' if len(seen) > 6 else '')))
            raise Fail('No QMK keyboard in this source (no keyboard.json, info.json or config.h with USB IDs).')
        hit = [h for h in hit if h[3]] or hit; hit = [h for h in hit if not any(o[1].startswith(h[1] + '/') for o in hit)]
        if len(hit) > 1: raise Fail('%d keyboards in this source have these IDs. Choose the folder of yours:  %s%s' % (len(hit), ',  '.join(h[1] for h in hit[:6]), ' …' if len(hit) > 6 else ''))
        base, rel, info, _ = hit[0]
        print('keyboard folder: ' + rel, flush=True)
        to = safe(rel)
        for x in ('up', 'work', 'tree', 'home', 'kb'): os.makedirs(os.path.join(job, x), exist_ok=True)
        if MAC:
            step('Copying the tree'); shutil.rmtree(os.path.join(job, 'tree')); run(['cp', '-Rc', TREE, os.path.join(job, 'tree')]); kbs = os.path.join(job, 'tree', 'keyboards')
            shutil.rmtree(os.path.join(kbs, to.split('/')[0]), ignore_errors=True)
        else: kbs = os.path.join(job, 'kb')      # mounted over the tree's own folder of that name
        # old names of other keyboards would send the build to one of those
        al = os.path.join(job, 'tree' if MAC else 'up', 'data', 'mappings'); os.makedirs(al, exist_ok=True); open(os.path.join(al, 'keyboard_aliases.hjson'), 'w').write('{}\n')
        # the folders above the keyboard's are used by it as well (info.json, rules.mk, keymaps)
        def skip(d, names): return [n for n in names if os.path.islink(os.path.join(d, n)) or n in ('.git', '.build')]
        p_from, p_to = base, kbs
        for a, b in zip(rel.split('/'), to.split('/')):
            p_from, p_to = os.path.join(p_from, a), os.path.join(p_to, b); os.makedirs(p_to, exist_ok=True); last = p_to.count(os.sep) - kbs.count(os.sep) == to.count('/') + 1
            for n in os.listdir(p_from):
                f = os.path.join(p_from, n)
                if n in skip(p_from, [n]): continue
                if os.path.isfile(f): shutil.copy(f, os.path.join(p_to, n))
                elif last or n in ('keymaps', 'lib', 'common', 'shared', 'ld', 'boards', 'halconf'): shutil.copytree(f, os.path.join(p_to, n), ignore=skip, dirs_exist_ok=True)
        # keymap to start from
        km, d = None, p_to
        while len(d) > len(kbs):
            for k in ('default', 'via', 'vial'):
                if os.path.isdir(os.path.join(d, 'keymaps', k)) and (not km): km = os.path.join(d, 'keymaps', k)
            if km: break
            d = os.path.dirname(d)
        if not km: raise Fail('The source has no default keymap (keymaps/default).')
        own = os.path.join(os.path.dirname(km), 'vial', 'vial.json')
        if defn: v = jload(defn); v = from_via(v) if isinstance(v.get('layouts'), dict) and isinstance(v['layouts'].get('keymap'), list) and isinstance(v.get('matrix'), dict) else None; how = 'VIA definition'
        elif os.path.exists(own): v = jload(own); how = 'vial.json in the source'
        else: v = from_info(info, want); how = 'key positions in the source'
        if not v: raise Fail('The key positions are not known. Choose the VIA definition (.json) of this keyboard.')
        if defn and (num(v['vendorId']), num(v['productId'])) != want: raise Fail('The VIA definition is for another keyboard.')
        if not num((v.get('matrix') or {}).get('rows')) or not num(v['matrix'].get('cols')): raise Fail('The definition has no matrix size.')
        real = matrix_of(info)
        fit(v, real)
        print('layout from: ' + how, flush=True); (r1, c1), (r2, c2) = unlock(v); uid = ', '.join('0x%02X' % x for x in secrets.token_bytes(8))
        dst = os.path.join(os.path.dirname(km), 'mkeys_vial'); clean = os.path.join(job, 'km'); shutil.copytree(km, clean)
        ok = None
        for i, (extra, layers) in enumerate((('', 0), (SLIM, 0), (SLIM, 3), (SLIM, 2))):
            shutil.rmtree(dst, ignore_errors=True); shutil.copytree(clean, dst); json.dump(v, open(os.path.join(dst, 'vial.json'), 'w'), indent=1)
            cfg = os.path.join(dst, 'config.h'); old = open(cfg, errors='replace').read() if os.path.exists(cfg) else '#pragma once\n'
            old = re.sub(r'^[ \t]*#[ \t]*define[ \t]+VIAL_(KEYBOARD_UID|UNLOCK_COMBO_ROWS|UNLOCK_COMBO_COLS)\b.*$', '', old, flags=re.M)
            open(cfg, 'w').write(old + '\n#define VIAL_KEYBOARD_UID {%s}\n#define VIAL_UNLOCK_COMBO_ROWS { %d, %d }\n#define VIAL_UNLOCK_COMBO_COLS { %d, %d }\n' % (uid, r1, r2, c1, c2) + ('#undef DYNAMIC_KEYMAP_LAYER_COUNT\n#define DYNAMIC_KEYMAP_LAYER_COUNT %d\n' % layers if layers else ''))
            kj = os.path.join(dst, 'keymap.json')
            if os.path.exists(kj) and not os.path.exists(os.path.join(dst, 'keymap.c')):
                j = jload(kj); j['keymap'] = 'mkeys_vial'; f = j.setdefault('config', {}).setdefault('features', {}); f['via'] = f['vial'] = True; json.dump(j, open(kj, 'w'), indent=1)
            rules = os.path.join(dst, 'rules.mk'); old = open(rules, errors='replace').read() if os.path.exists(rules) else ''
            open(rules, 'w').write(old + '\nVIA_ENABLE = yes\nVIAL_ENABLE = yes\n' + extra)
            step('Building' + (', smaller (%d)' % i if i else '')); ok, log = make(job, to + ':mkeys_vial'); logs += '=== %s %s %s\n%s\n' % (to, 'slim' if extra else 'full', layers or '', log[-200000:])
            if ok: built_for(job, want)
            if ok and fit(v, built_matrix(job)):
                print('matrix size corrected from the build', flush=True); json.dump(v, open(os.path.join(dst, 'vial.json'), 'w'), indent=1)
                for f in ok: os.remove(f)
                ok, log = make(job, to + ':mkeys_vial'); logs += log[-200000:]
                if ok: built_for(job, want)
            if ok or not re.search(r'too large|region .* overflowed|will not fit|more EEPROM than is available', log): break
        os.makedirs(out, exist_ok=True); open(os.path.join(out, 'build-log.txt'), 'w', encoding='utf-8').write(logs)
        if not ok:
            e = [l.strip() for l in logs.splitlines() if re.search(r'\berror:|too large|overflowed|\*\*\* |☒', l)]
            raise Fail('The build failed: ' + (re.sub(r'^/b/', '', e[0])[:200] if e else 'see build-log.txt'))
        name = '%04x%04x_vial%s' % (want + (os.path.splitext(ok[0])[1],)); shutil.copyfile(ok[0], os.path.join(out, name))
        note = {'keyboard': rel, 'layout': how, 'unlock': [[r1, c1], [r2, c2]], 'reduced': bool(extra), 'layers': layers or None, 'sha256': hashlib.sha256(open(os.path.join(out, name), 'rb').read()).hexdigest()}
        json.dump(note, open(os.path.join(out, 'build-info.json'), 'w'), indent=1)
        print('@info ' + json.dumps(note), flush=True); print('@done ' + name, flush=True)
    finally:
        if not MAC: subprocess.run(['chmod', '-R', 'u+rwX', job], stderr=subprocess.DEVNULL)
        (os.environ.get("MKEYS_KEEP") or shutil.rmtree(job, ignore_errors=True))

def main(a):
    if '--watch' in a: a.remove('--watch'); watch()
    try:
        if a[:1] == ['check']: print('@check ' + json.dumps({'ready': ready(), 'missing': missing(), 'box': canbox()}), flush=True)
        elif a[:1] == ['setup']: setup(); print('@done setup', flush=True)
        elif a[:1] == ['build'] and len(a) in (4, 5): build(a[1], a[2], a[3], a[4] if len(a) == 5 else None)
        else: raise Fail('usage')
        return 0
    except Fail as e: print('@fail ' + str(e).replace('\n', ' '), flush=True)
    except Exception as e: print('@fail %s: %s' % (type(e).__name__, str(e).replace('\n', ' ')[:300]), flush=True)
    return 1
if __name__ == '__main__':
    os.umask(0o077); r = main(sys.argv[1:]); sys.stdout.flush(); os._exit(r)
