-- Маркетплейс с отслеживанием заказов · PostgreSQL 16 · UTF-8
-- Создайте пустую базу marketplace и выполните файл целиком в Query Tool.
-- Повторный запуск сохраняет данные и пропускает уже применённые миграции.
BEGIN;
SET LOCAL search_path = public, pg_catalog;
SELECT pg_advisory_xact_lock(79136281);
CREATE TABLE IF NOT EXISTS schema_migrations (
    filename text PRIMARY KEY, checksum text NOT NULL,
    applied_at timestamptz NOT NULL DEFAULT now()
);

-- 001_market.sql
DO $migration$
BEGIN
    IF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='001_market.sql') THEN
        IF NOT EXISTS (SELECT 1 FROM schema_migrations WHERE filename='001_market.sql'
                       AND checksum='dfc12afe0039eff24b322adf2f1e240d899777d4e833b8ccc9e34fb0ca656aa6') THEN
            RAISE EXCEPTION 'Версия 001_market.sql отличается от уже установленной';
        END IF;
        RETURN;
    END IF;

-- Основа схемы — рис. 3 на стр. 17 пособия МОБД.
CREATE TABLE users (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name text NOT NULL CHECK (btrim(full_name) <> ''),
    email text NOT NULL UNIQUE CHECK (email = lower(email)),
    phone text,
    password_hash text NOT NULL,
    role text NOT NULL DEFAULT 'buyer' CHECK (role IN ('buyer', 'seller', 'admin')),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE sessions (
    token_hash text PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES users ON DELETE CASCADE,
    expires_at timestamptz NOT NULL
);
CREATE INDEX sessions_expiry ON sessions(expires_at);

CREATE TABLE sellers (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL UNIQUE REFERENCES users ON DELETE RESTRICT,
    store_name text NOT NULL CHECK (btrim(store_name) <> ''),
    description text NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE categories (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    parent_id bigint REFERENCES categories ON DELETE RESTRICT,
    name text NOT NULL UNIQUE,
    CHECK (parent_id IS DISTINCT FROM id)
);
INSERT INTO categories(name) VALUES ('Электроника'), ('Дом'), ('Книги'), ('Одежда');
INSERT INTO categories(parent_id, name)
SELECT id, unnest(ARRAY['Смартфоны', 'Ноутбуки', 'Аксессуары'])
FROM categories WHERE name = 'Электроника';

CREATE TABLE products (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    seller_id bigint NOT NULL REFERENCES sellers ON DELETE RESTRICT,
    category_id bigint NOT NULL REFERENCES categories ON DELETE RESTRICT,
    title text NOT NULL CHECK (btrim(title) <> ''),
    description text NOT NULL DEFAULT '',
    price numeric(12,2) NOT NULL CHECK (price > 0),
    is_active boolean NOT NULL DEFAULT true,
    attributes jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(attributes) = 'object'),
    rating numeric(3,2) CHECK (rating BETWEEN 1 AND 5),
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX products_seller ON products(seller_id, id);
CREATE INDEX products_category_price ON products(category_id, price) WHERE is_active;
CREATE INDEX products_attrs ON products USING gin(attributes);
CREATE TABLE stock (
    product_id bigint PRIMARY KEY REFERENCES products ON DELETE CASCADE,
    quantity bigint NOT NULL CHECK (quantity >= 0),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE carts (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL UNIQUE REFERENCES users ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE cart_items (
    cart_id bigint NOT NULL REFERENCES carts ON DELETE CASCADE,
    product_id bigint NOT NULL REFERENCES products ON DELETE RESTRICT,
    quantity integer NOT NULL CHECK (quantity BETWEEN 1 AND 999),
    PRIMARY KEY(cart_id, product_id)
);
CREATE TABLE addresses (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES users ON DELETE RESTRICT,
    city text NOT NULL,
    street text NOT NULL,
    house text NOT NULL,
    apartment text
);
CREATE INDEX addresses_user ON addresses(user_id);

CREATE TYPE order_state AS ENUM
    ('created', 'assembling', 'handed_over', 'in_transit', 'delivered', 'cancelled');

CREATE TABLE orders (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES users ON DELETE RESTRICT,
    seller_id bigint NOT NULL REFERENCES sellers ON DELETE RESTRICT,
    status order_state NOT NULL DEFAULT 'created',
    total_amount numeric(20,2) NOT NULL CHECK (total_amount > 0),
    tracking_number uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
    request_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(user_id, request_id)
);
CREATE INDEX orders_buyer ON orders(user_id, id DESC);
CREATE INDEX orders_seller ON orders(seller_id, id DESC);
CREATE INDEX orders_shipments ON orders(id) WHERE status IN ('handed_over', 'in_transit');

CREATE TABLE order_items (
    order_id bigint NOT NULL REFERENCES orders ON DELETE CASCADE,
    product_id bigint NOT NULL REFERENCES products ON DELETE RESTRICT,
    quantity integer NOT NULL CHECK (quantity > 0),
    unit_price numeric(12,2) NOT NULL CHECK (unit_price > 0),
    title_at_purchase text NOT NULL,
    PRIMARY KEY(order_id, product_id)
);
CREATE TABLE payments (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL UNIQUE REFERENCES orders ON DELETE RESTRICT,
    amount numeric(20,2) NOT NULL CHECK (amount > 0),
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'paid', 'cancelled')),
    paid_at timestamptz,
    CHECK ((status = 'paid') = (paid_at IS NOT NULL))
);
CREATE TABLE deliveries (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL UNIQUE REFERENCES orders ON DELETE RESTRICT,
    address_id bigint NOT NULL REFERENCES addresses ON DELETE RESTRICT,
    delivery_status text NOT NULL DEFAULT 'pending'
        CHECK (delivery_status IN ('pending', 'handed_over', 'in_transit', 'delivered', 'cancelled')),
    delivery_date timestamptz,
    CHECK ((delivery_status = 'delivered') = (delivery_date IS NOT NULL))
);
CREATE TABLE reviews (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES users ON DELETE RESTRICT,
    product_id bigint NOT NULL REFERENCES products ON DELETE RESTRICT,
    score smallint NOT NULL CHECK (score BETWEEN 1 AND 5),
    comment text NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(user_id, product_id)
);
CREATE INDEX reviews_product ON reviews(product_id, id DESC);

CREATE TABLE price_history (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id bigint NOT NULL REFERENCES products ON DELETE RESTRICT,
    old_price numeric(12,2) NOT NULL,
    new_price numeric(12,2) NOT NULL,
    changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE FUNCTION log_price() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO price_history(product_id, old_price, new_price)
    VALUES (NEW.id, OLD.price, NEW.price);
    RETURN NEW;
END $$;
CREATE TRIGGER audit_price AFTER UPDATE OF price ON products
    FOR EACH ROW WHEN (OLD.price IS DISTINCT FROM NEW.price) EXECUTE FUNCTION log_price();

CREATE FUNCTION refresh_rating() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    target bigint := coalesce(NEW.product_id, OLD.product_id);
BEGIN
    PERFORM 1 FROM products WHERE id = target FOR NO KEY UPDATE;
    UPDATE products SET rating = (SELECT avg(score) FROM reviews WHERE product_id = target)
    WHERE id = target;
    RETURN NULL;
END $$;
CREATE TRIGGER calculate_rating AFTER INSERT OR UPDATE OF score OR DELETE ON reviews
    FOR EACH ROW EXECUTE FUNCTION refresh_rating();

CREATE TABLE order_history (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL REFERENCES orders ON DELETE RESTRICT,
    status order_state NOT NULL,
    actor text NOT NULL CHECK (actor IN ('buyer','seller','carrier','admin')),
    actor_id bigint REFERENCES users ON DELETE RESTRICT,
    comment text,
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (order_id, status),
    CHECK ((actor = 'carrier') = (actor_id IS NULL)),
    CHECK (actor <> 'admin' OR coalesce(btrim(comment), '') <> '')
);
CREATE INDEX history_order ON order_history(order_id, id);
-- Запись задания и смена статуса всегда фиксируются вместе.
CREATE TABLE notifications (
    history_id bigint PRIMARY KEY REFERENCES order_history ON DELETE RESTRICT,
    published_at timestamptz,
    sent_at timestamptz,
    attempts integer NOT NULL DEFAULT 0,
    available_at timestamptz NOT NULL DEFAULT now(),
    last_error text
);
CREATE INDEX notifications_ready ON notifications(available_at, history_id)
    WHERE sent_at IS NULL AND published_at IS NULL;

CREATE FUNCTION queue_notification() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO notifications(history_id) VALUES (NEW.id);
    RETURN NEW;
END $$;
CREATE TRIGGER notify_order AFTER INSERT ON order_history
    FOR EACH ROW EXECUTE FUNCTION queue_notification();

CREATE VIEW catalog AS
SELECT p.*, c.name AS category_name, s.store_name, st.quantity
FROM products p JOIN categories c ON c.id = p.category_id
JOIN sellers s ON s.id = p.seller_id JOIN stock st ON st.product_id = p.id;

CREATE VIEW seller_revenue AS
SELECT s.id AS seller_id, s.store_name, count(p.id) AS paid_orders,
       coalesce(sum(p.amount), 0) AS revenue
FROM sellers s LEFT JOIN orders o ON o.seller_id = s.id
LEFT JOIN payments p ON p.order_id = o.id AND p.status = 'paid'
GROUP BY s.id;

    INSERT INTO schema_migrations(filename,checksum)
    VALUES ('001_market.sql', 'dfc12afe0039eff24b322adf2f1e240d899777d4e833b8ccc9e34fb0ca656aa6');
END
$migration$;

-- 002_orders.sql
DO $migration$
BEGIN
    IF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='002_orders.sql') THEN
        IF NOT EXISTS (SELECT 1 FROM schema_migrations WHERE filename='002_orders.sql'
                       AND checksum='08b5fda31357c8ece4c52db933ecb7c67b11b7aa72f1965f4f616544ace7ec92') THEN
            RAISE EXCEPTION 'Версия 002_orders.sql отличается от уже установленной';
        END IF;
        RETURN;
    END IF;

-- Все изменения корзины сначала блокируют одну и ту же строку carts.
-- При повторе запроса проверяем исходные параметры до чтения новой корзины.
CREATE FUNCTION place_order(buyer bigint, shop bigint, destination bigint, request_key uuid)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    cart bigint;
    result_id bigint;
    item record;
    total numeric(20,2) := 0;
BEGIN
    SELECT id INTO STRICT cart FROM carts WHERE user_id = buyer FOR UPDATE;
    SELECT id INTO result_id FROM orders WHERE user_id = buyer AND request_id = request_key;
    IF FOUND THEN
        IF NOT EXISTS (
            SELECT 1 FROM orders o JOIN deliveries d ON d.order_id = o.id
            WHERE o.id = result_id AND o.seller_id = shop AND d.address_id = destination
        ) THEN
            RAISE EXCEPTION 'Этот request_id уже использован с другими параметрами';
        END IF;
        RETURN result_id;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM addresses WHERE id = destination AND user_id = buyer) THEN
        RAISE EXCEPTION 'Адрес не найден';
    END IF;
    IF EXISTS (SELECT 1 FROM sellers WHERE id = shop AND user_id = buyer) THEN
        RAISE EXCEPTION 'Покупка в собственном магазине запрещена';
    END IF;
    -- Блокируем в порядке id, чтобы две корзины с общими товарами не конфликтовали.
    FOR item IN
        SELECT p.id, p.price, p.is_active, ci.quantity
        FROM cart_items ci JOIN products p ON p.id = ci.product_id
        WHERE ci.cart_id = cart AND p.seller_id = shop
        ORDER BY p.id FOR NO KEY UPDATE OF p
    LOOP
        IF NOT item.is_active THEN
            RAISE EXCEPTION 'Товар % снят с продажи', item.id;
        END IF;
        UPDATE stock SET quantity = quantity - item.quantity, updated_at = now()
        WHERE product_id = item.id AND quantity >= item.quantity;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Недостаточно товара на складе (id=%)', item.id;
        END IF;
        total := total + item.price * item.quantity;
    END LOOP;
    IF total = 0 THEN
        RAISE EXCEPTION 'В корзине нет товаров этого магазина';
    END IF;
    INSERT INTO orders(user_id, seller_id, total_amount, request_id)
    VALUES (buyer, shop, total, request_key) RETURNING id INTO result_id;
    INSERT INTO order_items(order_id, product_id, quantity, unit_price, title_at_purchase)
    SELECT result_id, p.id, ci.quantity, p.price, p.title
    FROM cart_items ci JOIN products p ON p.id = ci.product_id
    WHERE ci.cart_id = cart AND p.seller_id = shop;
    DELETE FROM cart_items ci USING order_items oi
    WHERE ci.cart_id = cart AND ci.product_id = oi.product_id AND oi.order_id = result_id;
    INSERT INTO deliveries(order_id, address_id) VALUES (result_id, destination);
    INSERT INTO payments(order_id, amount) VALUES (result_id, total);
    INSERT INTO order_history(order_id, status, actor, actor_id)
    VALUES (result_id, 'created', 'buyer', buyer);
    RETURN result_id;
END $$;

CREATE FUNCTION advance_order(
    target bigint, new_state order_state, who text, uid bigint, reason text DEFAULT NULL
) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    current_order orders%ROWTYPE;
    item record;
BEGIN
    SELECT * INTO STRICT current_order FROM orders WHERE id = target FOR UPDATE;
    IF who = 'buyer' THEN
        IF uid IS DISTINCT FROM current_order.user_id OR new_state <> 'cancelled' THEN
            RAISE EXCEPTION 'Недоступная операция покупателя';
        END IF;
    ELSIF who = 'seller' THEN
        IF NOT EXISTS (SELECT 1 FROM sellers WHERE id = current_order.seller_id AND user_id = uid)
            OR new_state NOT IN ('assembling', 'handed_over', 'cancelled') THEN
            RAISE EXCEPTION 'Недоступная операция продавца';
        END IF;
    ELSIF who = 'carrier' THEN
        IF uid IS NOT NULL OR new_state NOT IN ('in_transit', 'delivered') THEN
            RAISE EXCEPTION 'Недоступная операция перевозчика';
        END IF;
    ELSIF who = 'admin' THEN
        IF NOT EXISTS (SELECT 1 FROM users WHERE id = uid AND role = 'admin')
            OR coalesce(btrim(reason), '') = '' THEN
            RAISE EXCEPTION 'Требуются права администратора и комментарий';
        END IF;
    ELSE
        RAISE EXCEPTION 'Неизвестный участник';
    END IF;

    -- Повтор доставки события, в том числе запоздалый, не меняет историю.
    IF current_order.status = new_state OR (who = 'carrier' AND EXISTS (
        SELECT 1 FROM order_history WHERE order_id = target AND status = new_state
    )) THEN
        RETURN;
    END IF;
    IF NOT (
        (current_order.status = 'created' AND new_state IN ('assembling','cancelled')) OR
        (current_order.status = 'assembling' AND new_state IN ('handed_over','cancelled')) OR
        (current_order.status = 'handed_over' AND new_state = 'in_transit') OR
        (current_order.status = 'in_transit' AND new_state = 'delivered')
    ) THEN
        RAISE EXCEPTION 'Недопустимый переход: % → %', current_order.status, new_state;
    END IF;

    IF new_state = 'cancelled' THEN
        FOR item IN SELECT product_id, quantity FROM order_items
                    WHERE order_id = target ORDER BY product_id
        LOOP
            UPDATE stock SET quantity = quantity + item.quantity, updated_at = now()
            WHERE product_id = item.product_id;
        END LOOP;
        UPDATE payments SET status = 'cancelled' WHERE order_id = target;
    ELSIF new_state = 'delivered' THEN
        -- Договор с перевозчиком: delivered подтверждает и вручение, и получение оплаты.
        UPDATE payments SET status = 'paid', paid_at = now() WHERE order_id = target;
    END IF;
    IF new_state <> 'assembling' THEN
        UPDATE deliveries SET delivery_status = new_state::text,
               delivery_date = CASE WHEN new_state = 'delivered' THEN now() END
        WHERE order_id = target;
    END IF;
    UPDATE orders SET status = new_state WHERE id = target;
    INSERT INTO order_history(order_id, status, actor, actor_id, comment)
    VALUES (target, new_state, who, uid, reason);
END $$;

    INSERT INTO schema_migrations(filename,checksum)
    VALUES ('002_orders.sql', '08b5fda31357c8ece4c52db933ecb7c67b11b7aa72f1965f4f616544ace7ec92');
END
$migration$;

-- 003_reports.sql
DO $migration$
BEGIN
    IF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='003_reports.sql') THEN
        IF NOT EXISTS (SELECT 1 FROM schema_migrations WHERE filename='003_reports.sql'
                       AND checksum='c9aaff4b7b1bba6f8c7b89e328375fa57216a54b121acb2c4ced681b41271418') THEN
            RAISE EXCEPTION 'Версия 003_reports.sql отличается от уже установленной';
        END IF;
        RETURN;
    END IF;

-- Выручка за полуоткрытый интервал по времени фактической оплаты.
CREATE FUNCTION revenue_for_period(shop bigint, start_at timestamptz, end_at timestamptz)
RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE amount_paid numeric;
BEGIN
    IF end_at <= start_at THEN
        RAISE EXCEPTION 'Конец периода должен быть позже начала';
    END IF;
    SELECT coalesce(sum(p.amount), 0) INTO amount_paid
    FROM payments p JOIN orders o ON o.id=p.order_id
    WHERE o.seller_id=shop AND p.status='paid'
        AND p.paid_at >= start_at AND p.paid_at < end_at;
    RETURN amount_paid;
END $$;

CREATE VIEW product_sales AS
WITH sales AS (
    SELECT p.id AS product_id, p.seller_id, p.title,
           coalesce(sum(i.quantity) FILTER (WHERE pay.status='paid'), 0) AS units_sold,
           coalesce(sum(i.quantity*i.unit_price) FILTER (WHERE pay.status='paid'), 0) AS revenue
    FROM products p LEFT JOIN order_items i ON i.product_id=p.id
    LEFT JOIN payments pay ON pay.order_id=i.order_id
    GROUP BY p.id
)
SELECT sales.*, dense_rank() OVER (PARTITION BY seller_id ORDER BY revenue DESC) AS sales_rank
FROM sales;

COMMENT ON TABLE users IS 'Учётные записи покупателей, продавцов и администраторов.';
COMMENT ON TABLE sellers IS 'Магазины. Один пользователь может владеть одним магазином.';
COMMENT ON TABLE categories IS 'Дерево категорий. У корневых узлов parent_id равен NULL.';
COMMENT ON TABLE products IS 'Карточки товаров, текущие цены и характеристики JSONB.';
COMMENT ON TABLE stock IS 'Доступный для продажи остаток в штуках.';
COMMENT ON TABLE carts IS 'Корзина пользователя. Добавление товара не резервирует остаток.';
COMMENT ON TABLE cart_items IS 'Позиции корзины. Составной ключ исключает повтор товара.';
COMMENT ON TABLE addresses IS 'Адреса покупателя. Для новых реквизитов создаётся новый адрес.';
COMMENT ON TABLE orders IS 'Заказы. Каждому заказу соответствует один магазин.';
COMMENT ON TABLE order_items IS 'Состав заказа с ценой и названием на момент оформления.';
COMMENT ON TABLE payments IS 'Расчёт при получении. Все денежные суммы указаны в рублях.';
COMMENT ON TABLE deliveries IS 'Отправление, адрес, статус и фактическое время вручения.';
COMMENT ON TABLE reviews IS 'Отзыв покупателя о товаре. Оценка от 1 до 5.';
COMMENT ON TABLE sessions IS 'Хеши временных токенов доступа к API.';
COMMENT ON TABLE price_history IS 'Журнал изменения цены. Заполняется триггером.';
COMMENT ON TABLE order_history IS 'Время, инициатор и статус каждого этапа заказа.';
COMMENT ON TABLE notifications IS 'Очередь публикации в RabbitMQ и результат доставки письма по SMTP.';
COMMENT ON COLUMN orders.request_id IS 'UUID операции покупателя для безопасного повтора заказа.';
COMMENT ON COLUMN orders.tracking_number IS 'Случайный публичный идентификатор отслеживания.';
COMMENT ON COLUMN products.rating IS 'Среднее арифметическое оценок, округлённое до двух знаков.';
COMMENT ON COLUMN deliveries.delivery_date IS 'Момент подтверждения вручения перевозчиком.';

    INSERT INTO schema_migrations(filename,checksum)
    VALUES ('003_reports.sql', 'c9aaff4b7b1bba6f8c7b89e328375fa57216a54b121acb2c4ced681b41271418');
END
$migration$;

-- 004_delivery_points.sql
DO $migration$
BEGIN
    IF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='004_delivery_points.sql') THEN
        IF NOT EXISTS (SELECT 1 FROM schema_migrations WHERE filename='004_delivery_points.sql'
                       AND checksum='24d5062e1501fb4be2e6617935b79644a62be9e32bed7a8e50e4e9c353be48d7') THEN
            RAISE EXCEPTION 'Версия 004_delivery_points.sql отличается от уже установленной';
        END IF;
        RETURN;
    END IF;

-- Общий список для витрины, профиля и API. Старые заказы хранят исходный адрес.
CREATE TABLE delivery_points (
    id smallint PRIMARY KEY CHECK (id BETWEEN 1 AND 5),
    city text NOT NULL,
    street text NOT NULL,
    house text NOT NULL,
    UNIQUE (city, street, house)
);
INSERT INTO delivery_points(id, city, street, house) VALUES
    (1, 'Москва', 'ул. Тверская', '12'),
    (2, 'Москва', 'ул. Арбат', '24'),
    (3, 'Москва', 'проспект Мира', '33'),
    (4, 'Москва', 'ул. Профсоюзная', '56'),
    (5, 'Москва', 'Ленинградский проспект', '80');

ALTER TABLE addresses
    ADD COLUMN point_id smallint REFERENCES delivery_points(id),
    ADD UNIQUE (user_id, point_id);

-- У адресов, введённых вручную до обновления, point_id остаётся NULL.
CREATE VIEW available_addresses AS
SELECT a.* FROM addresses a JOIN delivery_points p
    ON p.id = a.point_id AND p.city = a.city AND p.street = a.street AND p.house = a.house
WHERE a.apartment IS NULL;

-- Защищает также прямой вызов place_order со старым address_id.
-- Обновление статуса прежней доставки не проверяет адрес повторно.
CREATE FUNCTION check_delivery_address() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM available_addresses a JOIN orders o ON o.user_id = a.user_id
        WHERE a.id = NEW.address_id AND o.id = NEW.order_id
    ) THEN
        RAISE EXCEPTION 'Выберите адрес из списка доставки';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER require_delivery_point BEFORE INSERT OR UPDATE OF address_id, order_id ON deliveries
    FOR EACH ROW EXECUTE FUNCTION check_delivery_address();

COMMENT ON TABLE delivery_points IS 'Пять учебных адресов доставки. В приложении доступны только для чтения.';
COMMENT ON TABLE addresses IS 'Адрес, сохранённый для покупателя. Старые адреса доступны в истории заказов.';

    INSERT INTO schema_migrations(filename,checksum)
    VALUES ('004_delivery_points.sql', '24d5062e1501fb4be2e6617935b79644a62be9e32bed7a8e50e4e9c353be48d7');
END
$migration$;

-- 005_product_images.sql
DO $migration$
BEGIN
    IF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='005_product_images.sql') THEN
        IF NOT EXISTS (SELECT 1 FROM schema_migrations WHERE filename='005_product_images.sql'
                       AND checksum='4b8d40a844c6953b25d3feba14573882295cd4b26b252d86e9ff2d01ca4bceb0') THEN
            RAISE EXCEPTION 'Версия 005_product_images.sql отличается от уже установленной';
        END IF;
        RETURN;
    END IF;

-- Ранние версии проверочного сценария создавали эти товары без фотографии.
-- Сохраняем остальные характеристики и ссылки, которые продавцы задали сами.
UPDATE products p
SET attributes = p.attributes || jsonb_build_object('image_url', photo.path)
FROM sellers s, (VALUES
    ('Тестовый магазин', 'Кабель USB-C', '/images/usb-c.webp'),
    ('Тестовый магазин', 'Чехол', '/images/phone-case.webp'),
    ('Технополка', 'Кабель USB-C', '/images/usb-c.webp'),
    ('Технополка', 'USB-концентратор', '/images/usb-hub.webp'),
    ('Дом и книги', 'Основы SQL', '/images/sql-book.webp'),
    ('Дом и книги', 'Настольная лампа', '/images/47.webp')
) AS photo(store_name, title, path)
WHERE s.id = p.seller_id AND s.store_name = photo.store_name AND p.title = photo.title
    AND coalesce(btrim(p.attributes->>'image_url'), '') = '';

    INSERT INTO schema_migrations(filename,checksum)
    VALUES ('005_product_images.sql', '4b8d40a844c6953b25d3feba14573882295cd4b26b252d86e9ff2d01ca4bceb0');
END
$migration$;

COMMIT;
-- Контрольная выборка после установки.
SELECT tablename AS table_name FROM pg_tables WHERE schemaname='public' ORDER BY tablename;
