import os
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Request, Response
from pydantic import BaseModel
from psycopg_pool import ConnectionPool

VERSION = os.getenv("APP_VERSION", "v1")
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
    return {"status": "ok", "version": VERSION}


@app.get("/metrics")
def metrics():
    lines = [f'ssf_http_requests_total{{key="{k}",version="{VERSION}"}} {v}' for k, v in sorted(counters.items())]
    return Response("\n".join(lines) + "\n", media_type="text/plain")


@app.post("/customers", status_code=201)
def create_customer(c: CustomerIn):
    with pool.connection() as conn:
        row = conn.execute(
            "INSERT INTO customers (full_name, email) VALUES (%s, %s) "
            "RETURNING id, full_name, email, created_at",
            (c.full_name, c.email),
        ).fetchone()
    return {"id": row[0], "full_name": row[1], "email": row[2], "created_at": row[3].isoformat()}


@app.get("/customers/{customer_id}")
def get_customer(customer_id: int):
    with pool.connection() as conn:
        row = conn.execute(
            "SELECT id, full_name, email, created_at FROM customers WHERE id = %s",
            (customer_id,),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="not found")
    return {"id": row[0], "full_name": row[1], "email": row[2], "created_at": row[3].isoformat()}
