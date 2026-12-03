# D6 dangerous migration PR (2026-12-03)
## expected (written before the run)
squawk-lint fails and names the dangerous statements (non-concurrent CREATE INDEX, SET NOT NULL); migrate-from-empty and upgrade-path stay green because the SQL is valid; merge is blocked.
## actual
- PR #1 `demo: dangerous migration`, file `V3__dangerous_demo.sql`.
- squawk-lint FAILED after 6s: "Found 4 issues in 1 file", exit code 1.
  1. normal index creation blocks table updates (help: use `concurrently`)
  2. missing `set lock_timeout` before potentially slow share-lock operation
  3. missing `set statement_timeout` before potentially slow operations
  4. setting a column `not null` blocks reads while the table is scanned (help: nullable column + `check` constraint)
- migrate-from-empty (34s) and upgrade-path (36s) were green. Merge button was disabled; all three checks show "Required".
- Deviation from expected: I only expected issues 1 and 4. Issues 2 and 3 (timeouts) were extra. The log shows messages, not rule IDs.
## fix
Dangerous file removed; replaced by the real V3 (`ADD COLUMN first_name, last_name` nullable, with SET lock_timeout and statement_timeout at the top). Local squawk run: 0 issues.
## evidence
docs/ssf3-d6-pr-blocked.png, docs/ssf3-d6-squawk-log-1.png, docs/ssf3-d6-squawk-log-2.png
