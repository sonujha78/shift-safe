# SSF-9 ssf drift, run 2 after fixing the scratch build order (2026-12-04T10:52:35Z)
## expected (written before the run)
- scratch build takes a few minutes (my guess: 1 to 2), then NO DRIFT with exit code 0. This is a prediction; any real difference is recorded below.
## actual
drift: building scratch database from migrations/ (V3, backfill, rest) ...
drift: schema-only dumps: from-migrations 45 lines, live 45 lines (comments stripped, schema ssf_ops excluded)
drift: NO DRIFT, live schema matches migrations

real	0m35.735s
user	0m0.144s
sys	0m0.121s
exit_code=0
drift containers cleaned up
