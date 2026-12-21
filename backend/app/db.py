import hashlib
import os
from pathlib import Path
from typing import Annotated

import psycopg
from fastapi import Depends, HTTPException
from psycopg import sql
from psycopg.rows import dict_row


def connect():
    # Адрес, база и реквизиты берутся из стандартных переменных PG*.
    return psycopg.connect(row_factory=dict_row, connect_timeout=5)


def transaction():
    with connect() as conn:
        yield conn


DB = Annotated[psycopg.Connection, Depends(transaction, scope="function")]


def found(row):
    if row is None:
        raise HTTPException(404, "Объект не найден")
    return row


def configure_runtime(conn, password):
    # В контейнере миграций работаем от владельца БД. API и обработчики
    # используют общую роль без прав на изменение структуры таблиц.
    if not conn.execute("SELECT 1 FROM pg_roles WHERE rolname='market_app'").fetchone():
        conn.execute("CREATE ROLE market_app LOGIN")
    conn.execute(sql.SQL("ALTER ROLE market_app PASSWORD {}").format(sql.Literal(password)))
    conn.execute("""
        GRANT USAGE ON SCHEMA public TO market_app;
        GRANT SELECT ON ALL TABLES IN SCHEMA public TO market_app;
        GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO market_app;
        GRANT INSERT ON users, sellers, sessions, carts, cart_items, products, stock, addresses,
              orders, order_items, payments, deliveries, reviews, price_history, order_history,
              notifications TO market_app;
        GRANT UPDATE ON users, carts, cart_items, products, stock, reviews, orders, payments,
              deliveries, notifications TO market_app;
        GRANT DELETE ON sessions, cart_items TO market_app;
    """)


def migrate():
    with connect() as conn:
        conn.execute("SELECT pg_advisory_xact_lock(79136281)")
        conn.execute("""
            CREATE TABLE IF NOT EXISTS schema_migrations (
                filename text PRIMARY KEY, checksum text NOT NULL,
                applied_at timestamptz NOT NULL DEFAULT now()
            )
        """)
        directory = Path(__file__).resolve().parents[1] / "sql"
        for path in sorted(directory.glob("*.sql")):
            source = path.read_text(encoding="utf-8")
            checksum = hashlib.sha256(source.encode()).hexdigest()
            row = conn.execute(
                "SELECT checksum FROM schema_migrations WHERE filename = %s", (path.name,)
            ).fetchone()
            if row:
                if row["checksum"] != checksum:
                    raise RuntimeError(f"Изменена применённая миграция {path.name}")
                continue
            conn.execute(source)
            conn.execute(
                "INSERT INTO schema_migrations(filename,checksum) VALUES (%s,%s)",
                (path.name, checksum),
            )
            print("Применена миграция", path.name)
        if os.getenv("SEED_CATALOG") == "1":
            from .seed import seed_catalog

            seed_catalog(conn)
        if os.getenv("APP_PASSWORD"):
            configure_runtime(conn, os.environ["APP_PASSWORD"])


if __name__ == "__main__":
    migrate()
