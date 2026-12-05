# Shift-Safe: Zero-Downtime Database Migrations

> Zero-downtime PostgreSQL schema migrations using expand/contract, CI migration linting, resumable backfills and drilled rollback. Everything is free and runs on one laptop.

![Shift-Safe summary](docs/shift-safe-summary.png)

## What this project is, in one minute

It is Friday evening. A release contains one line, `ALTER TABLE customers ALTER COLUMN first_name SET NOT NULL`, on a table with two million rows. The statement takes a lock, every write queues behind it, checkout is down, and the rollback is a second migration nobody has tested. A normal release just became an incident.

Shift-Safe is the answer to that evening. It is a small orders service plus a migration pipeline that **changes a live schema without dropping a request**, and it **proves** that with continuous load, failure drills and a tested rollback. The change that is shipped is a real one: the column `full_name` of a 2,000,000 row table is split into `first_name` and `last_name`, both columns become `NOT NULL`, a new index on `lower(email)` is built, and finally the old column is dropped. The service is under 20 virtual users of k6 load the whole time.

The aim of the project is to be able to explain, with evidence and not with slogans, the things that come up in almost every DevOps interview for engineers with 3 to 4 years of experience: expand and contract, backward compatible releases, lock timeouts, safe backfills, `NOT NULL` and indexes on huge tables, rollback of a schema change, what CI must check before a migration merges, and how to detect a manual change in the database.

### How to read this README

- Every drill has an **expected result that was written before the run** and the **real result next to it**. Where my expectation was wrong, or where the project brief was not reproduced, it says so. The wrong guesses are part of the story and are kept on purpose.
- Numbers come from the terminal output and screenshots collected while building. If something was not shown in an output, it is not claimed here. Where I give an explanation that I did not measure, it is marked as my reading or my guess.
- Raw evidence lives in `docs/drills/`, `docs/results/` and the screenshots in `docs/`.

## Headline results

| What | Result | Where it comes from |
|---|---|---|
| Full safe sequence under 20 VUs (D2, run 2) | **269,768 requests, 0 failed, p95 21.01 ms** over the whole run; **11 of 11 phases pass** (p95 between 18.73 ms and 27.29 ms) | `docs/drills/D2-full-sequence.md` |
| Add the two nullable columns (V3) | **0.016 s** (Flyway execution time) while k6 ran: 7,261 requests, 0 failed, p95 11.86 ms | SSF-4 |
| Backfill of 2,003,600 rows with batches of 5,000 | 1,379 batches in 294.8 s under 300 s of k6 (SSF-5; it only finished because the load ended, see the incident log); 402 batches in 120.3 s after the fix (D2) | `docs/drills/backfill-run.md`, D2 |
| `SET NOT NULL`, concurrent index, `DROP COLUMN` | V6 0.014 s, V7 3.605 s (14.191 s in D2 run 2), V9 0.007 s to 0.043 s | SSF-7, SSF-8, D2 |
| Naive one-transaction migration (D1) | 4.02 s transaction, **max latency 3.93 s**, average latency 3.2 ms to 73.97 ms; **p95 did not spike** (11.46 ms) | `docs/drills/D1-naive-migration.md` |
| Dangerous migration in a pull request (D6) | squawk reported 4 issues, `squawk-lint` failed, merge was disabled | `docs/ssf3-d6-pr-blocked.png` |
| Backfill killed mid-batch (D3) | `docker kill`, exit code 137, resumed from checkpoint 750,000, finished with 2,000,000 rows done and 0 rows left | `docs/drills/D3-kill-backfill.md` |
| Restore drill (D9) | 37 MB pre-contract dump restored in 5.89 s; full recovery after a simulated `DROP COLUMN` in 5.86 s | `docs/drills/D9-contract-restore.md` |

## Definition of done (from the project brief) and where it stands

| Requirement | Status | Evidence |
|---|---|---|
| A two million row table is reshaped (`full_name` split, `NOT NULL` added, new index built) while 20 virtual users keep calling the service. Zero failed requests and p95 under 300 ms in every phase. | Done | D2 run 2: all 11 phases, 0 failed, p95 18.73 to 27.29 ms. Run 1 was **not** valid (see D2 and the incident log). |
| A dangerous migration is blocked in CI before it can merge. | Done | D6 / PR #1: squawk failed with 4 issues and the merge button stayed disabled. A second, different gate also fired on PR #6: the CI replay of the release order failed at V5 until it was fixed. |
| Every drill has an expected result written before the run, and the real result next to it. | Done | D1 to D9, see "Drills". D5, D6, D7 and D8 were run inside SSF-6, SSF-3, SSF-2 and SSF-9, with the expected result written first each time. |
| One command starts the lab, one removes it, and removal touches only `ssf-` items. | Done | `ssf up`, `ssf down`, `./cleanup.sh`. `tests/lifecycle.sh` printed 0 failures; the 9 containers of other projects were identical before and after `ssf down`. The final project clean-up is run after this README is merged. |

## Architecture

### Lab topology

```mermaid
flowchart LR
  K6["k6 load: 20 users"] --> NGX["ssf-proxy nginx :24080"]
  NGX --> A1["ssf-app1 :24001"]
  NGX --> A2["ssf-app2 :24002"]
  A1 --> DB[("ssf-db Postgres 16 :24432")]
  A2 --> DB
  FW["Flyway migrate job"] --> DB
  BF["Backfill job: batched, resumable"] --> DB
  CLI["ssf CLI"] --> FW
  CLI --> BF
  CI["GitHub Actions: migrate, upgrade test, squawk lint"] -.-> FW
```

Two app replicas sit behind one nginx port. A replica is replaced while the other keeps serving, which is how a rolling release works. Flyway and the backfill job are short lived containers on the same network (`ssf-net`) that talk to the same database as the app.

### The five phases of the change (state machine)

```mermaid
stateDiagram-v2
  [*] --> OldOnly
  OldOnly --> Expanded: V3 adds nullable columns
  Expanded --> DualWrite: deploy app v2 writes both
  DualWrite --> Backfilled: backfill old rows in batches
  Backfilled --> ReadNew: switch reads with a flag, app v3
  ReadNew --> DualWrite: rollback by flipping the flag
  ReadNew --> Constrained: V4 to V7 NOT NULL and index
  Constrained --> Contracted: V8, app v4, bake, guarded V9
  Contracted --> [*]
```

The arrow from `ReadNew` back to `DualWrite` is the rollback: flipping `READ_NEW` to `false` is a rolling restart, not a schema change. It works until the contract step. After the contract step the way back is the `pg_dump` restore (drill D9).

### The release, in the order it was actually run

```mermaid
sequenceDiagram
  participant CLI as ssf CLI
  participant DB as Postgres
  participant APP as app replicas
  CLI->>DB: V3 add nullable first_name, last_name
  CLI->>APP: roll v2, one replica at a time
  CLI->>DB: backfill in batches of 5,000 with a checkpoint
  CLI->>APP: roll v3 with READ_NEW=false
  CLI->>DB: consistency check must return 0
  CLI->>APP: switch on, READ_NEW=true
  CLI->>DB: V4 NOT VALID, V5 VALIDATE, V6 SET NOT NULL, V7 index concurrently
  CLI->>DB: V8 full_name DROP NOT NULL
  CLI->>APP: roll v4, no more full_name
  CLI->>CLI: bake window, 10 minutes
  CLI->>DB: guards pass, then V9 DROP COLUMN full_name
```

### The CI gate

```mermaid
flowchart TD
  PR["Pull request or push to main"] --> J1["migrate-from-empty: V3, backfill, the rest, validate, 2,000,000 rows check"]
  PR --> J2["upgrade-path: base commit migrations, then the new ones, validate"]
  PR --> J3["squawk-lint: changed migration files only"]
  J1 --> G{"All 3 required checks green?"}
  J2 --> G
  J3 --> G
  G -- yes --> M["Merge allowed"]
  G -- no --> B["Merge blocked"]
```

### The guarded contract step

```mermaid
flowchart TD
  C["ssf contract"] --> G1{"Both replicas on ssf-app:v4 for 600 s or more?"}
  C --> G2{"pg_dump backup 900 s old or newer, not empty?"}
  C --> G3{"Approval file present?"}
  G1 --> R{"All guards OK?"}
  G2 --> R
  G3 --> R
  R -- no --> X["REFUSED, every failed guard is printed, nothing is changed, exit 1"]
  R -- yes --> V["Flyway migrate -target=9: DROP COLUMN full_name"]
```

## Tech stack and how each version was checked

Every tool was checked before it was installed, by web search or by asking the tool itself. Search results were sometimes old or in conflict, so where that happened the tool's own answer won.

| Layer | Tool and version | How it was verified |
|---|---|---|
| Database | PostgreSQL 16 in Docker (`postgres:16`, the running server reported 16.15) | PostgreSQL versioning page: 16.15 current minor, final release November 9, 2028 |
| Migrations | Flyway Community (OSS) 13.13.0, image `flyway/flyway:13.13.0` | GitHub latest release 13.13.0 (Nov 19, 2026); the container printed "Flyway OSS Edition 13.13.0". `boxfuse/flyway` is the old deprecated repo and is not used |
| App | Python 3.12-slim, FastAPI 0.162.2, psycopg 3.3.8 (`psycopg[binary,pool]`), uvicorn 0.55.0 | FastAPI and psycopg from PyPI pages; uvicorn read from the built image. The Python base image tag was my choice and not version-checked by search |
| Proxy | nginx 1.30 (`nginx:1.30-alpine`) | nginx.org shows the stable 1.30.x branch |
| SQL lint | squawk 2.74.0 (`squawk-cli`, run with `npx`) | npm registry: version 2.74.0, modified 2026-11-23 |
| Load | k6 2.4.0 (`grafana/k6:2.4.0`) | Search results disagreed (1.7.0 and 2.1.0 both appeared), so `grafana/k6:latest` was pulled and printed `k6 v2.4.0`; that was then pinned |
| CI | GitHub Actions, `actions/checkout@v5`, Postgres service container | A search showed v5 exists; the newest checkout version was not confirmed |
| Host | Docker 29.1.3, Docker Compose v5.5.1, git 2.53.0, Node v22.23.2, 14 GiB RAM | Printed by the tools |

## Repository structure

```
shift-safe/
  README.md  LICENSE  cleanup.sh  .gitignore  .squawk.toml
  app/                     FastAPI service (one codebase, behaviour chosen by APP_VERSION v1..v4)
    main.py  Dockerfile  requirements.txt  .dockerignore
  deploy/                  docker-compose.yaml  nginx.conf
  migrations/              Flyway versioned SQL, V1 to V9
    V1__create_customers.sql             V6__set_name_not_null.sql
    V2__seed_customers.sql               V7__concurrent_email_index.sql
    V3__add_name_columns.sql             V7__concurrent_email_index.sql.conf
    V4__add_name_checks_not_valid.sql    V8__full_name_nullable.sql
    V5__validate_name_checks.sql         V9__drop_full_name.sql
  ssf/                     the ssf CLI
    ssf  backfill.py  ci-flyway.sh  ci-release.sh
  tests/                   every drill is a script, expected result printed first
    compat.sh  pause-test.sh  switch-drill.sh  constraints-drill.sh  contract-drill.sh
    watch-drift-drill.sh  d1-naive.sh  d2-full-sequence.sh  d2-report.py
    d3-kill-backfill.sh  d4-long-txn.sh  d9-contract-restore.sh  lifecycle.sh
    k6/load.js  k6/load-open.js
  .github/workflows/migrations.yml       the CI gate
  docs/                    screenshots, drills/ (written drill reports), results/ (raw outputs)
```

`backups/` and `approvals/` are git-ignored (they hold dumps and the approval file). `docs/tmp/` is also local only; it holds the image lists taken before each image pull, which the final clean-up uses to tell which images were pulled for this project.

## How to run it

Prerequisites: Docker with Compose, git, Node.js (for `npx squawk-cli`), about 4 GB of free RAM and 3 GB of free disk. k6 and Flyway run from Docker images, so nothing else is installed on the host. All names start with `ssf-` and all ports are 24000 or higher, which is what makes a safe, project-only clean-up possible.

```bash
./ssf/ssf up            # start the lab at baseline: V1+V2, 2,000,000 rows, app v1 on both replicas
./ssf/ssf plan          # list pending migrations and lint them with squawk
./ssf/ssf load 60s      # k6, 20 users, through the proxy, summary in docs/results/
./ssf/ssf down          # remove the ssf- containers, network and volume
./cleanup.sh            # read-only list of every ssf- item; ./cleanup.sh --yes deletes them
```

| Command | What it does |
|---|---|
| `ssf migrate` / `ssf expand` | Flyway migrate with `lock_timeout=3s` and `statement_timeout=60s` on every session. It stops at V8: V9 (the column drop) only runs through `ssf contract` |
| `ssf info`, `ssf validate` | Flyway info and checksum validation |
| `ssf plan` | Pending migrations plus a squawk lint of exactly those files |
| `ssf roll <vN>` | Replace the app replicas with `ssf-app:vN` one at a time, waiting for health in between |
| `ssf backfill [start\|status]` | Batched, resumable backfill of `first_name` and `last_name` |
| `ssf check` | The consistency query; must be 0 before reads are switched |
| `ssf switch on\|off` | Flip `READ_NEW` with a rolling restart; `on` is refused unless the check is 0 |
| `ssf rollback` | Alias of `switch off`. Possible until the contract step. Not tested separately |
| `ssf snapshot <name>` | Save 500 fixed GET responses through the proxy, to compare before and after |
| `ssf backup`, `ssf approve`, `ssf contract` | `pg_dump` backup, approval file, and the guarded column drop |
| `ssf watch [-f]` | Transactions older than 5 s, queries waiting on locks, maximum lock wait |
| `ssf drift` | Compare the live schema with a scratch database built from the migrations |
| `ssf load [duration] [name]` | k6 with 20 virtual users |
| `ssf up`, `ssf down` | Start the lab at baseline, remove it |

## Ground rules that shaped every step

1. **Free and local.** No cloud account, nothing paid.
2. **Every name starts with `ssf-` and every port is 24000 or higher** (containers `ssf-db`, `ssf-app1`, `ssf-app2`, `ssf-proxy`, network `ssf-net`, volume `ssf-pgdata`, images `ssf-app:v1` to `v4`). This is what makes a clean-up that cannot touch other projects possible. The laptop also runs containers of other projects; none of them was ever touched.
3. **One step at a time, commit and push after every work order.** `main` is protected after SSF-3, so from SSF-4 on every work order went branch, pull request, three green required checks, merge.
4. **Before every drill the expected result is written, after it the real result is recorded.** Failed attempts are kept.
5. **Check the current version of every tool before installing it**, and check that it is not deprecated or retired.

## Work orders, step by step

Each work order has the same shape: what was built, why it was built, what the evidence shows, and what went wrong on the way.

### SSF-0: Repository and README

- **What:** public repo `shift-safe` with the MIT license (created on the GitHub website), cloned, first README with a roadmap checklist. Commit `docs: initial README` (`6425730`).
- **Why:** the repo is the deliverable. Starting with a roadmap makes every later work order a tick, and a public repo with a license is what an interviewer can actually open.
- **Evidence:** the clone showed `LICENSE` and the "Initial commit"; after the push `git ls-remote` returned the same hash as the local `HEAD`.

### SSF-1: Orders service v1 and the lab

- **What:** a FastAPI service with `POST /customers`, `GET /customers/{id}`, `GET /health`, `GET /metrics`, storing and reading `full_name`. A multi-stage, non-root Dockerfile. A Compose file with `ssf-db`, `ssf-app1`, `ssf-app2` and `ssf-proxy`.
- **Why:** a migration can only be called zero-downtime if something is using the database while it runs. The service is the thing that must not notice.
- **Design decisions:**
  - nginx resolves `ssf-app` at request time (`resolver 127.0.0.11 valid=1s`, a network alias shared by both replicas, and `proxy_pass` through a variable). A replica that is recreated gets a new IP, and nginx would otherwise keep talking to the old one. `proxy_next_upstream` retries on error, timeout and 502/503/504. The 0-failed rolling replace (SSF-4) is the evidence that the combination works; I did not measure how many retries nginx actually made.
  - One codebase, behaviour chosen by `APP_VERSION` (v1 to v4), so each release is one image tag built from one `main.py`.
  - `/health` checks the database, and from v2 on also checks that the expanded columns exist (see SSF-4).
- **Evidence** (`docs/ssf1-v1-lab-test.png`):

  ![SSF-1 lab test](docs/ssf1-v1-lab-test.png)

  `/health` returned `{"status":"ok","version":"v1"}`; a customer was created and read back as id 1; a missing id returned 404; `/metrics` showed GET_200 = 13, GET_404 = 1, POST_201 = 1; the app ran as `uid=10001(ssf)`, so non-root; `ssf-proxy`, `ssf-app1`, `ssf-app2`, `ssf-db` were up and the app and DB containers healthy.
- **What went wrong:** `docker compose up --build` failed with `target ssf-app2: failed to solve: image "docker.io/library/ssf-app:v1": already exists`. Both app services had a `build:` block for the same tag and raced. Fix: build only in `ssf-app1`, and `ssf-app2` uses the same image with `pull_policy: never`.
- **Temporary shortcut:** the `customers` table was created by hand just to test v1. SSF-2 dropped it so that Flyway V1 creates the real one.

### SSF-2: Migration baseline

- **What:** Flyway V1 creates the table, V2 seeds 2,000,000 rows with `generate_series`. The `ssf migrate` command wraps Flyway and passes `options=-c lock_timeout=3s -c statement_timeout=60s` in the JDBC URL, so **every migration session** gets those two timeouts.
- **Why:** this is the single most important habit of safe migrations. A DDL statement that cannot get its lock will queue, and everything behind it queues too. `lock_timeout` turns an open-ended outage into a short, bounded failure that can be retried. `statement_timeout` stops a runaway statement. Checksum validation makes Flyway refuse to run when an already applied file was edited.
- **Evidence** (`docs/ssf2-flyway-baseline.png`):

  ![SSF-2 baseline](docs/ssf2-flyway-baseline.png)

  Flyway OSS 13.13.0 on PostgreSQL 16.15 applied V1 and V2 in 6.889 s (inside the 60 s limit), `info` showed both as Success, and the table had 2,000,000 rows.
- **Drill D7 (checksum):** expected, written first: after appending a comment to the applied `V1`, `validate` must fail with a checksum mismatch; after restoring the file it must pass. Actual: `Migration checksum mismatch for migration version 1`, applied `-406338641` against resolved locally `-533802943`, exit code 1; after the restore, `Successfully validated 2 migrations`, exit code 0. Evidence: `docs/drills/D7-checksum.md`.
- **What went wrong:** the first run printed "Storing migrations in 'sql' is not recommended and default scanning of this location may be deprecated". Fix: mount at `/flyway/migrations` and pass `-locations=filesystem:/flyway/migrations`. The warning was gone and `validate` passed.

### SSF-3: CI gate for migrations

- **What:** a GitHub Actions workflow (`.github/workflows/migrations.yml`) with three jobs on a Postgres service container: `migrate-from-empty`, `upgrade-path` (migrations of the base commit first, then the new ones) and `squawk-lint` (only the changed `.sql` files). Branch protection on `main` through a ruleset, with all three jobs as required checks.
- **Why:** the cheapest place to stop a bad migration is before it merges. Migrating from empty proves a fresh environment can be built. The upgrade path proves a database that already has the previous release can move forward (it should also catch an edited, already applied migration, because Flyway validates checksums on migrate; that exact case was shown locally in D7, not in CI). The linter catches statements that lock a big table.
- **squawk baseline** (`docs/ssf3-squawk-local-baseline.png`): the first lint of V1 gave two style-only warnings (`prefer-robust-stmts`, `prefer-identity`) and exit 1. V1 was already applied, so editing it would break its checksum; `.squawk.toml` therefore excludes those two rules and leaves every locking and downtime rule on.

  ![squawk baseline](docs/ssf3-squawk-local-baseline.png)

- **First CI run on `main`** (`docs/ssf3-actions-green-main.png`): `migrate-from-empty` 52 s, `upgrade-path` 38 s, `squawk-lint` 5 s, total 54 s, all green. This push was made before the ruleset existed so that GitHub knew the three check names.

  ![first CI run](docs/ssf3-actions-green-main.png)

- **Branch protection:** the ruleset form needed a target and the three checks. My first look at the form showed "Branch targeting has not been configured" and "No checks have been added" (`docs/ssf3-ruleset-form-unsaved-1.png` and `-2.png`). **No screenshot of the saved ruleset page was captured**, so the proof that the ruleset works is PR #1 below, where all three checks carry the **Required** badge and the red one keeps the merge button disabled.
- **Drill D6 (dangerous migration in a pull request).** Expected, written first: `squawk-lint` fails and names the dangerous statements (a non-concurrent `CREATE INDEX` and `SET NOT NULL`), the other two jobs stay green because the SQL is valid, and the merge is blocked. Actual (PR #1, file `V3__dangerous_demo.sql`):
  - `squawk-lint` failed after 6 s with `Found 4 issues in 1 file`, exit code 1:
    1. normal index creation blocks table updates (help: use `concurrently`);
    2. missing `set lock_timeout` before a potentially slow lock;
    3. missing `set statement_timeout` before potentially slow operations;
    4. setting a column `not null` blocks reads while the table is scanned (help: nullable column plus a `check` constraint).
  - `migrate-from-empty` (34 s) and `upgrade-path` (36 s) were green: the SQL is valid and applies fine. Only the linter stands between this file and `main`.
  - The merge button was disabled.
  - Deviation from my expectation: I expected issues 1 and 4 only. The two timeout warnings were extra. The log prints messages, not rule IDs, so no rule IDs are claimed.

  ![PR blocked](docs/ssf3-d6-pr-blocked.png)

  ![squawk log 1](docs/ssf3-d6-squawk-log-1.png)

  ![squawk log 2](docs/ssf3-d6-squawk-log-2.png)

  The fix replaced the dangerous file with the real V3 (nullable `first_name` and `last_name`, with the two `SET` timeouts on top). The checks went green and the merge was allowed (`docs/ssf3-repo-after-pr1-merge.png`, merge commit `758ae01`). Evidence: `docs/drills/D6-dangerous-pr.md`.

  ![repo after PR 1](docs/ssf3-repo-after-pr1-merge.png)

### SSF-4: Expand and dual write

- **What:** V3 adds nullable `first_name` and `last_name` (a metadata-only change). App v2 writes `full_name`, `first_name` and `last_name`, and still reads `full_name`. Compatibility tests. A rolling replace of the two replicas, v1 to v2, under k6.
- **Why:** this is the "expand" half of expand/contract. Each release must be **backward compatible with the one before it**, because during a rolling release old and new replicas run at the same time against the same schema. A new column that is nullable cannot break v1, which does not know about it.
- **k6 baseline on v1** (20 s, 20 users): 4,737 requests, 0 failed, p95 15.51 ms.
- **V3 under load** (30 s of k6): Flyway execution time **0.016 s**; 7,261 requests, 0 failed, p95 11.86 ms. `\d customers` showed both new columns nullable.
- **Decision, documented as the brief asked: what v2 does against the old schema.** v2 refuses to be healthy on the old schema: `/health` returns 503 and writes fail with 500 (tested). So the order is always **expand first, then deploy v2**, and during a rolling replace the 503 stops the roll before a bad replica takes traffic.
- **Compatibility tests** (`tests/compat.sh`, on a scratch database named `ssf-compat-db`, `ssf-db` is not touched): 12 of 12 passed. Old schema (V1 only): v1 health 200 and POST 201; v2 health 503 and POST 500. Then V3 was applied while both apps kept running: v1 POST 201 and its row has NULL first/last; v2 health 200, POST 201, `Ada Lovelace` stored as `Ada|Lovelace`, and a single-word `Madonna` as `Madonna|` (empty `last_name`). Evidence: `docs/drills/compat-tests.md`.
- **Rolling replace v1 to v2 under 60 s of k6:** `ssf-app1` replaced, then `ssf-app2`, both healthy; the roll took about 15 s. **13,877 requests, 0 failed, p95 11.85 ms**, max 1.08 s. A row created through the proxy afterwards: `2006029|Rolled Out|Rolled|Out`. Evidence: `docs/drills/rollout-v1-v2.md`.
- **Note:** the single slowest request (1.08 s) did not move p95. Cause not investigated. It comes back in later runs, see "Observations I did not chase".
- **Known edge:** names with repeated spaces are split on the first space only.

### SSF-5: Resumable backfill

- **What:** `ssf/backfill.py`. Keyset pagination on `id`, batches of 5,000, each batch in **one transaction that updates the rows and the checkpoint together**, a pause of about 200 ms between batches. The checkpoint lives in `ssf_ops.backfill_checkpoint`. Before each batch it checks lock waiters and connection counts and **pauses itself** when they are above its limits (more than 0 lock waiters, or more than 60 connections). Each batch runs with `lock_timeout 1s` and `statement_timeout 30s`.
- **Why:** a single `UPDATE` of two million rows holds locks and bloats the table for as long as it runs. Small committed batches keep each lock short, a checkpoint makes the job restartable after any failure, and a self-pause makes the backfill the first thing to back off when the database is under pressure instead of the last. The checkpoint table sits in its own schema so it does not disturb the numbered migrations, and `ssf drift` excludes that schema.
- **Run** (SSF-5, under 300 s of k6): starting point 2,006,029 rows, of which 2,003,600 had `first_name IS NULL`. The backfill **finished**: 1,379 batches, 294.8 s, 0 pauses, checkpoint `rows_done = 2003600`, `rows_still_null = 0`. k6: **72,200 requests, 0 failed, p95 10.9 ms**, max 65.7 ms. The lock sampler (every 2 s) read `lock_waiters=0` in all 144 samples. A consistency query afterwards found 0 rows where `full_name <> first_name || ' ' || last_name`. Evidence: `docs/drills/backfill-run.md`.
- **Deviations from my expectations:** it took 294.8 s (my guess was 2 to 4 minutes); 1,379 batches instead of about 401; my first command to compute the maximum connection count had a `sort` bug, so no connection claim was made from it (a recomputation from the same sampler file gave a peak of 16); and the pause path was not hit at all in this run.
- **Pause test** (`tests/pause-test.sh`, throwaway table and job). Expected, written first: with a session waiting on a lock the backfill logs `PAUSED: lock waiters=1` and resumes when the lock is released; with `BACKFILL_MAX_CONN=1` it logs `PAUSED: connections=N (limit 1)`. Actual: both happened (`PAUSED: lock waiters=1 (limit 0)` repeated while the lock was held, then `batch=10 ... pauses=5`; and `PAUSED: connections=13 (limit 1)`). Evidence: `docs/drills/backfill-pause-test.md`.
- **A correction I had to make later:** I first called the extra batches "wasteful but harmless". D2 run 1 proved something stronger: **the loop cannot finish while new rows keep arriving**, because every pass picks up the few rows inserted in the last 200 ms. SSF-5's `FINISHED` came at the exact moment the 300 s load ended. The fix is that the backfill now stops at the largest id it saw at start (rows created after that come from v2 and are already dual-written). Details in D2.

### SSF-6: Switch reads and prove consistency

- **What:** app v3 reads `first_name` and `last_name` when `READ_NEW=true`; changing the flag is a rolling restart. `ssf check` runs the consistency query. `ssf switch on` **refuses** unless the check returns 0. `ssf snapshot` saves 500 fixed GET responses through the proxy.
- **Why:** this is the step where the old and the new representation must be proven equal before anything depends on the new one. A flag makes the switch reversible in seconds, with no schema change involved.
- **Consistency query:** `full_name IS DISTINCT FROM` the composed name (`first_name`, or `first_name || ' ' || last_name` when `last_name` is not empty). `IS DISTINCT FROM` is used so that NULLs are caught too.
- **Drill D5 (flip the flag back) and the guard.** Expected, written first: the guard refuses while an inconsistent row exists; under 180 s of k6 the whole sequence (v2 to v3, switch on, switch off) has 0 failed requests and p95 under 300 ms; the four snapshots are identical; a probe row whose `first_name` is changed in the database shows the change only while `READ_NEW=true`. Actual:
  - Guard: with one deliberately inconsistent row the check returned 1 and `ssf switch on` printed `REFUSED` with exit code 1; after the row was deleted the check returned 0.
  - k6: **42,118 requests, 0 failed, p95 11.61 ms**, max 1.08 s.
  - Snapshots `s0-v2`, `s1-v3-read-old`, `s2-v3-read-new` and `s3-after-off` all had the same sha256 prefix `3c9962f2bb04db23`, and the three `diff` comparisons said IDENTICAL.
  - Probe: with `READ_NEW=true` the GET returned `Changed Row`; with `READ_NEW=false` it returned `Probe Row`. So v3 really reads the new columns, not only the flag.
  - Limit: the snapshots cover 500 ids (1 to 300, 1,000,000 to 1,000,099, 2,000,000 to 2,000,099). The whole-table proof is the consistency query returning 0. Evidence: `docs/drills/switch-reads.md`.

  ![PR 5 merge verify](docs/ssf6-merge-verify-pr5.png)

  The screenshot shows PR #5 merged and the README ticked for SSF-6.

### SSF-7: Constraints and the index, the safe way

- **What:** V4 adds `CHECK (first_name IS NOT NULL) NOT VALID` (and the same for `last_name`), V5 runs `VALIDATE CONSTRAINT`, V6 sets the columns `NOT NULL` and drops the helper checks, V7 runs `CREATE INDEX CONCURRENTLY` on `lower(email)` outside a transaction (`V7__concurrent_email_index.sql.conf` contains `executeInTransaction=false`).
- **Why, statement by statement:**

  | Statement | What it costs on a big table | The safe way |
  |---|---|---|
  | `SET NOT NULL` | squawk's message: blocks reads while the table is scanned | Add a `CHECK ... NOT VALID` first (no scan), `VALIDATE` it (the scan runs without blocking reads and writes as PostgreSQL documents it), then `SET NOT NULL`, which skips the full scan when a validated check already proves it (PostgreSQL 12 and later) |
  | `CREATE INDEX` | squawk's message: table updates are blocked, reads are allowed (D1 shows the stall) | `CREATE INDEX CONCURRENTLY`; it cannot run in a transaction and, if it fails, it leaves an INVALID index behind |
  | `DROP COLUMN` | brief exclusive lock | guarded contract step, after a backup |

  In the run, V6 took 0.014 s against 0.339 s for the two validation scans in V5. That is consistent with no full scan in V6, but I did not verify it with `EXPLAIN` or logs.
- **Run 1 under 150 s of k6:** V4 0.012 s, V5 0.339 s, V6 0.014 s; checks showed `convalidated=false` after V4 and `true` after V5; final table had `first_name` and `last_name` `NOT NULL` and no helper checks. k6: 36,157 requests, 0 failed, p95 11.4 ms. **But V7 failed.**
- **What went wrong, in order:**
  1. **squawk flagged V6** with 4 warnings (`adding-not-nullable-field` twice, `ban-drop-constraint` twice). squawk lints one file at a time and cannot see that V5 already validated the check. I did not switch the rules off globally; V6 carries reviewed `-- squawk-ignore` waivers **per statement**, with the reason in a comment. After that: 0 issues. (V6 had not been applied yet, so editing it did not break a checksum.)
  2. **V7 failed in run 1** with `canceling statement due to lock timeout` (the 3 s `lock_timeout`). I had expected success. The sampler also saw 5 samples with `lock_waiters=1`, where I had expected 0. The failure left an **INVALID index** (`idx_customers_lower_email ... INVALID`) and V7 stayed Pending in Flyway. A retry with `CREATE INDEX IF NOT EXISTS` could be skipped silently while an invalid index with that name exists (not tested here), so the invalid index has to be dropped first.
  3. **Diagnosis run.** I did not guess. The index was dropped, V7 retried under load, and a sampler recorded who blocks whom every 0.2 s. V7 failed again, and the log named the blocker: **Flyway's own connection** (`app=Redgate_Flyway`, `idle in transaction`, transaction age growing from 4.2 s to 6.9 s) while the waiter was the `CREATE INDEX CONCURRENTLY` (`Lock/virtualxid`). `CREATE INDEX CONCURRENTLY` waits for every older transaction to finish, including Flyway's idle one. k6 was fine meanwhile (10,968 requests, 0 failed, p95 10.49 ms).
  4. **The fix** comes from the Flyway documentation: `postgresql.transactional.lock` defaults to true and should be false for statements such as `CREATE INDEX CONCURRENTLY`. `-postgresql.transactional.lock=false` was added to `ssf/ssf` and `ssf/ci-flyway.sh`. An old Flyway 9.19.3 issue reports the flag not working; on 13.13.0 it worked. Retry under 45 s of k6: **V7 applied in 3.605 s, index `indisvalid=true`, blocker log empty (0 lines), 10,832 requests, 0 failed, p95 10.78 ms.**
  5. The 5 `lock_waiters=1` samples of run 1 are probably the same Flyway wait, but run 1 had no blocker log, so that is an inference.
- **The CI caught a real problem in this work order.** The first CI run of PR #6 was red on `migrate-from-empty` and `upgrade-path` (and green on `squawk-lint`). V1 to V4 applied and **V5 failed**: `check constraint "customers_first_name_not_null" of relation "customers" is violated by some row` (SQL State 23514). Flyway rolled V5 back. Cause (my reading, and the error message matches it): CI migrates a fresh database in which V2's 2,000,000 rows have `first_name` NULL, with no backfill, while locally the order had always been V3, backfill, then V4 and later.

  ![CI V5 failure, empty](docs/ssf7-ci-v5-fail-empty.png)

  ![CI V5 failure, upgrade](docs/ssf7-ci-v5-fail-upgrade.png)

  The fix is `ssf/ci-release.sh`, which replays the real release order in CI: migrate to V3 (only if the database is below V3), run `ssf/backfill.py` (skipped when `full_name` is gone), then migrate the rest. The backfill script that CI runs is the same file the lab runs. After the fix all three checks were green (`docs/ssf7-pr6-all-green.png`: commit `d755e99` has the red cross, commit `6802c9c` is green):

  ![PR 6 all green](docs/ssf7-pr6-all-green.png)

- Evidence: `docs/drills/constraints-notes.md`, `constraints-run1-v7-failed.md`, `constraints-v7-diagnosis.md`, `constraints-v7-fixed.md`, `docs/results/v7-blockers*.txt`.

### SSF-8: Contract with a guard

- **What:** the "contract" half of expand/contract, with three guards.
- **A deviation from the brief, and why.** The brief says "stop writing `full_name` and drop it in V8". `full_name` is `NOT NULL`, so an app that stops writing it would fail every insert. I therefore added a step: **V8 = `ALTER COLUMN full_name DROP NOT NULL`, V9 = `DROP COLUMN full_name`**. The drop is V9, not V8. V8 carries a reviewed waiver for squawk's `ban-drop-not-null` (the first lint of V8 warned, where I had expected 0 issues), V9 a waiver for `ban-drop-column`.
- **Release order:** `ssf switch on` (v3 reads the new columns, so nobody reads `full_name` any more) -> V8 -> roll to app v4 (never touches `full_name`, always reads `first_name` and `last_name`) -> a 10 minute bake -> `ssf contract`.
- **Guards** (all are evaluated and printed before refusing): (1) both replicas run `ssf-app:v4` for at least 600 s (container uptime), (2) a non-empty `pg_dump` in `backups/` no older than 900 s, (3) `approvals/contract-V9.approved` exists. The first guard is one more than the brief asks for: dropping the column while an old replica still writes it would be the failure this project exists to prevent. `ssf migrate` stops at V8, so V9 cannot be applied by accident.
- **Why:** dropping a column is the one step that cannot be undone by a flag. Requiring a bake window, a fresh backup and a human approval makes "I ran the contract" a deliberate act.
- **Refusal test first** (`docs/drills/contract-refusal-1.md`): replicas on v3, no backup, no approval: `REFUSED [1/3]` twice, `[2/3]`, `[3/3]`, `4 guard(s) failed. Nothing was changed.`, exit code 1, and V8 and V9 stayed Pending.
- **The drill under 900 s of k6** (`docs/drills/contract.md`), expected written first, actual:
  - switch on: check 0; V8 applied in 0.012 s; roll to v4, both replicas report version v4.
  - Contract right after the roll: 4 guards failed (`ssf-app1` had run v4 for 15 s and `ssf-app2` for 6 s against a 600 s bake window; no backup; no approval), exit 1.
  - After the bake: a fresh backup but no approval: only `[3/3]` refused.
  - The same backup aged with `touch -d '20 minutes ago'` (**simulated**, not a real 15 minute wait): `[2/3]` refused ("1200s old, limit is 900s").
  - New backup (37 MB, 3 s) and approval: all guards OK, V9 applied in **0.007 s**, `full_name column present after contract: 0`.
  - A POST and a GET through the proxy worked and the new row had `first_name` and `last_name` (`2083358|After|Contract`).
  - k6: **216,712 requests, 0 failed, p95 10.49 ms**, max 1.07 s. `lock_waiters` was 0 in all 1,518 samples, peak connections 15.
- Evidence: `docs/drills/contract-notes.md`, `contract.md`, `contract-refusal-1.md`.

### SSF-9: Watch and drift

- **What:** `ssf watch` prints transactions older than 5 seconds, queries waiting on locks (with the pids that block them) and the maximum lock wait. `ssf drift` builds a scratch database from the migrations in the real release order (V3, backfill, the rest), takes `pg_dump -s` of the scratch and of the live database, and diffs them. Exit codes: 0 no drift, 1 drift, 2 error. The scratch container is always removed.
- **Why:** `watch` is how you see a migration that is blocked, and who blocks it, while it happens. `drift` answers "did someone change the database by hand?" without trusting anyone's memory: the migrations are the source of truth, the scratch database is what they produce, and any difference is a finding.
- **Normalisation, so the diff is not fake:** comment lines and the random `\restrict` token lines that newer `pg_dump` prints are stripped; schema `ssf_ops` (the backfill checkpoint, tool state outside Flyway) is excluded. Limit: the dump uses `--no-owner --no-privileges`, so drift covers tables, columns, constraints and indexes, not GRANTs, owners or data.
- **Idle baseline:** `ssf watch` returned 0 rows in all three sections and `max_lock_wait_s = 0`.
- **What went wrong:** run 1 of `ssf drift` **failed** (exit 2) with the same V5 error as CI. I had migrated the scratch database in one go and forgot the lesson of SSF-7. Evidence kept in `watch-drift-baseline-run1-drift-failed.md`. After the fix (V3, backfill, rest, and `-N ssf_ops` on the scratch dump as well): `NO DRIFT`, 45 lines in each dump, in 35.7 s (my guess was 1 to 2 minutes).
- **Drill D8 and the watch test.** Expected, written first: with one session holding an `ACCESS EXCLUSIVE` lock and another waiting, `watch` lists the holder under old transactions and the waiter with `blocked_by` the holder's pid; a manual `CREATE INDEX` makes `drift` print `DRIFT FOUND` with exit 1, and after dropping it `NO DRIFT`. Actual:
  - Holder `77402` listed with `xact_age 00:00:08`; waiter `77410` listed as waiting 7.1 s on a `relation` lock with `blocked_by {77402}`; `max_lock_wait_s = 7.1`, `waiting = 1`. The waiter also appeared in the "older than 5 seconds" list, because it waits inside a transaction. I had not expected that.
  - `DRIFT FOUND`, exit 1, with the line `+CREATE INDEX idx_manual_drift_probe ON public.customers USING btree (created_at);`; after the index was dropped, `NO DRIFT`, exit 0.
  - Evidence: `docs/drills/watch-drift-drill.md`, `watch-drift-notes.md`.

### SSF-10: Drills

The drills D1 to D9 are in the next section. The work order was done in four pieces: D1, D4 and D9 on a **sandbox copy** (`ssf-sbx-*`, restored from a dump, the live lab untouched), D3 on a sandbox, and D2 on the lab after a reset of the database `ssf` only (`backups/`, volume, network and images untouched). The checkpoint commits are `bf53e04` and `2b7dece`; the final one is `bf31f2e` on branch `ssf-10-d2`.

![Lab stopped, read-only list before the reset](docs/ssf10-lab-stopped-readonly-list.png)

The screenshot shows the four `ssf-` containers had been stopped (Exited (0) 9 hours earlier), so my read-only list command stopped at `container ... is not running`. That was my mistake: I had assumed the lab was running. `ssf-db` was started (no data changes) and the list was re-run. The list was shown before the reset; I was then told to hurry and carry on, which I took as the go-ahead (there was no separate "yes").

### SSF-11: Wrap-up

- **What:** `ssf up` and `ssf down` start and remove the lab; `ssf plan` and `ssf rollback` complete the command set of the brief; `cleanup.sh` lists and, with `--yes`, deletes **only** `ssf-` items; this README; a LinkedIn post and the summary image.
- **`ssf up`:** builds missing `ssf-app` images, starts the lab with app v1 on both replicas, then applies V1 and V2 (`migrate -target=2`).
- **`ssf down`:** `docker compose down -v --remove-orphans` for the `ssf` project only.
- **`cleanup.sh`:** lists containers `ssf-*`, network `ssf-net`, volume `ssf-pgdata` and images `ssf-app:v1` to `v4`. Without `--yes` it removes nothing. It never runs `docker system prune`. It does not remove pulled images (postgres, flyway, nginx, k6), the project folder or the downloaded ZIP; those are checked by hand, one image at a time, using the pull time recorded before each pull.
- **Test** (`tests/lifecycle.sh`, expected written first, `docs/drills/lab-lifecycle.md`): `fails=0`.
  - After `ssf down`: 0 `ssf-` containers, no volume `ssf-pgdata`, no network `ssf-net`, and the 9 containers of other projects identical before and after.
  - After `ssf up` (28 s): 2,000,000 rows, both replicas on `ssf-app:v1`, proxy health 200, POST 201.
  - `ssf plan`: 7 pending migrations (V3 to V9) and `Found 0 issues in 7 files`.
  - `./cleanup.sh` without `--yes`: removed nothing (4 containers before and after) and listed only `ssf-` names.
  - Not tested separately: `ssf rollback`, an alias for `ssf switch off`, which the switch drill covers.
- The final clean-up of the project is run after this README is merged, so it is not part of the evidence here.

## Drills: expected first, real result next to it

| ID | What was done | Expected (written before the run) | Actual | Verdict |
|---|---|---|---|---|
| D1 | Naive one-transaction migration (`SET NOT NULL` plus a non-concurrent index) on a sandbox copy while k6 runs | Brief: requests stall while the lock is held, p95 and failures spike | Stall confirmed (max 3.93 s, average x23, 343 dropped iterations, 10 lock waiters); **p95 and failures did not spike** | Partly: the brief's p95 claim was not reproduced |
| D2 | Full safe sequence SSF-4 to SSF-8 under continuous load | 0 failed requests and p95 under 300 ms in every phase | Run 2: 11 of 11 phases, 0 failed, p95 18.73 to 27.29 ms. Run 1 was not continuous and proves nothing | Pass (after one invalid run) |
| D3 | `docker kill` the backfill mid-batch, restart | Resumes from the checkpoint, nothing done twice, consistency 0 | Killed at checkpoint 750,000, resumed from 750,000, 2,000,000 rows counted once, consistency 0 | Pass |
| D4 | Long transaction open on `customers`, then a migration | Gives up at `lock_timeout` (3 s), traffic unaffected, retry succeeds | Gave up, rolled back, retry succeeded in 0.009 s; traffic **not fully unaffected**: max 3.01 s, average 47.04 ms (D1's baseline was 3.2 ms), p95 intact | Pass, with one correction to the brief |
| D5 | After switching reads, flip `READ_NEW` back to false | 0 failed requests, identical data | 42,118 requests, 0 failed, snapshots identical (SSF-6) | Pass |
| D6 | Pull request with a dangerous migration | squawk fails the check, merge blocked | 4 issues, check red, merge button disabled (PR #1) | Pass (4 issues, I had expected 2) |
| D7 | Change an already applied migration file | Flyway `validate` fails and refuses to migrate | Checksum mismatch, exit code 1 (SSF-2) | Pass |
| D8 | Manual schema change in the database | `ssf drift` reports it | `DRIFT FOUND` with the index line, exit 1 (SSF-9) | Pass |
| D9 | `ssf contract` without a fresh backup, then a restore drill | Contract refuses without the backup; restore time measured | Refused on `[2/3]`; restore 5.89 s, recovery after a simulated `DROP COLUMN` 5.86 s | Pass |

### D1: why the naive way hurts, measured

The brief says p95 and failures spike. I ran it on a **sandbox copy** (a 27 MB dump of the lab restored into `ssf-sbx-db`, 2,095,940 rows, with its own app `ssf-sbx-app`), so the live lab was not touched. My own load script is a closed model (20 users that wait for their response), and a closed model slows itself down during a stall and hides it. I therefore added `tests/k6/load-open.js`, an **open model** at 200 iterations per second, and took a 20 s baseline first.

- Baseline (no migration): 5,205 requests, 0 failed, p95 5.32 ms, average 3.2 ms, max 38.24 ms.
- The naive transaction: `SET NOT NULL` 161.448 ms (a full scan), non-concurrent `CREATE INDEX` **3,746.182 ms**, commit 1.641 ms; 4.02 s wall.
- During the 60 s run: 15,230 requests, **0 failed, p95 11.46 ms**, average **73.97 ms**, **max 3.93 s**, 343 dropped iterations, peak 10 lock waiters (7 samples above 0).

My prediction that p95 would go above 300 ms was wrong; my doubt that failures would stay at 0 was right. What spiked is the average, the maximum, dropped iterations and lock waiters. My reasoning (not measured separately): a non-concurrent `CREATE INDEX` blocks writes but not reads, and only about 30% of the iterations are POSTs, so about 230 requests (1.5% of 15,230) stalled, below the 5% that decides p95. **A p95 alone can hide a stall; look at max, dropped iterations and lock waits.** p99 was not measured. Evidence: `docs/drills/D1-naive-migration.md`.

### D2: the full safe sequence under continuous load

Phases: baseline on v1, V3 expand, roll v2, backfill, roll v3, switch on, V4 to V7, V8 and roll v4, a 10 minute bake, the contract (V9). A script (`tests/d2-full-sequence.sh`) resets the database `ssf` only, runs the whole sequence under one continuous k6 run, writes a timestamp for every phase, and `tests/d2-report.py` splits the k6 JSON output by phase.

**Run 1 (not valid, kept).** The whole run looked excellent (341,770 requests, 0 failed, p95 19.04 ms), but the per-phase report showed 0 requests for every phase after the backfill. The backfill took 1,385.9 s in 6,581 batches (about 401 expected) and only finished at the moment the 1,500 s of k6 ended. So roll v3, switch on, V4 to V7, V8 and the roll to v4, the bake and the contract all ran **without load**. The report printed FAIL for those phases; it really meant no data. Cause: the backfill loop never finishes while new rows keep arriving. The fix: stop at the largest id seen at start. SSF-5 had shown the same pattern and I had misread it as "wasteful". Files: `docs/drills/D2-run1-not-continuous.md`, `docs/results/run1-d2-*`.

**Run 2 (valid).** k6 ran 1,200 s and was still running when the contract finished. Per phase:

| Phase | Window | Requests | Failed | p95 (ms) | Max (ms) |
|---|---|---|---|---|---|
| P0 baseline v1 | 60 s | 13,640 | 0 | 18.73 | 81 |
| P1 expand V3 | 19 s | 4,402 | 0 | 23.99 | 76 |
| P2 roll v2 | 33 s | 6,919 | 0 | 25.82 | 1,098 |
| P3 backfill (5,000 / 200 ms) | 123 s | 27,933 | 0 | 19.37 | 81 |
| P4 roll v3 (`READ_NEW=false`) | 28 s | 5,911 | 0 | 26.89 | 1,093 |
| P5 switch on (`READ_NEW=true`) | 34 s | 7,304 | 0 | 25.81 | 1,094 |
| P6 constraints and index (V4 to V7) | 48 s | 10,963 | 0 | 22.52 | 70 |
| P7 V8 and roll v4 | 22 s | 4,541 | 0 | 27.29 | 1,115 |
| P8 bake window | 615 s | 139,251 | 0 | 20.39 | 153 |
| P9 backup, approve, contract | 15 s | 3,449 | 0 | 23.95 | 69 |
| P10 after contract | 202 s | 45,455 | 0 | 21.31 | 91 |

`ALL PHASES PASS: True`. Whole run: **269,768 requests, 0 failed, average 11.23 ms, p95 21.01 ms, max 1.11 s.**

- The backfill: 402 batches, 0 pauses, 120.3 s, and it finished by itself under load. (My estimate was 80 to 100 s; it was a bit slower.)
- Migration execution times under this load: V3 0.023 s, V4 0.036 s, V5 1.058 s, V6 0.028 s, **V7 14.191 s** (inside the 60 s `statement_timeout`), V8 0.027 s, V9 0.043 s. The seed (V2) took 10.739 s.
- The contract: the three guards were OK (replicas on v4 for 642 s and 632 s, a 37 MB backup in 10 s, approval present).
- `lock_waiters` was 0 in all 1,644 samples; peak connections 16.
- End state: `full_name` gone, 2,062,288 rows with 0 NULL `first_name` or `last_name`, V1 to V9 all Success, both replicas on v4, `ssf drift` says `NO DRIFT`.
- The refusals of the contract guard were already shown in SSF-8 and D9, so only the success path was run here.

Evidence: `docs/drills/D2-full-sequence.md`, `docs/results/d2-phase-report.txt`, `d2-phases.txt`, `d2-backfill.log`, `d2-lock-sampler.txt`, `d2-k6-summary.txt`. (The raw per-request k6 output is large and is not committed.)

### D3: kill the backfill in the middle of a batch

Run on a sandbox (`ssf-sbx-*`) with V1 to V3 applied and 2,000,000 rows to backfill. **Deviation, on purpose:** batches of 250,000 instead of 5,000. By my estimate (294.8 s over 1,379 iterations, minus the 200 ms pause) a 5,000-row batch lasts about 15 ms, too short to hit with `docker kill`.

- A poll waited until the batch statement was active (poll #2 at 11:20:01.126), then `docker kill` returned 187 ms later; exit code **137**; no session was still running a batch 3 s later.
- After the kill: checkpoint `last_id=750000`, `rows_done=750000`, state `running`; 750,000 rows with `first_name` set, **all with `id <= last_id`**; **0 rows with `id > last_id`**. The in-flight batch was rolled back together with its checkpoint update. If it had committed before the kill, `last_id` would have been 1,000,000.
- Restart: `START resume_from_id=750000 rows_done_so_far=750000`, then 5 batches (1,250,000 rows / 250,000), `FINISHED` in 8.5 s.
- End: `rows_done=2000000` equal to the starting number of NULL rows, state `finished`, `rows_still_null=0`, consistency query 0.
- Limits: one kill only, on a sandbox, with no app traffic. The `UPDATE` has a `first_name IS NULL` guard, so redoing a batch would be harmless anyway; the proof that nothing was counted twice is `rows_done` equal to the starting count plus zero rows beyond `last_id` after the kill. Related: the pause test already showed the checkpoint surviving a removed container.

Evidence: `docs/drills/D3-kill-backfill.md`.

### D4: a long transaction in front of a migration

Sandbox again, open-model k6 at 200 iterations per second for 60 s, a long transaction (`SELECT`, then `pg_sleep(25)`) holding a lock on `customers`, and a migration `V10__d4_probe.sql` (`ADD COLUMN`) with `lock_timeout 3s`.

- Attempt 1 failed with `canceling statement due to lock timeout`; Flyway rolled it back; the column was absent and there was no history row for V10. (The command took 4.77 s wall including container and JVM start; that is not a claim about the timeout.)
- Attempt 2, after the long transaction had closed, applied V10 in **0.009 s**, `success=true`, column present.
- Traffic: 15,330 requests, **0 failed, p95 9.45 ms**, average **47.04 ms**, **max 3.01 s**, 253 dropped iterations, peak 11 lock waiters (5 samples).
- Correction to the brief: "app traffic is unaffected" is only partly true. Failures stayed at 0 and p95 held, but the average and the maximum rose clearly. My explanation (not measured): the waiting `ALTER` holds a place in the lock queue, so later queries on `customers`, reads included, queue behind it until `lock_timeout` cancels it. About 3 s x 200/s = 600 arrivals is about 4% of 15,330, below the 5% that decides p95.
- A bug in my script: the per-query breakdown of "who waited" failed with `aggregate functions are not allowed in GROUP BY`, so there is no per-query evidence of who waited. The sampler counts every lock waiter, Flyway's own `ALTER` included, so "11 means Flyway plus about 10 app queries" is a guess.
- Lesson: `lock_timeout` turns an open-ended outage into a bounded blip of about its own length; the retry belongs after the blocker is gone.

Evidence: `docs/drills/D4-long-transaction.md`.

### D9: contract without a backup, then a restore drill

- **A:** `ssf contract` with only old backups (the newest was 2,248 s old): `[2/3]` REFUSED ("limit is 900s"); `[1/3]` OK (replicas on v4 for 2,889 s and 2,880 s) and `[3/3]` OK; exit 1, "Nothing was changed"; the V9 history row (10:31:55) was unchanged.
- **B:** restore drill in a sandbox with the 37 MB dump taken before the contract: `pg_restore` **5.89 s** (exit 0); 2,082,975 rows; `full_name` present. After a simulated accidental `DROP COLUMN full_name` the column was absent; dropping and recreating the database took 0.18 s and the restore 5.45 s, **5.86 s in total**, and the column was back. My guess of 5 to 10 s was right.
- 35,435 restored rows have `full_name` NULL (rows written by app v4, which never writes it, before the dump: my explanation). Rows where `full_name` is set and differs from first/last: 0.
- The live database had 2,095,940 rows, 12,965 more than the dump. A restore over live would lose them (my reading: they were written after the dump; not checked in the sandbox).
- Limits: restore into an empty sandbox database, no traffic, a 37 MB dump. Restoring over the live lab, stopping the apps first, and whether `ssf migrate` then shows V9 pending were **not** tested.

Evidence: `docs/drills/D9-contract-restore.md`.

## Incident log: everything that went wrong, in order

I kept these on purpose. Most of the learning in this project is in this table.

| # | Where | What happened | How it was found | Fix or outcome |
|---|---|---|---|---|
| 1 | SSF-1 | `compose up --build` failed: image `ssf-app:v1` "already exists" | The build output | `build:` only on `ssf-app1`, `ssf-app2` uses the image with `pull_policy: never` |
| 2 | SSF-2 | Flyway warning about migrations in the default `sql` location | First migrate output | Explicit `-locations=filesystem:/flyway/migrations` |
| 3 | SSF-3 | squawk flagged V1 with 2 style warnings, exit 1 | Local lint | Two style rules excluded in `.squawk.toml`; locking rules stay on |
| 4 | SSF-3 | The ruleset form had no target branch and no required checks | I read the screenshot before saving | Added both; saved page was not captured, PR #1 is the proof |
| 5 | SSF-3 | I expected 2 squawk issues, got 4 | The PR check log | Recorded in D6 |
| 6 | SSF-5 | Backfill took 294.8 s, not 2 to 4 minutes, and 1,379 batches, not about 401; my connection count command had a bug; the pause path was not hit | The run output | Pause tested separately; the real cause of the batches came out in D2 run 1 (row 12) |
| 7 | SSF-7 | squawk flagged V6 (4 warnings) | Local lint | Per-statement waivers with a reason, no global rule change |
| 8 | SSF-7 | V7 failed with a lock timeout and left an INVALID index | Run 1 output | Dropped the index, diagnosed with a blocker sampler: Flyway's own idle transaction blocks `CREATE INDEX CONCURRENTLY`; fixed with `-postgresql.transactional.lock=false` |
| 9 | SSF-7 | CI red on `migrate-from-empty` and `upgrade-path`: V5 violated by rows with NULL `first_name` | PR #6 | `ssf/ci-release.sh` replays expand, backfill, rest |
| 10 | SSF-8 | The brief's V8 would have broken inserts (`full_name` is `NOT NULL`); squawk warned on V8 where I expected 0 issues | While planning, and local lint | V8 relax, V9 drop; waiver with a reason |
| 11 | SSF-9 | `ssf drift` failed (exit 2) on the same V5 error | The first run | Scratch database built in release order; `ssf_ops` excluded from both dumps |
| 12 | D2 run 1 | The backfill never finished under continuous writes, so 7 of 11 phases ran without load | The per-phase report showed 0 requests | Backfill stops at the largest id seen at start; the whole run was repeated |
| 13 | D1 | The brief's "p95 spikes" was not reproduced | The k6 summary | Documented; the story is in max, average, dropped iterations |
| 14 | D4 | A bug in my "who waited" query | The script output | Documented; no per-query claim made |
| 15 | SSF-10 | The lab containers were stopped, so my read-only list command failed | A screenshot | Started `ssf-db` and re-ran the list; no data was changed |
| 16 | Process | A stale branch: I created the docs branch before `ssf-10-d2` had become a pull request, so `main` did not yet contain D2, `cleanup.sh` and the lifecycle test | The `git log` output showed `main` at the merge of PR #10 and a warning on deleting `ssf-10-d2` | No pull request existed for it yet; this README was added on top of that branch and both go into `main` in one pull request |

### Observations I did not chase

- **Max latency near 1.1 s whenever replicas restart.** The runs with restarts (rolling replace, switch drill, contract drill, and four phases of D2) show a max of 1.07 to 1.115 s. The six runs without a restart show a max under 66 ms, and the D2 phases without restarts 153 ms or less. That is a correlation; I did not look for the cause.
- **p95 in D2 (18 to 27 ms) is higher than in the earlier loaded runs (about 10 to 11 ms),** the baseline phase included (18.73 ms). Cause not investigated.
- **`dropped_iterations` in the open-model runs** (343 in D1, 253 in D4): the load generator could not start all planned iterations; cause not verified.

## Decisions and deviations from the project brief

| # | Brief | What I did | Why |
|---|---|---|---|
| 1 | "Drop `full_name` in V8" | V8 relaxes `NOT NULL`, V9 drops the column | The app must stop writing `full_name` before the drop, and the column is `NOT NULL`; without V8 every insert of app v4 would fail |
| 2 | Two guards on `ssf contract` (fresh backup, approval) | A third guard: both replicas on v4 for the 10 minute bake window | Dropping the column with an old replica still writing it is the failure the project exists to prevent; the brief's bake window needs a check to mean anything |
| 3 | Backfill with batches of 5,000 | The same in the lab; D3 used 250,000 | A 5,000-row batch lasts about 15 ms (my estimate), too short to hit with `docker kill` |
| 4 | A resumable backfill | It stops at the largest id seen at start | Found in D2 run 1: it cannot finish under continuous writes otherwise |
| 5 | CI "migrate from empty, upgrade path, lint" | CI replays the release order (V3, backfill, rest) through `ssf/ci-release.sh` | A plain migrate of an empty database cannot pass V5; found by PR #6 |
| 6 | Commit and push after every work order | Branch, pull request, three required checks, merge | `main` is protected after SSF-3; this is the gate working on its own author |
| 7 | squawk in CI | Two style rules excluded globally; locking rules waived only per statement (V6, V8, V9), each with a reason | V1 was already applied; squawk lints files one at a time and cannot see V5 |
| 8 | Flyway migrate | `-locations` set explicitly; `-postgresql.transactional.lock=false` | Default location warning; Flyway's own transaction blocked `CREATE INDEX CONCURRENTLY` |
| 9 | k6 with 20 virtual users | Plus an open-model script (`load-open.js`, 200 iterations per second) for D1 and D4 | A closed model hides a stall in p95 |
| 10 | A `customers` table with a checkpoint for the backfill | The checkpoint is in schema `ssf_ops`, outside Flyway, excluded from the drift dumps | It is tool state, not application schema, and must not appear as drift |
| 11 | CLI commands `plan, expand, backfill, switch, contract, rollback, watch, drift, up, down` | All of them, plus `migrate`, `info`, `validate`, `roll`, `check`, `snapshot`, `backup`, `approve`, `load`. `ssf migrate` stops at V8 | V9 must only run through the guarded `ssf contract` |
| 12 | Optional: `postgres_exporter`, Prometheus, Grafana | **Not built** | The brief marks them optional; `ssf watch` and the lock samplers covered what I needed |

## What each interview question maps to

**How do you change a table schema on a live system without downtime?** Split the change into small releases that are each backward compatible with the one before: expand (add nullable columns), dual write, backfill in batches, switch reads behind a flag, add constraints in the non-blocking order, and only then contract. Here that was V3, app v2, the backfill, app v3, V4 to V7, V8 and app v4, V9, with 269,768 requests and 0 failures across all eleven phases (D2).

**What is expand/contract, and why must each release be backward compatible?** During a rolling release old and new replicas run together against one schema, and a rollback means the old code meets the newer schema. So the schema may only grow in ways old code survives (a nullable column) until nobody runs old code. SSF-4 tested exactly that: v1 against the expanded schema passes, v2 against the old schema refuses to be healthy.

**Why can a one-line `ALTER TABLE` take an outage, and how do `lock_timeout` and `statement_timeout` protect you?** A DDL statement that waits for its lock queues, and every query behind it queues too, so the blocker does not have to be the migration. D4 shows it: the migration gave up at 3 s, rolled back, and the retry took 0.009 s once the blocker was gone. The price was a 3.01 s maximum latency. `lock_timeout` makes the outage short and retryable; `statement_timeout` (60 s) stops a runaway statement. D1 shows what happens without them: a 4 second transaction.

**How do you backfill millions of rows safely?** Keyset batches, one transaction per batch that also updates a checkpoint, a pause between batches, and a self-pause on lock waits or connection count. D3 proved the restart: killed mid-batch at checkpoint 750,000, resumed from 750,000, nothing counted twice. D2 run 1 added a rule I only learned by failing: a backfill that follows `id > last` forever never finishes under writes, so it must stop at the maximum id seen at start, which is safe because newer rows come from the dual-writing app.

**How do you add `NOT NULL` or an index to a huge table without blocking writes?** `CHECK ... NOT VALID`, then `VALIDATE`, then `SET NOT NULL`, then drop the check; and `CREATE INDEX CONCURRENTLY` outside a transaction. The traps that were real here: a failed concurrent build leaves an INVALID index that must be dropped, and the migration tool's own idle transaction can block the build (SSF-7).

**How do you roll back a release that changed the schema?** In layers. Before the contract the rollback is a flag flip: `ssf switch off` is a rolling restart and the responses were identical (D5). The expand and backfill steps are additive, so old code keeps working. After the contract the way back is the `pg_dump` taken as a guard: the restore took 5.89 s here (D9), with the limits listed below.

**What do you check in CI before a migration is allowed to merge?** That a fresh database can be built, that a database at the previous release can move to the new one, and that the SQL does not take a dangerous lock. In this repo the three jobs are required checks on a protected branch. The gate stopped a dangerous file (D6) and, separately, stopped my own migrations until the CI replayed the real release order (PR #6).

**How do you detect that someone changed the database by hand?** Build the schema from the migrations in a scratch database and diff it against the live one. `ssf drift` reported a manual `CREATE INDEX` and then reported no drift once it was dropped (D8). Limits: it compares structure, not grants, owners or data.

## Limits: what was not tested or not proven

- Everything ran on one laptop, and k6 ran on the same machine as the stack, so the latencies are comparative, not production numbers.
- D3 killed the backfill once, on a sandbox, with 250,000-row batches and no app traffic.
- D9's restore was into an empty sandbox database with no traffic. A restore over the live lab, stopping the apps first, and what `ssf migrate` then reports were not tested. The 12,965-row difference between the live database and the dump is a reading, not a measurement.
- The stale-backup refusal in the contract drill was simulated with `touch -d`, not a real 15 minute wait.
- `ssf rollback` is an alias of `ssf switch off` and was not run separately.
- The snapshot comparison covers 500 ids; the whole-table check is the consistency query.
- squawk waivers are only as good as the person who reviews them; the three waived statements are the ones that squawk cannot judge from one file.
- The 1.1 s maximum latency at replica restarts, the higher p95 in D2, and the dropped iterations of the open-model runs were observed and not investigated.
- The saved ruleset page was not screenshotted, and only PR #1 and PR #6 have CI screenshots. For the other pull requests the evidence is the merge commits in `git log` and my own report that the checks were green.
- The Python base image tag and the newest `actions/checkout` version were not confirmed by search.
- The lock thresholds of the backfill (0 lock waiters, 60 connections) are my choices.

## Clean-up (this project only)

Everything created for this project is prefixed `ssf-`, so a clean-up cannot touch anything else.

1. `./cleanup.sh` (no flag) is read-only: it prints the `ssf-` containers, the network `ssf-net`, the volume `ssf-pgdata` and the images `ssf-app:v1` to `v4`.
2. `./cleanup.sh --yes` removes exactly those items. It never runs `docker system prune`.
3. Pulled images (`postgres:16`, `flyway/flyway:13.13.0`, `nginx:1.30-alpine`, `grafana/k6:2.4.0`) and the squawk package cache are checked **by hand**: before removing an image, look at when it was pulled (the image lists saved in `docs/tmp/` before each pull show what was already there) and at whether anything else uses it. An image is removed only if it was pulled for this project and nothing else uses it.
4. The project folder, the downloaded ZIP and any tool installed only for this project go last, after reading the list.

## Evidence index

### Screenshots (`docs/`)

| File | What it shows |
|---|---|
| `shift-safe-summary.png` | One-page summary of the project |
| `ssf1-v1-lab-test.png` | SSF-1: v1 service through the proxy, metrics, non-root, healthy containers |
| `ssf2-flyway-baseline.png` | SSF-2: V1 and V2 applied in 6.889 s, 2,000,000 rows |
| `ssf3-squawk-local-baseline.png` | SSF-3: first local squawk run, 2 style warnings on V1 |
| `ssf3-actions-green-main.png` | SSF-3: first CI run, three jobs green |
| `ssf3-ruleset-form-unsaved-1.png`, `-2.png` | SSF-3: the ruleset form **before it was saved** (no target, no checks yet); not proof of the saved rule |
| `ssf3-d6-pr-blocked.png` | D6: PR #1, `squawk-lint` red, three checks Required, merge disabled |
| `ssf3-d6-squawk-log-1.png`, `-2.png` | D6: the squawk log, 4 issues, exit code 1 |
| `ssf3-repo-after-pr1-merge.png` | D6: the repository after the fixed PR #1 was merged |
| `ssf6-merge-verify-pr5.png` | SSF-6: PR #5 merged, README ticked |
| `ssf7-ci-v5-fail-empty.png`, `ssf7-ci-v5-fail-upgrade.png` | SSF-7: CI failing at V5 |
| `ssf7-pr6-all-green.png` | SSF-7: PR #6 with all three required checks green after the CI fix |
| `ssf10-lab-stopped-readonly-list.png` | SSF-10: lab stopped, my read-only list command failed (incident 15) |

### Written drill reports (`docs/drills/`)

`D1-naive-migration.md`, `D2-full-sequence.md`, `D2-run1-not-continuous.md`, `D3-kill-backfill.md`, `D4-long-transaction.md`, `D6-dangerous-pr.md`, `D7-checksum.md`, `D9-contract-restore.md`, `compat-tests.md`, `rollout-v1-v2.md`, `backfill-run.md`, `backfill-pause-test.md`, `switch-reads.md`, `constraints-notes.md`, `constraints-run1-v7-failed.md`, `constraints-v7-diagnosis.md`, `constraints-v7-fixed.md`, `contract.md`, `contract-notes.md`, `contract-refusal-1.md`, `watch-drift-baseline-run1-drift-failed.md`, `watch-drift-baseline.md`, `watch-drift-drill.md`, `watch-drift-notes.md`, `lab-lifecycle.md`. The running log of failed attempts is `docs/build-log.md`, and the SSF-4 design notes are in `docs/ssf4-notes.md`.

### Raw results (`docs/results/`)

k6 summaries (`*.json`, `*-k6.txt`), lock-wait samplers (`*-lock-sampler.txt`), the V7 blocker captures (`v7-blockers.txt`, `v7-blockers-fixed.txt`), the four read-switch snapshots (`s0-v2` to `s3-after-off`), the D2 per-phase files (`d2-*`, and `run1-d2-*` for the invalid run), and the backfill logs.

### Pull requests and merge commits

| PR | Branch | Merge commit | Evidence of the checks |
|---|---|---|---|
| #1 | `demo/dangerous-migration` (fixed) | `758ae01` | Screenshots: red, then merged after the fix |
| #2 | `ssf-3-docs` | `24d40cd` | Reported green |
| #3 | `ssf-4-expand` | `8d5bc63` | Reported green |
| #4 | `ssf-5-backfill` | `c9078ae` | Reported green |
| #5 | `ssf-6-read-switch` | `70b6c02` | Reported green |
| #6 | `ssf-7-constraints` | `1b1b067` | Screenshots: red at `d755e99`, green at `6802c9c` |
| #7 | `ssf-8-contract` | `e4e5cdf` | Reported green |
| #8 | `ssf-9-watch-drift` | `440c0ee` | Reported green |
| #9 | `ssf-10-drills` | `1eda066` | Reported green |
| #10 | `ssf-10-d2-d3` | `8fb7fc6` | Reported green |
| next | `ssf-10-d2` | this pull request, which also carries this README | Not known when this was written |

Work-order commits: `docs: initial README` (SSF-0), `feat: orders service v1 and compose lab` (SSF-1), `feat: flyway baseline and ssf migrate` (SSF-2), `ci: migration gate workflow` and `ci: migration gate` (SSF-3), `feat: expand phase and app v2` (SSF-4), `feat: batched resumable backfill` (SSF-5), `feat: read switch with consistency check` (SSF-6), `feat: safe constraints and concurrent index` and `ci: run expand, backfill, then the rest in CI` (SSF-7), `feat: guarded contract phase` (SSF-8), `feat: watch and drift tools` (SSF-9), `test: migration drills with evidence` (SSF-10), `docs: final documentation` (SSF-11).

## Roadmap

- [x] SSF-0 Repository and README
- [x] SSF-1 Orders service v1 and the lab
- [x] SSF-2 Migration baseline (Flyway, lock_timeout, statement_timeout)
- [x] SSF-3 CI gate for migrations (squawk)
- [x] SSF-4 Expand and dual write (app v2)
- [x] SSF-5 Resumable backfill
- [x] SSF-6 Switch reads and prove consistency (app v3)
- [x] SSF-7 Constraints and index the safe way
- [x] SSF-8 Contract with a guard
- [x] SSF-9 Watch and drift tools
- [x] SSF-10 Drills (D1 to D9) with evidence
- [x] SSF-11 Wrap-up, final docs (the project clean-up runs after this README is merged)

## License

MIT
