import json
from decimal import Decimal
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query
from psycopg.types.json import Jsonb
from pydantic import Field

from .auth import Input, Seller, User
from .db import DB, found

router = APIRouter(tags=["Каталог и магазины"])
Limit = Annotated[int, Query(ge=1, le=100)]
Offset = Annotated[int, Query(ge=0)]


class Product(Input):
    title: str = Field(min_length=1, max_length=200, pattern=r"\S")
    description: str = Field(default="", max_length=5000)
    category_id: int = Field(gt=0)
    price: Decimal = Field(gt=0, max_digits=12, decimal_places=2)
    attributes: dict = Field(default_factory=dict)
    is_active: bool = True


class NewProduct(Product):
    quantity: int = Field(ge=0, le=1000000000)


class StockChange(Input):
    delta: int = Field(ge=-1000000000, le=1000000000)


class Review(Input):
    score: int = Field(ge=1, le=5)
    comment: str = Field(default="", max_length=3000)


@router.get("/categories", summary="Дерево категорий в виде списка с parent_id")
def categories(db: DB):
    return db.execute("SELECT * FROM categories ORDER BY id").fetchall()


@router.get("/products", summary="Поиск в каталоге с подкатегориями и фильтром JSONB")
def products(
    db: DB,
    q: str = "",
    category_id: int | None = None,
    seller_id: int | None = None,
    attributes: str = Query("{}", description='Например, {"color":"black"}'),
    limit: Limit = 30,
    offset: Offset = 0,
):
    try:
        attrs = json.loads(attributes)
    except (ValueError, RecursionError):
        raise HTTPException(422, "Неверный JSON в attributes")
    if not isinstance(attrs, dict):
        raise HTTPException(422, "attributes должен быть объектом")
    return db.execute(
        """
        WITH RECURSIVE subtree AS (
            SELECT id FROM categories WHERE id = %(category)s
            UNION
            SELECT c.id FROM categories c JOIN subtree t ON c.parent_id = t.id
        )
        SELECT * FROM catalog WHERE is_active AND title ILIKE %(query)s
            AND (%(category)s::bigint IS NULL OR category_id IN (SELECT id FROM subtree))
            AND (%(seller)s::bigint IS NULL OR seller_id = %(seller)s)
            AND attributes @> %(attrs)s
        ORDER BY id DESC LIMIT %(limit)s OFFSET %(offset)s
    """,
        {
            "category": category_id,
            "query": f"%{q}%",
            "seller": seller_id,
            "attrs": Jsonb(attrs),
            "limit": limit,
            "offset": offset,
        },
    ).fetchall()


@router.get("/products/{product_id}", summary="Открыть карточку товара")
def product(product_id: int, db: DB):
    return found(
        db.execute("SELECT * FROM catalog WHERE id=%s AND is_active", (product_id,)).fetchone()
    )


@router.get("/seller/products", summary="Все мои товары, включая скрытые")
def owned_products(user: Seller, db: DB, limit: Limit = 30, offset: Offset = 0):
    return db.execute(
        """
        SELECT * FROM catalog WHERE seller_id=%s ORDER BY id DESC LIMIT %s OFFSET %s
    """,
        (user["seller_id"], limit, offset),
    ).fetchall()


def product_fields(data):
    return (
        data.title.strip(),
        data.description,
        data.category_id,
        data.price,
        Jsonb(data.attributes),
        data.is_active,
    )


@router.post("/seller/products", status_code=201, summary="Добавить товар и остаток")
def create_product(data: NewProduct, user: Seller, db: DB):
    pid = db.execute(
        """
        INSERT INTO products(title,description,category_id,price,attributes,is_active,seller_id)
        VALUES (%s,%s,%s,%s,%s,%s,%s) RETURNING id
    """,
        (*product_fields(data), user["seller_id"]),
    ).fetchone()["id"]
    db.execute("INSERT INTO stock(product_id,quantity) VALUES (%s,%s)", (pid, data.quantity))
    return db.execute("SELECT * FROM catalog WHERE id=%s", (pid,)).fetchone()


@router.put("/seller/products/{product_id}", summary="Заменить карточку, включая видимость")
def edit_product(product_id: int, data: Product, user: Seller, db: DB):
    found(
        db.execute(
            """
        UPDATE products SET title=%s, description=%s, category_id=%s, price=%s,
               attributes=%s, is_active=%s WHERE id=%s AND seller_id=%s RETURNING id
    """,
            (*product_fields(data), product_id, user["seller_id"]),
        ).fetchone()
    )
    return db.execute("SELECT * FROM catalog WHERE id=%s", (product_id,)).fetchone()


@router.post("/seller/products/{product_id}/stock", summary="Добавить или списать единицы товара")
def stock(product_id: int, data: StockChange, user: Seller, db: DB):
    return found(
        db.execute(
            """
        UPDATE stock st SET quantity=st.quantity+%s, updated_at=now() FROM products p
        WHERE st.product_id=p.id AND p.id=%s AND p.seller_id=%s RETURNING st.*
    """,
            (data.delta, product_id, user["seller_id"]),
        ).fetchone()
    )


@router.get("/seller/revenue", summary="Сумма оплаченных заказов магазина")
def revenue(user: Seller, db: DB):
    return db.execute(
        "SELECT * FROM seller_revenue WHERE seller_id=%s", (user["seller_id"],)
    ).fetchone()


@router.put("/products/{product_id}/review", summary="Оставить или изменить отзыв после доставки")
def review(product_id: int, data: Review, user: User, db: DB):
    bought = db.execute(
        """
        SELECT 1 FROM orders o JOIN order_items i ON o.id=i.order_id
        WHERE o.user_id=%s AND i.product_id=%s AND o.status='delivered' LIMIT 1
    """,
        (user["id"], product_id),
    ).fetchone()
    if not bought:
        raise HTTPException(403, "Отзыв доступен после получения товара")
    return db.execute(
        """
        INSERT INTO reviews(user_id,product_id,score,comment) VALUES (%s,%s,%s,%s)
        ON CONFLICT(user_id,product_id) DO UPDATE SET score=excluded.score, comment=excluded.comment
        RETURNING *
    """,
        (user["id"], product_id, data.score, data.comment),
    ).fetchone()


@router.get("/products/{product_id}/reviews", summary="Список отзывов")
def reviews(product_id: int, db: DB, limit: Limit = 30, offset: Offset = 0):
    return db.execute(
        """
        SELECT id,score,comment,created_at FROM reviews WHERE product_id=%s
        ORDER BY id DESC LIMIT %s OFFSET %s
    """,
        (product_id, limit, offset),
    ).fetchall()
