SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- login lookups; CONCURRENTLY cannot run in a transaction, see V7__concurrent_email_index.sql.conf
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_customers_lower_email ON customers (lower(email));
