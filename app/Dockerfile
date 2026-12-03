FROM python:3.12-slim AS builder
WORKDIR /build
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

FROM python:3.12-slim
RUN useradd --system --uid 10001 --no-create-home ssf
COPY --from=builder /install /usr/local
WORKDIR /app
COPY main.py .
ENV PYTHONUNBUFFERED=1
ARG APP_VERSION=v1
ENV APP_VERSION=${APP_VERSION}
USER 10001
EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
