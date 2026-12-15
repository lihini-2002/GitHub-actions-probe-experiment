import json, sys, re, base64, os, io, zipfile
outdir = sys.argv[2]; run = sys.argv[3] if len(sys.argv) > 3 else 'run'
os.makedirs(outdir, exist_ok=True)
found = {}  # key -> json string

def brace_objects(text, anchor='{"schemaVersion"'):
    """Yield balanced-brace JSON substrings starting at each anchor (handles log-embedded JSON)."""
    i = 0
    while True:
        idx = text.find(anchor, i)
        if idx < 0: break
        depth = 0; j = idx; instr = False; esc = False
        while j < len(text):
            c = text[j]
            if esc: esc = False
            elif c == '\\': esc = True
            elif c == '"': instr = not instr
            elif not instr:
                if c == '{': depth += 1
                elif c == '}':
                    depth -= 1
                    if depth == 0:
                        yield text[idx:j+1]; break
            j += 1
        i = idx + 1

def consider(js):
    try: obj = json.loads(js)
    except Exception: return
    if isinstance(obj, dict) and 'schemaVersion' in obj and 'properties' in obj:
        pkg = (obj.get('package') or {}).get('name', '')
        phase = obj.get('phase', 'unknown'); rid = obj.get('runId', '')[:8]
        found[f'{phase}-{rid}'] = js

def scan_text(s):
    for js in brace_objects(s):
        consider(js)

def handle_bytes(b):
    if b[:2] == b'PK':
        try:
            z = zipfile.ZipFile(io.BytesIO(b))
            for n in z.namelist():
                try: handle_bytes(z.read(n))
                except Exception: pass
            return
        except Exception: pass
    try: text = b.decode('utf-8', 'replace')
    except Exception: return
    scan_text(text)
    # also try base64-encoded blobs inside any JSON string fields
    try:
        obj = json.loads(text)
        def walk(o):
            if isinstance(o, str):
                if len(o) > 200:
                    try: scan_text(base64.b64decode(o).decode('utf-8', 'replace'))
                    except Exception: pass
            elif isinstance(o, dict):
                for v in o.values(): walk(v)
            elif isinstance(o, list):
                for v in o: walk(v)
        walk(obj)
    except Exception: pass

handle_bytes(open(sys.argv[1], 'rb').read())
for key, js in found.items():
    safe = re.sub(r'[^A-Za-z0-9._-]+', '-', key)
    open(os.path.join(outdir, f'install-{run}-{safe}.json'), 'w').write(js)
print(f'extracted {len(found)} traces: {sorted(found)}')
sys.exit(0 if found else 1)
