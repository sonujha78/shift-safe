SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- step 2 of 3: scan existing rows; only a SHARE UPDATE EXCLUSIVE lock, reads and writes continue
ALTER TABLE customers VALIDATE CONSTRAINT customers_first_name_not_null;
ALTER TABLE customers VALIDATE CONSTRAINT customers_last_name_not_null;
