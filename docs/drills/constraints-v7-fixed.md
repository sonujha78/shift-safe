# V7 retry with -postgresql.transactional.lock=false (2026-12-04T05:51:52Z)
## expected (written before the run): V7 succeeds, blocker log is empty, idx_customers_lower_email has indisvalid=t, k6 45s has 0 failed requests and p95 < 300 ms
## actual
DROP INDEX
dropped leftover INVALID index
-- V7 [05:51:57]
Migrating schema "public" to version "7 - concurrent email index" [non-transactional]
Successfully applied 1 migration to schema "public", now at version v7 (execution time 00:03.605s)
customers_pkey indisvalid=true indisready=true
idx_customers_lower_email indisvalid=true indisready=true
-- k6
    ✓ 'p(95)<300' p(95)=10.78ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 10832
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=4.92ms  min=1.25ms   med=4.17ms   max=44.09ms  p(90)=8.47ms   p(95)=10.78ms 
    http_req_failed................: 0.00%  0 out of 10832
    http_reqs......................: 10832  240.131181/s
default ✓ [ 100% ] 20 VUs  45s
-- blocker log lines: 0
| Versioned | 4       | add name checks not valid | SQL  | 2026-12-04 05:44:57 | Success | No       |
| Versioned | 5       | validate name checks      | SQL  | 2026-12-04 05:45:07 | Success | No       |
| Versioned | 6       | set name not null         | SQL  | 2026-12-04 05:45:14 | Success | No       |
| Versioned | 7       | concurrent email index    | SQL  | 2026-12-04 05:52:02 | Success | No       |
+-----------+---------+---------------------------+------+---------------------+---------+----------+

Successfully validated 7 migrations (execution time 00:00.025s)
