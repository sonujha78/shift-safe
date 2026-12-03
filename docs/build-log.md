# Build log (failed attempts and fixes)

## SSF-1: parallel build race
- Attempt: both `ssf-app1` and `ssf-app2` had a `build:` block and the same tag `ssf-app:v1`.
- Result: `docker compose up -d --build` failed with `target ssf-app2: failed to solve: image "docker.io/library/ssf-app:v1": already exists`.
- Fix: keep `build:` only on `ssf-app1`; `ssf-app2` uses the same image with `pull_policy: never`.

## SSF-1: temporary table bootstrap
- `customers` was created by hand with psql only to test app v1. SSF-2 resets the DB volume and Flyway V1 creates the real table.
