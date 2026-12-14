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
