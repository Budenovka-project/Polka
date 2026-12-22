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
