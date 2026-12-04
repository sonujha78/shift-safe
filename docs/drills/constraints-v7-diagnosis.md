# V7 diagnosis (2026-12-04T05:48:39Z)
## expected (written before the run): after dropping the INVALID index, V7 either passes (first failure was transient) or fails again and the blocker log names who blocks CREATE INDEX CONCURRENTLY. I lean towards a second failure, but that is a guess.
## actual
DROP INDEX
dropped invalid index (if present)
indexes now: customers_pkey valid=true
-- V7 retry [05:48:44]
Migrating schema "public" to version "7 - concurrent email index" [non-transactional]
ERROR: Migration of schema "public" to version "7 - concurrent email index" [non-transactional] failed! Please restore backups and roll back database and code!
ERROR: Failed to execute script V7__concurrent_email_index.sql
Message    : ERROR: canceling statement due to lock timeout
Message    : ERROR: canceling statement due to lock timeout
Caused by: org.postgresql.util.PSQLException: ERROR: canceling statement due to lock timeout
customers_pkey indisvalid=true
idx_customers_lower_email indisvalid=false
-- k6
    ✓ 'p(95)<300' p(95)=10.49ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 10968
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=4.92ms  min=1.36ms   med=4.25ms   max=37.23ms  p(90)=8.46ms   p(95)=10.49ms 
    http_req_failed................: 0.00%  0 out of 10968
    http_reqs......................: 10968  243.208723/s
default ✓ [ 100% ] 20 VUs  45s
-- blocker log lines: 10
05:48:50.2 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:04.236695 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:50.5 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:04.513265 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:50.8 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:04.817918 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:51.1 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:05.114777 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:51.4 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:05.417869 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:51.7 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:05.730981 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:52 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:06.042005 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:52.3 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:06.333721 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:52.6 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:06.641322 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
05:48:52.9 | waiter=34794 | Lock/virtualxid | -- login lookups; CONCURRENTLY cannot run in  | blocker=34786 | idle in transaction | xact_age=00:00:06.91855 | app=Redgate_Flyway | SELECT COUNT(*) FROM pg_namespace WHERE nspname=$1
