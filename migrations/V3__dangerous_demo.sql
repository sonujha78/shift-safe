-- DEMO ONLY: deliberately dangerous, must be blocked by CI
CREATE INDEX idx_customers_email ON customers (email);
ALTER TABLE customers ALTER COLUMN full_name SET NOT NULL;
