# SSF-6 switch drill (2026-12-04T05:27:40Z)
## expected (written before the run)
- G1: 'ssf switch on' is refused (exit 1) while an inconsistent row exists
- k6 180s over the whole sequence: 0 failed requests, p95 < 300 ms
- snapshots s0 (v2), s1 (v3, READ_NEW=false), s2 (v3, READ_NEW=true), s3 (after switch off) are all identical
- probe row: after switch on, GET shows 'Changed Row' (reads new columns); after switch off, 'Probe Row'
## actual
-- G1: guard
consistency check: rows where full_name differs from first_name + ' ' + last_name = 1
REFUSED: consistency check is not 0, reads not switched
ssf switch on exit_code=1
consistency check: rows where full_name differs from first_name + ' ' + last_name = 0
-- main sequence under load
[05:27:46] snapshot s0 on v2
snapshot s0-v2: 500 ids, sha256 3c9962f2bb04db23
[05:27:52] roll to v3, READ_NEW=false
roll: ssf-app1 -> ssf-app:v3 (app2 stays on ssf-app:v2)
roll: ssf-app2 -> ssf-app:v3
health app1: {"status":"ok","version":"v3","read_new":false}
health app2: {"status":"ok","version":"v3","read_new":false}
snapshot s1-v3-read-old: 500 ids, sha256 3c9962f2bb04db23
[05:28:13] switch on
consistency check: rows where full_name differs from first_name + ' ' + last_name = 0
switch: READ_NEW=true (rolling restart, one replica at a time)
roll: ssf-app1 -> ssf-app:v3 (app2 stays on ssf-app:v3)
roll: ssf-app2 -> ssf-app:v3
health app1: {"status":"ok","version":"v3","read_new":true}
health app2: {"status":"ok","version":"v3","read_new":true}
snapshot s2-v3-read-new: 500 ids, sha256 3c9962f2bb04db23
probe GET with READ_NEW=true : {"id":2025495,"full_name":"Changed Row","email":"probe-switch@example.com","created_at":"2026-12-04T05:28:35.601243+00:00"}
[05:28:35] switch off
switch: READ_NEW=false (rolling restart, one replica at a time)
roll: ssf-app1 -> ssf-app:v3 (app2 stays on ssf-app:v3)
roll: ssf-app2 -> ssf-app:v3
health app1: {"status":"ok","version":"v3","read_new":false}
health app2: {"status":"ok","version":"v3","read_new":false}
probe GET with READ_NEW=false: {"id":2025495,"full_name":"Probe Row","email":"probe-switch@example.com","created_at":"2026-12-04T05:28:35.601243+00:00"}
snapshot s3-after-off: 500 ids, sha256 3c9962f2bb04db23
[05:28:57] sequence done, waiting for k6
-- k6
    ✓ 'p(95)<300' p(95)=11.61ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 42118
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=7.97ms   min=1.14ms   med=5.02ms   max=1.08s p(90)=9.49ms   p(95)=11.61ms 
    http_req_failed................: 0.00%  0 out of 42118
    http_reqs......................: 42118  233.849455/s
default ✓ [ 100% ] 20 VUs  3m0s
-- snapshot diffs
IDENTICAL  s0-v2 vs s1-v3-read-old
IDENTICAL  s1-v3-read-old vs s2-v3-read-new
IDENTICAL  s2-v3-read-new vs s3-after-off
-- final check
consistency check: rows where full_name differs from first_name + ' ' + last_name = 0

## notes
- This run is also the evidence for drill D5 (flip READ_NEW back to false: 0 failed requests, identical data). D5 will be re-run in SSF-10.
- max latency was 1.08s again, the same value as in the SSF-4 rolling replace. p95 was not affected. Cause not investigated.
- The snapshots cover 500 ids (1-300, 1000000-1000099, 2000000-2000099), not the whole table. The whole-table proof is the consistency query (0 rows).
- Design: consistency uses IS DISTINCT FROM and treats last_name = '' as a single-word name. ssf switch on refuses unless the check is 0.
