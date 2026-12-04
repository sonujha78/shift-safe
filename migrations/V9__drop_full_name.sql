SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- CONTRACT STEP. Applied only by `ssf contract` (guards: v4 bake time, fresh pg_dump, approval file).
-- Reviewed waiver: the app (v4) no longer reads or writes full_name, and a backup is required before this runs.
-- squawk-ignore ban-drop-column
ALTER TABLE customers DROP COLUMN full_name;
