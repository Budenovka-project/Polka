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
