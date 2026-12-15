import json, sys, re, base64, os
raw = open(sys.argv[1], 'rb').read()
outdir = sys.argv[2]; run = sys.argv[3] if len(sys.argv) > 3 else 'run'
pat = re.compile(r'===PROBE_TRACE_BEGIN:(\w+)===\s*(\{.*?\})\s*===PROBE_TRACE_END:\1===', re.S)
found = {}
def scan(s):
    for m in pat.finditer(s):
        phase, js = m.group(1), m.group(2)
        try:
            json.loads(js); found[phase] = js
        except Exception:
            pass
text = raw.decode('utf-8', 'replace')
scan(text)
# also walk JSON string fields and try base64 decode (OpenSSF may encode stdout)
try:
    obj = json.loads(text)
    def walk(o):
        if isinstance(o, str):
            scan(o)
            try: scan(base64.b64decode(o).decode('utf-8', 'replace'))
            except Exception: pass
        elif isinstance(o, dict):
            for v in o.values(): walk(v)
        elif isinstance(o, list):
            for v in o: walk(v)
    walk(obj)
except Exception:
    pass
os.makedirs(outdir, exist_ok=True)
for phase, js in found.items():
    open(os.path.join(outdir, f'install-{run}-{phase}.json'), 'w').write(js)
print(f'extracted {len(found)} traces: {sorted(found)}')
sys.exit(0 if found else 1)
