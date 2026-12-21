"""Стартовая витрина для новой учебной установки, включается через SEED_CATALOG."""

import os
import secrets

from psycopg.types.json import Jsonb
from pydantic import SecretStr

from .auth import hash_password

# Код фотографии, категория, название, цена, прежняя цена, описание.
PRODUCTS = [
    (
        "106_2",
        "Электроника",
        "Умные часы Apple Watch Series 4",
        16990,
        19990,
        "Часы с металлическим ремешком, датчиком пульса и уведомлениями со смартфона.",
    ),
    (
        "90_4",
        "Обувь",
        "Кроссовки Puma Future Rider",
        8490,
        9990,
        "Лёгкая повседневная модель с текстильным верхом. Размер 42.",
    ),
    (
        "10",
        "Красота",
        "Парфюмерная вода Gucci Bloom",
        7890,
        None,
        "Цветочный аромат с нотами жасмина и туберозы. Флакон 50 мл.",
    ),
    (
        "103",
        "Электроника",
        "Умная колонка HomePod mini",
        11490,
        13990,
        "Компактная акустическая система с голосовым управлением. Цвет — серый космос.",
    ),
    (
        "175",
        "Аксессуары",
        "Городской рюкзак, молочный",
        3590,
        None,
        "Рюкзак из экокожи с регулируемыми лямками и внутренним карманом.",
    ),
    (
        "101",
        "Электроника",
        "Наушники Apple AirPods Max",
        49990,
        59990,
        "Полноразмерные беспроводные наушники с активным шумоподавлением. Цвет — серебристый.",
    ),
    (
        "78_2",
        "Ноутбуки",
        "Ноутбук MacBook Pro 14″",
        154990,
        None,
        "Ноутбук с дисплеем Liquid Retina XDR, 16 ГБ оперативной памяти и накопителем 512 ГБ.",
    ),
    (
        "46",
        "Дом",
        "Комнатное растение в кашпо",
        1390,
        None,
        "Зелёное растение в матовом круглом кашпо для дома или офиса.",
    ),
    (
        "155",
        "Аксессуары",
        "Солнцезащитные очки Aviator",
        2690,
        3290,
        "Модель в тонкой металлической оправе с градиентными линзами.",
    ),
    (
        "140",
        "Спорт",
        "Баскетбольный мяч, размер 7",
        2190,
        None,
        "Мяч с рельефной поверхностью для игры в зале и на улице.",
    ),
    (
        "123",
        "Смартфоны",
        "Apple iPhone 13 Pro, 128 ГБ",
        54990,
        None,
        "Смартфон с экраном 6,1 дюйма и тремя камерами. Цвет — небесно-голубой.",
    ),
    (
        "14",
        "Дом",
        "Кресло Knoll Executive",
        18990,
        22490,
        "Рабочее кресло с яркой тканевой обивкой и поворотным основанием.",
    ),
    (
        "7",
        "Красота",
        "Парфюмерная вода Coco Noir",
        10990,
        None,
        "Древесно-цветочный аромат в чёрном стеклянном флаконе. Объём 50 мл.",
    ),
    (
        "88_2",
        "Обувь",
        "Кроссовки Nike Air Jordan 1",
        12990,
        15990,
        "Высокие кроссовки в красно-чёрной расцветке. Размер 43.",
    ),
    (
        "159",
        "Электроника",
        "Планшет Apple iPad mini",
        41990,
        None,
        "Компактный планшет с дисплеем 8,3 дюйма, Wi-Fi и 64 ГБ памяти.",
    ),
    (
        "174",
        "Аксессуары",
        "Сумка шопер, голубая",
        5990,
        None,
        "Вместительная сумка с двумя ручками и застёжкой на молнии.",
    ),
    (
        "152",
        "Спорт",
        "Теннисная ракетка",
        4490,
        5290,
        "Лёгкая ракетка для регулярных тренировок на корте.",
    ),
    (
        "47",
        "Дом",
        "Настольная лампа с абажуром",
        3890,
        None,
        "Декоративная лампа с металлическим основанием и тканевым абажуром.",
    ),
    (
        "100",
        "Электроника",
        "Наушники Apple AirPods",
        11990,
        None,
        "Беспроводные наушники с зарядным футляром. Цвет — белый.",
    ),
    (
        "94",
        "Аксессуары",
        "Часы Longines Master Collection",
        169990,
        None,
        "Механические наручные часы со стальным браслетом и чёрным циферблатом.",
    ),
]


def seed_catalog(conn):
    if (
        conn.execute("SELECT 1 FROM users LIMIT 1").fetchone()
        or conn.execute("SELECT 1 FROM products LIMIT 1").fetchone()
    ):
        return
    password = SecretStr(os.environ["DEMO_SELLER_PASSWORD"])
    if len(password.get_secret_value()) < 8:
        raise RuntimeError("Задайте DEMO_SELLER_PASSWORD или отключите SEED_CATALOG")
    owner = conn.execute(
        """INSERT INTO users(full_name,email,password_hash,role)
           VALUES ('Витрина Полки','seller@example.com',%s,'seller') RETURNING id""",
        (hash_password(password, secrets.token_bytes(16)),),
    ).fetchone()["id"]
    conn.execute("INSERT INTO carts(user_id) VALUES (%s)", (owner,))
    shop = conn.execute(
        "INSERT INTO sellers(user_id,store_name) VALUES (%s,'Полка Маркет') RETURNING id", (owner,)
    ).fetchone()["id"]
    for name in ("Обувь", "Красота", "Спорт"):
        conn.execute("INSERT INTO categories(name) VALUES (%s) ON CONFLICT DO NOTHING", (name,))
    for photo, category, title, price, previous, description in reversed(PRODUCTS):
        attrs = {"image_url": f"/images/{photo}.webp"}
        if previous:
            attrs["old_price"] = previous
        product = conn.execute(
            """INSERT INTO products(seller_id,category_id,title,price,description,attributes)
               SELECT %s,id,%s,%s,%s,%s FROM categories WHERE name=%s RETURNING id""",
            (shop, title, price, description, Jsonb(attrs), category),
        ).fetchone()["id"]
        conn.execute("INSERT INTO stock(product_id,quantity) VALUES (%s,25)", (product,))
