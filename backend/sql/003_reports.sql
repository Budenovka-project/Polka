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
