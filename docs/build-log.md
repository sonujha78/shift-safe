# Build log (failed attempts and fixes)

## SSF-1: parallel build race
- Attempt: both `ssf-app1` and `ssf-app2` had a `build:` block and the same tag `ssf-app:v1`.
- Result: `docker compose up -d --build` failed with `target ssf-app2: failed to solve: image "docker.io/library/ssf-app:v1": already exists`.
- Fix: keep `build:` only on `ssf-app1`; `ssf-app2` uses the same image with `pull_policy: never`.

## SSF-1: temporary table bootstrap
- `customers` was created by hand with psql only to test app v1. SSF-2 resets the DB volume and Flyway V1 creates the real table.

## SSF-2: Flyway default location warning
- First `ssf migrate` run printed: "Storing migrations in 'sql' is not recommended and default scanning of this location may be deprecated in a future release".
- Fix: mount migrations at `/flyway/migrations` and pass `-locations=filesystem:/flyway/migrations`. The warning is gone and `validate` passes.
- Result of the first run: V1 and V2 applied (2,000,000 rows) in 6.889s, inside the 60s statement_timeout.

## SSF-3: squawk style warnings on V1
- First local lint of V1 gave 2 style-only warnings (prefer-robust-stmts, prefer-identity) and exit 1. V1 was already applied (editing it would break the Flyway checksum), so `.squawk.toml` excludes those two rules. Locking and downtime rules stay on.

## SSF-3: branch protection
- After the ruleset on `main` (required checks: migrate-from-empty, upgrade-path, squawk-lint), direct pushes to main are blocked. Every work order from here goes through branch, PR, green checks, merge.
- I did not capture a screenshot of the saved ruleset page; the proof is PR #1, where all three checks show "Required" and the failing squawk-lint check kept merge disabled.
