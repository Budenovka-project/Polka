-- Необязательный набор для чистой учебной БД. Сценарий повторно не добавляет записи.
-- Пользователи вымышлены, их пароли отключены. Уведомления примера не отправляются.
BEGIN;
SET LOCAL search_path = public, pg_catalog;
DO $demo$
DECLARE
    buyer bigint;
    owner_a bigint;
    owner_b bigint;
    shop_a bigint;
    shop_b bigint;
    cart bigint;
    destination bigint;
    cable bigint;
    lamp bigint;
    hub bigint;
    book bigint;
    purchase bigint;
    active_order bigint;
    cancelled_order bigint;
    fresh_order bigint;
BEGIN
    IF EXISTS (SELECT 1 FROM users) THEN
        RAISE NOTICE 'Образцы добавляются только в пустую БД';
        RETURN;
    END IF;
    INSERT INTO users(full_name, email, role, password_hash)
    SELECT full_name, email, role, replace(gen_random_uuid()::text, '-', '') || ':' || repeat('0',64)
    FROM (VALUES ('Ирина Котова','irina@example.com','buyer'),
                 ('Олег Орлов','oleg@example.com','seller'),
                 ('Анна Миронова','anna@example.com','seller')) AS demo(full_name,email,role);
    INSERT INTO carts(user_id) SELECT id FROM users;
    SELECT id INTO buyer FROM users WHERE email='irina@example.com';
    SELECT id INTO owner_a FROM users WHERE email='oleg@example.com';
    SELECT id INTO owner_b FROM users WHERE email='anna@example.com';
    SELECT id INTO cart FROM carts WHERE user_id=buyer;
    INSERT INTO sellers(user_id, store_name) VALUES (owner_a,'Технополка') RETURNING id INTO shop_a;
    INSERT INTO sellers(user_id, store_name) VALUES (owner_b,'Дом и книги') RETURNING id INTO shop_b;
    INSERT INTO addresses(user_id,point_id,city,street,house)
    SELECT buyer,id,city,street,house FROM delivery_points WHERE id=1 RETURNING id INTO destination;

    INSERT INTO products(seller_id,category_id,title,price,attributes)
    VALUES (shop_a,(SELECT id FROM categories WHERE name='Аксессуары'),
           'Кабель USB-C',490.00,'{"color":"black","length_m":2,"image_url":"/images/usb-c.webp"}') RETURNING id INTO cable;
    INSERT INTO products(seller_id,category_id,title,price,attributes)
    VALUES (shop_a,(SELECT id FROM categories WHERE name='Аксессуары'),
           'USB-концентратор',1790.00,'{"color":"silver","ports":4,"image_url":"/images/usb-hub.webp"}') RETURNING id INTO hub;
    INSERT INTO products(seller_id,category_id,title,price,attributes)
    VALUES (shop_b,(SELECT id FROM categories WHERE name='Дом'),
           'Настольная лампа',1499.90,'{"color":"white","power_w":12,"image_url":"/images/47.webp"}') RETURNING id INTO lamp;
    INSERT INTO products(seller_id,category_id,title,price,attributes)
    VALUES (shop_b,(SELECT id FROM categories WHERE name='Книги'),
           'Основы SQL',790.00,'{"pages":280,"language":"ru","image_url":"/images/sql-book.webp"}') RETURNING id INTO book;
    INSERT INTO stock(product_id,quantity) VALUES (cable,30),(hub,10),(lamp,15),(book,8);

    INSERT INTO cart_items VALUES (cart,cable,2),(cart,hub,1),(cart,lamp,1);
    purchase := place_order(buyer,shop_a,destination,gen_random_uuid());
    PERFORM advance_order(purchase,'assembling','seller',owner_a);
    PERFORM advance_order(purchase,'handed_over','seller',owner_a);
    PERFORM advance_order(purchase,'in_transit','carrier',NULL);
    PERFORM advance_order(purchase,'delivered','carrier',NULL);
    INSERT INTO reviews(user_id,product_id,score,comment)
    VALUES (buyer,cable,5,'Длины хватило для рабочего стола.'),(buyer,hub,4,'Все порты работают.');
    UPDATE products SET price=520.00 WHERE id=cable;

    active_order := place_order(buyer,shop_b,destination,gen_random_uuid());
    PERFORM advance_order(active_order,'assembling','seller',owner_b);
    PERFORM advance_order(active_order,'handed_over','seller',owner_b);
    PERFORM advance_order(active_order,'in_transit','carrier',NULL);
    INSERT INTO cart_items VALUES (cart,book,1);
    cancelled_order := place_order(buyer,shop_b,destination,gen_random_uuid());
    PERFORM advance_order(cancelled_order,'cancelled','buyer',buyer);
    INSERT INTO cart_items VALUES (cart,hub,1);
    fresh_order := place_order(buyer,shop_a,destination,gen_random_uuid());
    INSERT INTO cart_items VALUES (cart,book,1);
    -- Исключаем только учебные события из очереди реальных писем.
    DELETE FROM notifications WHERE history_id IN (
        SELECT id FROM order_history WHERE order_id IN (purchase,active_order,cancelled_order,fresh_order)
    );
END
$demo$;
COMMIT;
