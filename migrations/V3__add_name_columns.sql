SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- expand step: nullable columns, metadata-only change (no table rewrite)
ALTER TABLE customers ADD COLUMN first_name text, ADD COLUMN last_name text;
