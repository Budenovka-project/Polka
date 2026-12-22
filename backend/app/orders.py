import os
import secrets
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Security
from fastapi.security import APIKeyHeader
from pydantic import Field, model_validator

from .auth import Admin, Input, Seller, User
from .catalog import Limit, Offset
from .db import DB, found

router = APIRouter(tags=["Корзина и заказы"])
Text = Annotated[str, Field(min_length=1, max_length=150, pattern=r"\S")]


class DeliveryChoice(Input):
    point_id: int = Field(strict=True, gt=0, description="ID из GET /delivery-points", examples=[1])


class CartItem(Input):
    quantity: int = Field(ge=1, le=999)


class Checkout(Input):
    seller_id: int = Field(gt=0)
    address_id: int = Field(strict=True, gt=0, description="ID адреса из ответа POST /addresses")
    request_id: UUID = Field(
        description="Новый UUID для каждого заказа. При повторе используйте тот же UUID."
    )


class SellerStatus(Input):
    status: Literal["assembling", "handed_over", "cancelled"]


class DeliveryConfirmation(Input):
    status: str
    payment_received: bool = Field(default=False, strict=True)

    @model_validator(mode="after")
    def check_payment(self):
        if self.payment_received != (self.status == "delivered"):
            raise ValueError("При вручении нужно подтвердить получение оплаты")
        return self


class CarrierStatus(DeliveryConfirmation):
    status: Literal["in_transit", "delivered"]


class AdminStatus(DeliveryConfirmation):
    status: Literal["assembling", "handed_over", "in_transit", "delivered", "cancelled"]
    comment: Text


@router.get("/delivery-points", summary="Доступные адреса доставки")
def delivery_points(db: DB):
    return db.execute("SELECT id, city, street, house FROM delivery_points ORDER BY id").fetchall()


@router.post("/addresses", status_code=201, summary="Выбрать адрес доставки из списка")
def add_address(data: DeliveryChoice, user: User, db: DB):
    # Один адрес на пару покупатель/пункт, в том числе при одновременном выборе в двух вкладках.
    db.execute(
        """
        INSERT INTO addresses(user_id, point_id, city, street, house)
        SELECT %s, id, city, street, house FROM delivery_points WHERE id=%s
        ON CONFLICT (user_id, point_id) DO NOTHING
        """,
        (user["id"], data.point_id),
    )
    address = db.execute(
        "SELECT * FROM available_addresses WHERE user_id=%s AND point_id=%s",
        (user["id"], data.point_id),
    ).fetchone()
    if not address:
        raise HTTPException(422, "Выберите адрес из списка доставки")
    return address


@router.get("/addresses", summary="Ранее выбранные адреса, доступные для доставки")
def addresses(user: User, db: DB):
    return db.execute(
        "SELECT * FROM available_addresses WHERE user_id=%s ORDER BY point_id", (user["id"],)
    ).fetchall()


@router.get("/cart", summary="Моя корзина с актуальными ценами")
def cart(user: User, db: DB):
    return db.execute(
        """
        SELECT p.id AS product_id,p.seller_id,p.store_name,p.title,p.price,p.is_active,
               p.attributes,p.quantity AS available,
               ci.quantity,ci.quantity*p.price AS subtotal
        FROM cart_items ci JOIN catalog p ON p.id=ci.product_id
        WHERE ci.cart_id=%s ORDER BY p.seller_id,p.id
    """,
        (user["cart_id"],),
    ).fetchall()


def lock_cart(db, user):
    db.execute("SELECT id FROM carts WHERE id=%s FOR UPDATE", (user["cart_id"],))


@router.put("/cart/items/{product_id}", summary="Установить количество в корзине")
def put_item(product_id: int, data: CartItem, user: User, db: DB):
    lock_cart(db, user)
    item = found(
        db.execute(
            """
        SELECT seller_id, quantity FROM catalog WHERE id=%s AND is_active
    """,
            (product_id,),
        ).fetchone()
    )
    if user["seller_id"] == item["seller_id"]:
        raise HTTPException(409, "Это ваш товар")
    if item["quantity"] < data.quantity:
        raise HTTPException(409, "Недостаточно товара на складе")
    return db.execute(
        """
        INSERT INTO cart_items(cart_id,product_id,quantity) VALUES (%s,%s,%s)
        ON CONFLICT(cart_id,product_id) DO UPDATE SET quantity=excluded.quantity RETURNING *
    """,
        (user["cart_id"], product_id, data.quantity),
    ).fetchone()


@router.delete("/cart/items/{product_id}", status_code=204, summary="Убрать товар из корзины")
def remove_item(product_id: int, user: User, db: DB):
    lock_cart(db, user)
    db.execute(
        "DELETE FROM cart_items WHERE cart_id=%s AND product_id=%s", (user["cart_id"], product_id)
    )


def order_details(db, oid):
    row = found(
        db.execute(
            """
        SELECT o.id,o.seller_id,o.status,o.total_amount,o.tracking_number,o.created_at,
               p.status AS payment_status,p.paid_at,d.delivery_status,d.delivery_date,
               a.city,a.street,a.house,a.apartment
        FROM orders o JOIN payments p ON p.order_id=o.id
        JOIN deliveries d ON d.order_id=o.id JOIN addresses a ON a.id=d.address_id
        WHERE o.id=%s FOR SHARE OF o
    """,
            (oid,),
        ).fetchone()
    )
    row["items"] = db.execute(
        """
        SELECT product_id,title_at_purchase,quantity,unit_price
        FROM order_items WHERE order_id=%s ORDER BY product_id
    """,
        (oid,),
    ).fetchall()
    row["history"] = db.execute(
        """
        SELECT status,actor,changed_at FROM order_history WHERE order_id=%s ORDER BY id
    """,
        (oid,),
    ).fetchall()
    return row


@router.post("/orders", summary="Оформить товары одного магазина из корзины")
def checkout(data: Checkout, user: User, db: DB):
    oid = db.execute(
        "SELECT place_order(%s,%s,%s,%s) AS id",
        (user["id"], data.seller_id, data.address_id, data.request_id),
    ).fetchone()["id"]
    return order_details(db, oid)


@router.get("/orders", summary="Мои покупки")
def purchases(user: User, db: DB, limit: Limit = 30, offset: Offset = 0):
    return db.execute(
        """
        SELECT id,seller_id,status,total_amount,tracking_number,created_at FROM orders
        WHERE user_id=%s ORDER BY id DESC LIMIT %s OFFSET %s
    """,
        (user["id"], limit, offset),
    ).fetchall()


@router.get("/seller/orders", summary="Заказы моего магазина")
def sales(user: Seller, db: DB, limit: Limit = 30, offset: Offset = 0):
    return db.execute(
        """
        SELECT id,status,total_amount,tracking_number,created_at FROM orders
        WHERE seller_id=%s ORDER BY id DESC LIMIT %s OFFSET %s
    """,
        (user["seller_id"], limit, offset),
    ).fetchall()


@router.get(
    "/orders/{order_id}", summary="Детали для покупателя, владельца магазина и администратора"
)
def details(order_id: int, user: User, db: DB):
    found(
        db.execute(
            """
        SELECT 1 FROM orders WHERE id=%s AND (user_id=%s OR seller_id=%s OR %s)
    """,
            (order_id, user["id"], user["seller_id"], user["role"] == "admin"),
        ).fetchone()
    )
    return order_details(db, order_id)


def advance(db, oid, status, actor, uid=None, comment=None):
    db.execute("SELECT advance_order(%s,%s,%s,%s,%s)", (oid, status, actor, uid, comment))


@router.post("/orders/{order_id}/cancel", summary="Отменить покупку до передачи перевозчику")
def cancel(order_id: int, user: User, db: DB):
    found(
        db.execute(
            "SELECT 1 FROM orders WHERE id=%s AND user_id=%s", (order_id, user["id"])
        ).fetchone()
    )
    advance(db, order_id, "cancelled", "buyer", user["id"])
    return order_details(db, order_id)


@router.put("/seller/orders/{order_id}/status", summary="Собрать, передать или отменить заказ")
def seller_status(order_id: int, data: SellerStatus, user: Seller, db: DB):
    found(
        db.execute(
            "SELECT 1 FROM orders WHERE id=%s AND seller_id=%s", (order_id, user["seller_id"])
        ).fetchone()
    )
    advance(db, order_id, data.status, "seller", user["id"])
    return order_details(db, order_id)


@router.get("/track/{tracking_number}", summary="Публичная история без персональных данных")
def track(tracking_number: UUID, db: DB):
    return found(
        db.execute(
            """
        SELECT o.tracking_number,o.status,
               json_agg(json_build_object('status',h.status,'changed_at',h.changed_at)
                        ORDER BY h.id) AS history
        FROM orders o JOIN order_history h ON h.order_id=o.id
        WHERE o.tracking_number=%s GROUP BY o.id
    """,
            (tracking_number,),
        ).fetchone()
    )


def check_carrier(key: str = Security(APIKeyHeader(name="X-Carrier-Key"))):
    secret = os.environ.get("CARRIER_KEY", "")
    if not secret or not secrets.compare_digest(key.encode(), secret.encode()):
        raise HTTPException(403, "Неверный ключ службы доставки")


carrier = APIRouter(
    prefix="/carrier", tags=["Служба доставки"], dependencies=[Depends(check_carrier)]
)


@carrier.get("/shipments", summary="Активные отправления перевозчика, курсор по id")
def shipments(db: DB, after_id: int = 0, limit: Limit = 50):
    return db.execute(
        """
        SELECT o.id,o.tracking_number,o.status,o.total_amount AS amount_due,
               u.full_name,u.phone,a.city,a.street,a.house,a.apartment
        FROM orders o JOIN users u ON o.user_id=u.id
        JOIN deliveries d ON o.id=d.order_id JOIN addresses a ON a.id=d.address_id
        WHERE o.status IN ('handed_over','in_transit') AND o.id>%s ORDER BY o.id LIMIT %s
    """,
        (after_id, limit),
    ).fetchall()


@carrier.put("/shipments/{tracking_number}", summary="Подтвердить отправку или вручение с оплатой")
def carrier_status(tracking_number: UUID, data: CarrierStatus, db: DB):
    oid = found(
        db.execute("SELECT id FROM orders WHERE tracking_number=%s", (tracking_number,)).fetchone()
    )["id"]
    advance(db, oid, data.status, "carrier")
    return track(tracking_number, db)


management = APIRouter(prefix="/admin", tags=["Администратор"])


@management.get("/orders", summary="Все заказы")
def all_orders(user: Admin, db: DB, limit: Limit = 30, offset: Offset = 0):
    return db.execute(
        """
        SELECT id,user_id,seller_id,status,tracking_number,total_amount,created_at
        FROM orders ORDER BY id DESC LIMIT %s OFFSET %s
    """,
        (limit, offset),
    ).fetchall()


@management.get("/orders/{order_id}/history", summary="Журнал с комментариями и состоянием писем")
def audit(order_id: int, user: Admin, db: DB):
    return db.execute(
        """
        SELECT h.*,n.sent_at,n.attempts,n.last_error FROM order_history h
        LEFT JOIN notifications n ON n.history_id=h.id WHERE h.order_id=%s ORDER BY h.id
    """,
        (order_id,),
    ).fetchall()


@management.put("/orders/{order_id}/status", summary="Провести допустимый переход с пояснением")
def admin_update(order_id: int, data: AdminStatus, user: Admin, db: DB):
    found(db.execute("SELECT 1 FROM orders WHERE id=%s", (order_id,)).fetchone())
    advance(db, order_id, data.status, "admin", user["id"], data.comment)
    return order_details(db, order_id)
