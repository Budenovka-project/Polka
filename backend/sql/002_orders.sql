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
