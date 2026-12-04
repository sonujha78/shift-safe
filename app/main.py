import os
from contextlib import asynccontextmanager

import psycopg.errors
from fastapi import FastAPI, HTTPException, Request, Response
from pydantic import BaseModel
from psycopg_pool import ConnectionPool

# One codebase, behaviour by version:
#   v1: reads/writes full_name only
#   v2: dual write (full_name + first_name + last_name), still reads full_name
#   v3: like v2, and reads first_name/last_name when READ_NEW=true
#   v4: contract-ready: never touches full_name, always reads first_name/last_name
VERSION = os.getenv("APP_VERSION", "v1")
READ_NEW = VERSION == "v4" or (VERSION == "v3" and os.getenv("READ_NEW", "false").lower() == "true")
# same composition the consistency check uses (single-word names have last_name = '')
NEW_NAME = "CASE WHEN last_name = '' THEN first_name ELSE first_name || ' ' || last_name END"
NAME_EXPR = NEW_NAME if READ_NEW else "full_name"
pool = ConnectionPool(
    os.environ["DATABASE_URL"],
    min_size=2,
    max_size=10,
    open=False,
    kwargs={"autocommit": True},
)
counters: dict[str, int] = {}


@asynccontextmanager
async def lifespan(app: FastAPI):
    pool.open()
    yield
    pool.close()


app = FastAPI(title="ssf orders service", lifespan=lifespan)


@app.middleware("http")
async def count_requests(request: Request, call_next):
    response = await call_next(request)
    key = f'{request.method}_{response.status_code}'
    counters[key] = counters.get(key, 0) + 1
    return response


class CustomerIn(BaseModel):
    full_name: str
    email: str


@app.get("/health")
def health():
    with pool.connection() as conn:
        conn.execute("SELECT 1")
        if VERSION != "v1":
            # v2+ needs the expanded schema; refuse to be healthy on the old one
            try:
                conn.execute("SELECT first_name, last_name FROM customers LIMIT 0")
            except psycopg.errors.UndefinedColumn:
                raise HTTPException(status_code=503, detail="schema not expanded")
    return {"status": "ok", "version": VERSION, "read_new": READ_NEW}


@app.get("/metrics")
def metrics():
    lines = [f'ssf_http_requests_total{{key="{k}",version="{VERSION}"}} {v}' for k, v in sorted(counters.items())]
    return Response("\n".join(lines) + "\n", media_type="text/plain")


def _out(row):
    return {"id": row[0], "full_name": row[1], "email": row[2], "created_at": row[3].isoformat()}


@app.post("/customers", status_code=201)
def create_customer(c: CustomerIn):
    with pool.connection() as conn:
        if VERSION == "v1":
            row = conn.execute(
                "INSERT INTO customers (full_name, email) VALUES (%s, %s) "
                "RETURNING id, full_name, email, created_at",
                (c.full_name, c.email),
            ).fetchone()
        elif VERSION == "v4":
            first, _, last = c.full_name.strip().partition(" ")
            row = conn.execute(
                f"INSERT INTO customers (email, first_name, last_name) VALUES (%s, %s, %s) "
                f"RETURNING id, {NEW_NAME}, email, created_at",
                (c.email, first, last),
            ).fetchone()
        else:
            first, _, last = c.full_name.strip().partition(" ")
            row = conn.execute(
                "INSERT INTO customers (full_name, email, first_name, last_name) VALUES (%s, %s, %s, %s) "
                "RETURNING id, full_name, email, created_at",
                (c.full_name, c.email, first, last),
            ).fetchone()
    return _out(row)


@app.get("/customers/{customer_id}")
def get_customer(customer_id: int):
    with pool.connection() as conn:
        row = conn.execute(
            f"SELECT id, {NAME_EXPR}, email, created_at FROM customers WHERE id = %s",
            (customer_id,),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="not found")
    return _out(row)
