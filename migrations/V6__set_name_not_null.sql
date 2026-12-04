SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- step 3 of 3: PostgreSQL 12+ skips the full scan because the validated CHECK (V5) already proves it.
-- squawk lints each file alone and cannot see V4/V5, so the next statements carry reviewed waivers.
-- squawk-ignore adding-not-nullable-field
ALTER TABLE customers ALTER COLUMN first_name SET NOT NULL;
-- squawk-ignore adding-not-nullable-field
ALTER TABLE customers ALTER COLUMN last_name SET NOT NULL;
-- the helper CHECKs are redundant once the columns are NOT NULL
-- squawk-ignore ban-drop-constraint
ALTER TABLE customers DROP CONSTRAINT customers_first_name_not_null;
-- squawk-ignore ban-drop-constraint
ALTER TABLE customers DROP CONSTRAINT customers_last_name_not_null;
