"""Проверка через реальный HTTP. Запускать в локальном окружении с Mailpit."""

import json
import os
from concurrent.futures import ThreadPoolExecutor
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from uuid import uuid4

URL = "http://127.0.0.1:8000"
CARRIER_KEY = os.environ["CARRIER_KEY"]


def request(method, path, data=None, token=None, expected=200, key=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    if key:
        headers["X-Carrier-Key"] = key
    body = json.dumps(data).encode() if data is not None else None
    req = Request(URL + path, data=body, method=method, headers=headers)
    try:
        response = urlopen(req, timeout=15)
    except HTTPError as err:
        response = err
    with response:
        content = response.read()
        allowed = expected if isinstance(expected, tuple) else (expected,)
        if response.status not in allowed:
            raise AssertionError(f"{method} {path} → {response.status}: {content.decode()[:400]}")
        return json.loads(content) if content else None


def account(name, phone=None):
    credentials = {"email": uuid4().hex + "@example.com", "password": uuid4().hex}
    data = {**credentials, "full_name": name}
    if phone:
        for bad in ("абв", "+7 (999) 12A-45-67", "79991234567я", "123", "++79991234567"):
            request("POST", "/auth/register", {**data, "phone": bad}, expected=422)
        data["phone"] = phone
    info = request("POST", "/auth/register", data, expected=201)
    token = info["access_token"]
    if phone:
        assert request("GET", "/me", token=token)["phone"] == "+79991234567"
    request("DELETE", "/auth/session", token=token, expected=204)
    request("GET", "/me", token=token, expected=401)
    return request("POST", "/auth/login", credentials)["access_token"]


def address(token, point):
    row = request("POST", "/addresses", {"point_id": point["id"]}, token, 201)
    assert row["point_id"] == point["id"]
    assert all(row[key] == point[key] for key in ("city", "street", "house"))
    assert row["apartment"] is None
    return row["id"]


def main():
    assert request("GET", "/health")["status"] == "ok"
    seller = account("Продавец")
    buyer = account("Покупатель", "+7 (999) 123-45-67")
    other = account("Другой покупатель")
    store = request("POST", "/sellers", {"store_name": "Тестовый магазин"}, seller, 201)["id"]
    category = next(c for c in request("GET", "/categories") if c["parent_id"] is not None)
    card = {
        "category_id": category["id"],
        "title": "Кабель USB-C",
        "price": "149.90",
        "attributes": {"color": "black", "image_url": "/images/usb-c.webp"},
    }
    product = request("POST", "/seller/products", {**card, "quantity": 5}, seller, 201)["id"]
    query = f"/products?category_id={category['parent_id']}&seller_id={store}&attributes=%7B%22color%22%3A%22black%22%7D"
    assert request("GET", query)[0]["id"] == product
    product_url = f"/products/{product}"
    item_url = f"/cart/items/{product}"
    request("PUT", item_url, {"quantity": 2}, buyer)
    points = request("GET", "/delivery-points")
    assert len(points) == len({(p["city"], p["street"], p["house"]) for p in points}) == 5
    for bad in (
        {"city": "Москва", "street": "Тестовая", "house": "7"},
        {"point_id": 999},
        {"point_id": 1, "apartment": "123"},
        {"point_id": True},
        {},
    ):
        request("POST", "/addresses", bad, buyer, 422)
    assert request("GET", "/addresses", token=buyer) == []
    buyer_address = address(buyer, points[0])
    assert address(buyer, points[0]) == buyer_address
    assert len(request("GET", "/addresses", token=buyer)) == 1
    other_address = address(other, points[-1])
    print("OK · Проверка телефона и выбор из пяти адресов", flush=True)
    order_data = {"seller_id": store, "address_id": buyer_address, "request_id": str(uuid4())}
    request("POST", "/orders", {**order_data, "address_id": other_address}, buyer, 409)
    order = request("POST", "/orders", order_data, buyer)
    assert order["status"] == "created" and float(order["total_amount"]) == 299.80
    assert all(order[key] == points[0][key] for key in ("city", "street", "house"))
    assert request("POST", "/orders", order_data, buyer)["id"] == order["id"]
    assert request("GET", product_url)["quantity"] == 3
    assert request("GET", "/cart", token=buyer) == []
    oid = order["id"]
    order_url = f"/orders/{oid}"
    status_url = f"/seller/orders/{oid}/status"
    request("GET", order_url, token=other, expected=404)
    request("GET", "/admin/orders", token=buyer, expected=403)
    request("PUT", status_url, {"status": "assembling"}, buyer, 403)
    request("PUT", status_url, {"status": "handed_over"}, seller, 409)
    request("PUT", product_url + "/review", {"score": 5}, buyer, 403)
    request("PUT", "/seller" + product_url, {**card, "price": "199.00"}, seller)
    assert float(request("GET", order_url, token=buyer)["items"][0]["unit_price"]) == 149.90
    for status in ["assembling", "handed_over"]:
        request("PUT", status_url, {"status": status}, seller)
    request("POST", order_url + "/cancel", token=buyer, expected=409)
    track = order["tracking_number"]
    shipment = "/carrier/shipments/" + track
    request("GET", "/carrier/shipments", key="invalid", expected=403)
    assert any(
        row["id"] == oid
        for row in request("GET", f"/carrier/shipments?after_id={oid - 1}", key=CARRIER_KEY)
    )
    request(
        "PUT",
        shipment,
        {"status": "delivered", "payment_received": True},
        key=CARRIER_KEY,
        expected=409,
    )
    request("PUT", shipment, {"status": "in_transit"}, key=CARRIER_KEY)
    request("PUT", shipment, {"status": "delivered"}, key=CARRIER_KEY, expected=422)
    for _ in range(2):
        request("PUT", shipment, {"status": "delivered", "payment_received": True}, key=CARRIER_KEY)
    request("PUT", shipment, {"status": "in_transit"}, key=CARRIER_KEY)
    public = request("GET", "/track/" + track)
    assert set(public) == {"tracking_number", "status", "history"}
    assert [r["status"] for r in public["history"]] == [
        "created",
        "assembling",
        "handed_over",
        "in_transit",
        "delivered",
    ]
    assert request("GET", order_url, token=buyer)["payment_status"] == "paid"
    assert float(request("GET", "/seller/revenue", token=seller)["revenue"]) == 299.80
    request("PUT", product_url + "/review", {"score": 5}, buyer)
    assert float(request("GET", product_url)["rating"]) == 5
    print("OK · Оформление, доступ, цена, трекинг, оплата, отзыв", flush=True)
    print("Трек-номер:", track, flush=True)

    # Не хватает второй позиции. Запас первой и корзина должны сохраниться.
    case = {
        **card,
        "title": "Чехол",
        "quantity": 1,
        "attributes": {"color": "black", "image_url": "/images/phone-case.webp"},
    }
    second = request("POST", "/seller/products", case, seller, 201)["id"]
    assert request("GET", product_url)["attributes"]["image_url"] == "/images/usb-c.webp"
    assert request("GET", f"/products/{second}")["attributes"]["image_url"] == "/images/phone-case.webp"
    second_item = f"/cart/items/{second}"
    request("PUT", item_url, {"quantity": 1}, buyer)
    request("PUT", second_item, {"quantity": 1}, buyer)
    request("POST", f"/seller/products/{second}/stock", {"delta": -1}, seller)
    request("POST", "/orders", {**order_data, "request_id": str(uuid4())}, buyer, 409)
    assert len(request("GET", "/cart", token=buyer)) == 2
    assert request("GET", product_url)["quantity"] == 3
    request("DELETE", second_item, token=buyer, expected=204)
    new = request("POST", "/orders", {**order_data, "request_id": str(uuid4())}, buyer)
    for _ in range(2):
        cancelled = request("POST", f"/orders/{new['id']}/cancel", token=buyer)
        assert cancelled["payment_status"] == "cancelled"
    assert request("GET", product_url)["quantity"] == 3
    print("OK · Откат и однократный возврат остатка", flush=True)

    # Две независимые покупки последнего экземпляра.
    request("POST", f"/seller/products/{second}/stock", {"delta": 1}, seller)

    def purchase(pair):
        token, aid = pair
        return request(
            "POST",
            "/orders",
            {"seller_id": store, "address_id": aid, "request_id": str(uuid4())},
            token,
            expected=(200, 409),
        )

    for token in (other, buyer):
        request("PUT", second_item, {"quantity": 1}, token)
    with ThreadPoolExecutor(2) as pool:
        result = list(pool.map(purchase, [(buyer, buyer_address), (other, other_address)]))
    assert sum("id" in row for row in result) == 1
    assert request("GET", f"/products/{second}")["quantity"] == 0
    print("OK · При одновременной покупке остаток списан один раз", flush=True)


if __name__ == "__main__":
    main()
