import os
import signal
import time

import psycopg

DSN = os.environ["DATABASE_URL"]
JOB = os.getenv("BACKFILL_JOB", "split_full_name")
BATCH = int(os.getenv("BATCH_SIZE", "5000"))
PAUSE = float(os.getenv("PAUSE_MS", "200")) / 1000
MAX_CONN = int(os.getenv("BACKFILL_MAX_CONN", "60"))
MAX_LOCK_WAITERS = int(os.getenv("BACKFILL_MAX_LOCK_WAITERS", "0"))
BACKOFF = 2.0

BATCH_SQL = """
WITH b AS (
  SELECT id FROM customers WHERE id > %(last)s AND id <= %(maxid)s ORDER BY id LIMIT %(n)s
), upd AS (
  UPDATE customers c
     SET first_name = split_part(btrim(c.full_name), ' ', 1),
         last_name  = substr(btrim(c.full_name), length(split_part(btrim(c.full_name), ' ', 1)) + 2)
    FROM b
   WHERE c.id = b.id AND c.first_name IS NULL
  RETURNING c.id
)
SELECT (SELECT max(id) FROM b), (SELECT count(*) FROM upd)
"""


def log(msg):
    print(f"{time.strftime('%H:%M:%S')} {msg}", flush=True)


def pressure(conn):
    waiters, conns = conn.execute(
        "SELECT count(*) FILTER (WHERE wait_event_type = 'Lock'), count(*) "
        "FROM pg_stat_activity WHERE datname = current_database() AND pid <> pg_backend_pid()"
    ).fetchone()
    if waiters > MAX_LOCK_WAITERS:
        return f"lock waiters={waiters} (limit {MAX_LOCK_WAITERS})"
    if conns > MAX_CONN:
        return f"connections={conns} (limit {MAX_CONN})"
    return None


def main():
    stop = {"now": False}

    def on_signal(signum, frame):
        stop["now"] = True

    signal.signal(signal.SIGTERM, on_signal)
    signal.signal(signal.SIGINT, on_signal)

    with psycopg.connect(DSN, autocommit=True) as conn:
        conn.execute("CREATE SCHEMA IF NOT EXISTS ssf_ops")
        conn.execute(
            "CREATE TABLE IF NOT EXISTS ssf_ops.backfill_checkpoint ("
            " job text PRIMARY KEY, last_id bigint NOT NULL DEFAULT 0,"
            " rows_done bigint NOT NULL DEFAULT 0, state text NOT NULL DEFAULT 'running',"
            " updated_at timestamptz NOT NULL DEFAULT now())"
        )
        conn.execute("INSERT INTO ssf_ops.backfill_checkpoint (job) VALUES (%s) ON CONFLICT DO NOTHING", (JOB,))
        last, done, state = conn.execute(
            "SELECT last_id, rows_done, state FROM ssf_ops.backfill_checkpoint WHERE job = %s", (JOB,)
        ).fetchone()
        if state == "finished":
            log(f"job={JOB} already finished, rows_done={done}")
            return
        max_id = conn.execute("SELECT max(id) FROM customers").fetchone()[0]
        log(f"START job={JOB} resume_from_id={last} rows_done_so_far={done} max_id={max_id} batch={BATCH} pause_ms={int(PAUSE*1000)}")

        batches = pauses = 0
        t0 = time.time()
        while not stop["now"]:
            reason = pressure(conn)
            if reason:
                pauses += 1
                log(f"PAUSED: {reason}")
                time.sleep(BACKOFF)
                continue
            try:
                with conn.transaction():
                    conn.execute("SET LOCAL lock_timeout = '1s'")
                    conn.execute("SET LOCAL statement_timeout = '30s'")
                    new_last, updated = conn.execute(BATCH_SQL, {"last": last, "n": BATCH, "maxid": max_id}).fetchone()
                    if new_last is None:
                        conn.execute(
                            "UPDATE ssf_ops.backfill_checkpoint SET state='finished', updated_at=now() WHERE job=%s", (JOB,)
                        )
                    else:
                        conn.execute(
                            "UPDATE ssf_ops.backfill_checkpoint SET last_id=%s, rows_done=rows_done+%s, updated_at=now() WHERE job=%s",
                            (new_last, updated, JOB),
                        )
            except (psycopg.errors.LockNotAvailable, psycopg.errors.QueryCanceled) as e:
                pauses += 1
                log(f"BATCH ABORTED ({type(e).__name__}), batch rolled back, retrying in {BACKOFF}s")
                time.sleep(BACKOFF)
                continue
            if new_last is None:
                log(f"FINISHED job={JOB} batches={batches} pauses={pauses} elapsed={time.time()-t0:.1f}s")
                return
            last, done, batches = new_last, done + updated, batches + 1
            if batches % 10 == 0:
                log(f"batch={batches} last_id={last} rows_done={done} remaining_ids~={max(max_id - last, 0)} pauses={pauses}")
            time.sleep(PAUSE)
        log(f"STOPPED by signal at last_id={last} rows_done={done}")


if __name__ == "__main__":
    main()
