# SSF-7 constraints and index drill (2026-12-04T05:44:45Z)
## expected (written before the run)
- every step succeeds; V4 and V6 are short (my guess: under 1s), V5 and V7 take a few seconds (a guess); V7 finishes inside the 60s statement_timeout
- lock_waiters stays 0 in the sampler for the whole run
- after V4 both checks have convalidated=f, after V5 convalidated=t
- after V7 idx_customers_lower_email has indisvalid=t
- k6 150s: 0 failed requests, p95 < 300 ms
- at the end first_name and last_name are NOT NULL and the helper checks are gone
## actual
consistency check: rows where full_name differs from first_name + ' ' + last_name = 0
rows with NULL first/last before: 0
-- V4 add NOT VALID checks [05:44:56]
Migrating schema "public" to version "4 - add name checks not valid"
Successfully applied 1 migration to schema "public", now at version v4 (execution time 00:00.012s)
wall time incl. docker start: 5.26s
customers_first_name_not_null convalidated=false
customers_last_name_not_null convalidated=false
-- V5 validate checks [05:45:06]
Migrating schema "public" to version "5 - validate name checks"
Successfully applied 1 migration to schema "public", now at version v5 (execution time 00:00.339s)
wall time incl. docker start: 1.95s
customers_first_name_not_null convalidated=true
customers_last_name_not_null convalidated=true
-- V6 set NOT NULL, drop checks [05:45:13]
Migrating schema "public" to version "6 - set name not null"
Successfully applied 1 migration to schema "public", now at version v6 (execution time 00:00.014s)
wall time incl. docker start: 1.56s
-- V7 concurrent index on lower(email) [05:45:20]
Migrating schema "public" to version "7 - concurrent email index" [non-transactional]
ERROR: Migration of schema "public" to version "7 - concurrent email index" [non-transactional] failed! Please restore backups and roll back database and code!
ERROR: Failed to execute script V7__concurrent_email_index.sql
Error Code : 0
Message    : ERROR: canceling statement due to lock timeout
Error Code : 0
Message    : ERROR: canceling statement due to lock timeout
Caused by: org.postgresql.util.PSQLException: ERROR: canceling statement due to lock timeout
wall time incl. docker start: 8.94s
customers_pkey indisvalid=true indisready=true
idx_customers_lower_email indisvalid=false indisready=true
[05:45:29] steps done, waiting for k6
-- k6
    ✓ 'p(95)<300' p(95)=11.4ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 36157
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=5.45ms   min=1.2ms    med=4.72ms   max=40.18ms  p(90)=9.32ms   p(95)=11.4ms 
    http_req_failed................: 0.00%  0 out of 36157
    http_reqs......................: 36157  240.892091/s
default ✓ [ 100% ] 20 VUs  2m30s
-- lock waiters seen in sampler (value: count of samples)
    249 lock_waiters=0
      5 lock_waiters=1
-- peak connections
18
-- final schema
                                       Table "public.customers"
   Column   |           Type           | Collation | Nullable |                Default                
------------+--------------------------+-----------+----------+---------------------------------------
 id         | bigint                   |           | not null | nextval('customers_id_seq'::regclass)
 full_name  | text                     |           | not null | 
 email      | text                     |           | not null | 
 created_at | timestamp with time zone |           | not null | now()
 first_name | text                     |           | not null | 
 last_name  | text                     |           | not null | 
Indexes:
    "customers_pkey" PRIMARY KEY, btree (id)
    "idx_customers_lower_email" btree (lower(email)) INVALID

+-----------+---------+---------------------------+------+---------------------+---------+----------+
| Category  | Version | Description               | Type | Installed On        | State   | Undoable |
+-----------+---------+---------------------------+------+---------------------+---------+----------+
| Versioned | 1       | create customers          | SQL  | 2026-12-03 11:06:33 | Success | No       |
| Versioned | 2       | seed customers            | SQL  | 2026-12-03 11:06:33 | Success | No       |
| Versioned | 3       | add name columns          | SQL  | 2026-12-04 04:40:47 | Success | No       |
| Versioned | 4       | add name checks not valid | SQL  | 2026-12-04 05:44:57 | Success | No       |
| Versioned | 5       | validate name checks      | SQL  | 2026-12-04 05:45:07 | Success | No       |
| Versioned | 6       | set name not null         | SQL  | 2026-12-04 05:45:14 | Success | No       |
| Versioned | 7       | concurrent email index    | SQL  |                     | Pending | No       |
+-----------+---------+---------------------------+------+---------------------+---------+----------+

consistency check: rows where full_name differs from first_name + ' ' + last_name = 0
