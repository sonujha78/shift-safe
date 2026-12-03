INSERT INTO customers (full_name, email, created_at)
SELECT 'First' || g || ' Last' || g,
       'user' || g || '@example.com',
       now() - (g % 365) * interval '1 day'
FROM generate_series(1, 2000000) AS g;

ANALYZE customers;
