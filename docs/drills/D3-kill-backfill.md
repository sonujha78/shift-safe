# D3 kill the backfill mid-batch, then restart, on a sandbox (2026-12-04T11:19:47Z)
## expected (written before the run)
- the kill is issued right after a poll sees the batch statement active (mid-batch, best effort); container exit code 137 (SIGKILL)
- after the kill: checkpoint last_id is a multiple of 250000, rows_done = last_id, rows with first_name set = rows_done, rows with id > last_id and first_name set = 0 (the in-flight batch was rolled back together with its checkpoint update)
- restart: START line shows resume_from_id = that last_id and rows_done_so_far = that rows_done, then FINISHED
- end: rows_done = 2000000 (every seeded row counted exactly once), state finished, rows_still_null = 0, consistency query = 0
- deviation from SSF-5, on purpose: batches of 250000 instead of 5000, because a 5000-row batch lasts only about 15 ms (my estimate from 294.8s / 1379 iterations minus the 200 ms pause), too short to hit with docker kill
## actual
Successfully applied 3 migrations to schema "public", now at version v3 (execution time 00:04.013s)
sandbox ready: rows to backfill (first_name IS NULL) = 2000000
-- start backfill (detached), batch=250000
[11:20:00.915] checkpoint reached last_id=750000, now waiting for a batch statement to be active
batch statement seen active: yes (poll #2); seen at 11:20:01.126, kill returned at 11:20:01.313
container exit code after kill: 137
11:19:55 START job=split_full_name resume_from_id=0 rows_done_so_far=0 max_id=2000000 batch=250000 pause_ms=200
-- state right after the kill
checkpoint: last_id=750000 rows_done=750000 state=running
rows with first_name set (all): 750000
rows with first_name set and id <= last_id: 750000
rows with first_name set and id > last_id (must be 0): 0
backend sessions still running a batch 3s after the kill: 0
-- restart the backfill (foreground)
11:20:05 START job=split_full_name resume_from_id=750000 rows_done_so_far=750000 max_id=2000000 batch=250000 pause_ms=200
11:20:14 FINISHED job=split_full_name batches=5 pauses=0 elapsed=8.5s
restart run time: 9.4s
-- final state
checkpoint: last_id=2000000 rows_done=2000000 state=finished
rows_still_null: 0
consistency query (must be 0): 0
rows_done equals the starting N0 (2000000): t

## result summary (written after the run)
- Expected result matched in every line. Kill: the batch statement was seen active (poll #2, 11:20:01.126) and `docker kill` returned 187 ms later; exit code 137; no session was still running a batch 3s later.
- After the kill: checkpoint last_id=750000, rows_done=750000, state running; 750000 rows with first_name set, all with id <= last_id; 0 rows with id > last_id. The in-flight batch was rolled back together with its checkpoint update. If it had committed before the kill, last_id would be 1,000,000.
- Restart: `START resume_from_id=750000 rows_done_so_far=750000`, 5 batches (1,250,000 rows / 250,000), FINISHED in 8.5s (9.4s including container start).
- End: rows_done 2,000,000 = the starting number of NULL rows, state finished, rows_still_null 0, consistency query 0.
- Limits: batch size 250000 instead of 5000 (a 5000-row batch lasts about 15 ms by my estimate, too short for docker kill); one kill only; sandbox with no app traffic. The UPDATE has a `first_name IS NULL` guard, so redoing a batch would be harmless; the proof that nothing was counted twice is rows_done = starting count plus zero rows beyond last_id after the kill.
- Related, from SSF-5: the pause test showed the checkpoint surviving a removed container (resume_from_id=130000).
