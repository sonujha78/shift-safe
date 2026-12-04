# Rolling replace v1 -> v2 under load (2026-12-04T04:45:58Z)
## expected: 0 failed requests, p95 < 300ms during the whole 60s run; both replicas on ssf-app:v2 at the end; a row created through the proxy has full_name, first_name, last_name filled
## actual
-- roll started at 04:46:08
roll: ssf-app1 -> ssf-app:v2 (app2 stays on ssf-app:v1)
 Container ssf-app1 Recreate 
 Container ssf-app1 Recreated 
 Container ssf-app1 Started 
 Container ssf-app1 Healthy 
roll: ssf-app2 -> ssf-app:v2
 Container ssf-app2 Recreate 
 Container ssf-app2 Recreated 
 Container ssf-app2 Started 
 Container ssf-app2 Healthy 
-- roll finished at 04:46:23
    ✓ 'p(95)<300' p(95)=11.85ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 13877
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=8.82ms   min=1.29ms   med=5.27ms   max=1.08s p(90)=9.77ms   p(95)=11.85ms 
    http_req_failed................: 0.00%  0 out of 13877
    http_reqs......................: 13877  230.876861/s
    iterations.....................: 10696  177.953369/s
default ✓ [ 100% ] 20 VUs  1m0s
ssf-app2  ssf-app:v2  Up 40 seconds (healthy)
ssf-app1  ssf-app:v2  Up 50 seconds (healthy)
{"status":"ok","version":"v2"}
2006029|Rolled Out|Rolled|Out

## notes
- Roll took about 15s. Zero failed requests; p95 11.85 ms.
- Max latency was 1.08s for a single request. It did not move p95. Cause not investigated.
