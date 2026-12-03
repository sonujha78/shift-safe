CREATE TABLE customers (
    id         bigserial PRIMARY KEY,
    full_name  text        NOT NULL,
    email      text        NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
