import json, sys, re, base64, os, io, zipfile
outdir = sys.argv[2]; run = sys.argv[3] if len(sys.argv) > 3 else 'run'
os.makedirs(outdir, exist_ok=True)
found = {}  # key -> json string
pat = re.compile(r'===PROBE_TRACE_BEGIN:(\w+)===\s*(\{.*?\})\s*===PROBE_TRACE_END:\1===', re.S)

def is_trace(obj):
    return isinstance(obj, dict) and 'schemaVersion' in obj and 'properties' in obj

def save(js, key):
    found[key] = js

def scan_text(s, tag):
    # (a) delimiter-wrapped stdout traces
    for m in pat.finditer(s):
        phase = m.group(1)
        try:
            json.loads(m.group(2)); save(m.group(2), f'stdout-{phase}')
        except Exception: pass
    # (b) whole string is a raw probe report (file-write capture)
    st = s.strip()
    if st.startswith('{') and 'schemaVersion' in st and 'properties' in st:
        try:
            obj = json.loads(st)
            if is_trace(obj): save(st, f'{tag}-{obj.get("phase","file")}')
        except Exception: pass

def handle_bytes(b, tag):
    # zip?
    if b[:2] == b'PK':
        try:
            z = zipfile.ZipFile(io.BytesIO(b))
            for n in z.namelist():
                try: handle_bytes(z.read(n), f'{tag}:{os.path.basename(n)}')
                except Exception: pass
            return
        except Exception: pass
    try: text = b.decode('utf-8', 'replace')
    except Exception: return
    scan_text(text, tag)
    # JSON walk: strings may hold traces or base64 blobs
    try:
        obj = json.loads(text)
        def walk(o):
            if isinstance(o, str):
                scan_text(o, tag)
                try: scan_text(base64.b64decode(o).decode('utf-8','replace'), tag+'-b64')
                except Exception: pass
            elif isinstance(o, dict):
                if is_trace(o): save(json.dumps(o), f'{tag}-{o.get("phase","obj")}')
                for v in o.values(): walk(v)
            elif isinstance(o, list):
                for v in o: walk(v)
        walk(obj)
    except Exception: pass

handle_bytes(open(sys.argv[1], 'rb').read(), os.path.basename(sys.argv[1]))
for key, js in found.items():
    safe = re.sub(r'[^A-Za-z0-9._-]+', '-', key)
    open(os.path.join(outdir, f'install-{run}-{safe}.json'), 'w').write(js)
print(f'extracted {len(found)} traces: {sorted(found)}')
sys.exit(0 if found else 1)
