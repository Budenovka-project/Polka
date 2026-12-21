import os

import psycopg
from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from . import auth, catalog, orders
from .db import DB

app = FastAPI(
    title="Маркетплейс · API",
    description="Заказы, склад, доставка и уведомления. Расчёты в рублях. "
    "В Authorize укажите access_token без префикса Bearer. "
    "Для службы доставки используется отдельный X-Carrier-Key.",
    version="1.0.0",
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=os.getenv("CORS_ORIGINS", "http://localhost:5173,http://localhost:3000").split(
        ","
    ),
    allow_methods=["GET", "POST", "PUT", "DELETE"],
    allow_headers=["Authorization", "Content-Type"],
)
for router in (auth.router, catalog.router, orders.router, orders.carrier, orders.management):
    app.include_router(router)


@app.exception_handler(RequestValidationError)
async def validation_error(request: Request, exc: RequestValidationError):
    # Исключаем входные данные, в том числе пароли, из ответов об ошибках.
    return JSONResponse(
        status_code=422,
        content={"detail": [{"loc": e["loc"], "msg": e["msg"]} for e in exc.errors()]},
    )


@app.exception_handler(psycopg.errors.RaiseException)
async def order_conflict(request: Request, exc: psycopg.Error):
    return JSONResponse(status_code=409, content={"detail": exc.diag.message_primary})


@app.exception_handler(psycopg.IntegrityError)
async def conflict(request: Request, exc: psycopg.Error):
    message = "Нарушено ограничение данных"
    if isinstance(exc, psycopg.errors.UniqueViolation):
        message = "Запись уже существует"
    if isinstance(exc, psycopg.errors.ForeignKeyViolation):
        message = "Связанная запись не найдена"
    if exc.diag.constraint_name == "stock_quantity_check":
        message = "Остаток не может быть отрицательным"
    return JSONResponse(status_code=409, content={"detail": message})


@app.exception_handler(psycopg.DataError)
async def invalid(request: Request, exc: psycopg.Error):
    return JSONResponse(
        status_code=422, content={"detail": "Недопустимый формат или диапазон значения"}
    )


@app.exception_handler(psycopg.OperationalError)
async def unavailable(request: Request, exc: psycopg.Error):
    return JSONResponse(status_code=503, content={"detail": "Повторите запрос позже"})


@app.get("/health", tags=["Сервис"], summary="Проверка API и базы данных")
def health(db: DB):
    db.execute("SELECT 1 FROM orders LIMIT 1")
    return {"status": "ok"}
