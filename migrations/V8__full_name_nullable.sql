SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- Last expand-type step before contract: lets app v4 stop writing full_name without insert errors.
-- Reviewed waiver: DROP NOT NULL can break readers that assume full_name is set. Release order:
-- (1) ssf switch on (v3 reads first_name/last_name), (2) this migration, (3) roll to app v4.
-- squawk-ignore ban-drop-not-null
ALTER TABLE customers ALTER COLUMN full_name DROP NOT NULL;
