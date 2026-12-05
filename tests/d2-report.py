import bisect, gzip, json, re, sys
from datetime import datetime

phases_file, k6_file, out_file = sys.argv[1], sys.argv[2], sys.argv[3]
phases = []
for line in open(phases_file):
    line = line.strip()
    if line:
        name, t = line.rsplit(" ", 1)
        phases.append((name, float(t)))
starts = [t for _, t in phases]
dur = [[] for _ in phases]
fail = [0] * len(phases)
last_t = starts[0]
frac = re.compile(r"(\.\d{6})\d+")

def ts(s):
    return datetime.fromisoformat(frac.sub(r"\1", s)).timestamp()

with gzip.open(k6_file, "rt") as f:
    for line in f:
        if '"type":"Point"' not in line:
            continue
        is_d = '"metric":"http_req_duration"' in line
        is_f = '"metric":"http_req_failed"' in line
        if not (is_d or is_f):
            continue
        p = json.loads(line)["data"]
        t = ts(p["time"])
        i = bisect.bisect_right(starts, t) - 1
        if i < 0:
            continue
        last_t = max(last_t, t)
        if is_d:
            dur[i].append(p["value"])
        elif p["value"] >= 1:
            fail[i] += 1

rows = []
all_ok = True
for i, (name, st) in enumerate(phases):
    en = starts[i + 1] if i + 1 < len(phases) else max(last_t, st)
    d = sorted(dur[i])
    n = len(d)
    p95 = d[int(0.95 * (n - 1))] if n else float("nan")
    mx = d[-1] if n else float("nan")
    ok = n > 0 and fail[i] == 0 and p95 < 300
    all_ok &= ok
    rows.append(f"{name:<34} {en - st:7.0f}s {n:8d} {fail[i]:7d} {p95:9.2f} {mx:9.0f}  {('PASS' if ok else ('NO DATA' if n == 0 else 'FAIL'))}")
hdr = f"{'phase':<34} {'window':>8} {'reqs':>8} {'failed':>7} {'p95_ms':>9} {'max_ms':>9}  verdict"
out = "\n".join([hdr] + rows + [f"ALL PHASES PASS: {all_ok}"])
print(out)
open(out_file, "w").write(out + "\n")
