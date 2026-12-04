SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- step 1 of 3 for NOT NULL: add the checks without scanning existing rows
ALTER TABLE customers ADD CONSTRAINT customers_first_name_not_null CHECK (first_name IS NOT NULL) NOT VALID;
ALTER TABLE customers ADD CONSTRAINT customers_last_name_not_null CHECK (last_name IS NOT NULL) NOT VALID;
