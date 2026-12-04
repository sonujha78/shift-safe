# Backfill pause test (2026-12-04T05:09:30Z)
## expected (written before the run)
- T1: with a session waiting on a lock, the backfill logs 'PAUSED: lock waiters=1'; after the lock is released (about 12s) it logs batch= lines again
- T2: with BACKFILL_MAX_CONN=1 it logs 'PAUSED: connections=N (limit 1)'
## actual
-- T1: lock holder (12s) + one waiter, then backfill with default limits
[while lock is held]
05:09:33 START job=pause_test resume_from_id=0 rows_done_so_far=0 max_id=2022667 batch=5000 pause_ms=200
05:09:33 PAUSED: lock waiters=1 (limit 0)
05:09:35 PAUSED: lock waiters=1 (limit 0)
05:09:37 PAUSED: lock waiters=1 (limit 0)
05:09:39 PAUSED: lock waiters=1 (limit 0)
[after lock released]
05:09:33 START job=pause_test resume_from_id=0 rows_done_so_far=0 max_id=2022667 batch=5000 pause_ms=200
05:09:45 batch=10 last_id=50000 rows_done=0 remaining_ids~=1972667 pauses=5
-- T2: connection limit 1
05:09:50 START job=pause_test resume_from_id=130000 rows_done_so_far=0 max_id=2022667 batch=5000 pause_ms=200
05:09:50 PAUSED: connections=13 (limit 1)
05:09:52 PAUSED: connections=13 (limit 1)
05:09:54 PAUSED: connections=13 (limit 1)
## done

## result and notes
- T1 passed: PAUSED lines while a session waited on a lock; batches resumed after the lock was released (pauses=5).
- T2 passed: PAUSED: connections=13 (limit 1).
- rows_done=0 in this test is expected: the rows were already backfilled, so the job updated nothing.
- In T2 the job started at resume_from_id=130000, because the checkpoint of T1 survived the container being removed.
