"""Публикация сохранённых событий в RabbitMQ и отправка писем по SMTP."""

import logging
import os
import smtplib
import ssl
import sys
import time
from email.message import EmailMessage

import pika
import psycopg

from .db import connect

logger = logging.getLogger(__name__)
QUEUE = "order.status_changed"
LABELS = {
    "created": "Заказ оформлен",
    "assembling": "Продавец собирает заказ",
    "handed_over": "Заказ передан в доставку",
    "in_transit": "Заказ в пути",
    "delivered": "Заказ доставлен и оплачен",
    "cancelled": "Заказ отменён",
}


def send_email(event):
    tracking_number = event["tracking_number"]
    title = LABELS[event["status"]]
    message = EmailMessage()
    message["From"] = os.getenv("SMTP_FROM", "orders@marketplace.local")
    message["To"] = event["email"]
    message["Subject"] = f"Заказ №{event['order_id']} · {title}"
    message["Message-ID"] = f"<{tracking_number}.{event['id']}@marketplace.local>"
    message.set_content(
        f"{title}.\nТрек-номер: {tracking_number}\nСумма заказа: {event['total_amount']:.2f} ₽.\n"
    )
    host = os.getenv("SMTP_HOST", "mailpit")
    port = int(os.getenv("SMTP_PORT", "1025"))
    security = os.getenv("SMTP_SECURITY", "plain")
    if security not in {"starttls", "tls", "plain"}:
        raise ValueError("SMTP_SECURITY")
    if security == "tls":
        client = smtplib.SMTP_SSL(host, port, timeout=10, context=ssl.create_default_context())
    else:
        client = smtplib.SMTP(host, port, timeout=10)
    with client:
        if security == "starttls":
            client.starttls(context=ssl.create_default_context())
        if os.getenv("SMTP_USER"):
            if security == "plain":
                raise ValueError("Для авторизации SMTP требуется TLS")
            client.login(os.environ["SMTP_USER"], os.getenv("SMTP_PASSWORD", ""))
        client.send_message(message)


def publish_next(db, channel):
    # По каждому заказу публикуем только самое раннее неотправленное письмо.
    # Повтор после таймаута восстанавливает задачу и при утрате очереди брокера.
    with db.transaction():
        row = db.execute("""
            SELECT n.history_id FROM notifications n
            JOIN order_history h ON h.id=n.history_id
            WHERE n.sent_at IS NULL AND n.available_at <= now()
              AND (n.published_at IS NULL OR n.published_at < now() - interval '10 minutes')
              AND NOT EXISTS (
                SELECT 1 FROM order_history prev JOIN notifications pn ON pn.history_id=prev.id
                WHERE prev.order_id=h.order_id AND prev.id<h.id AND pn.sent_at IS NULL
              )
            ORDER BY n.history_id LIMIT 1 FOR UPDATE OF n SKIP LOCKED
        """).fetchone()
        if row is None:
            return False
        channel.basic_publish(
            exchange="",
            routing_key=QUEUE,
            body=str(row["history_id"]).encode(),
            mandatory=True,
            properties=pika.BasicProperties(delivery_mode=2, content_type="text/plain"),
        )
        db.execute(
            "UPDATE notifications SET published_at=now() WHERE history_id=%s", (row["history_id"],)
        )
        return True


def deliver(db, history_id):
    with db.transaction():
        event = db.execute(
            """
            SELECT h.id,h.status,h.order_id,u.email,o.tracking_number,o.total_amount
            FROM notifications n JOIN order_history h ON h.id=n.history_id
            JOIN orders o ON o.id=h.order_id JOIN users u ON u.id=o.user_id
            WHERE n.history_id=%s AND n.sent_at IS NULL AND n.available_at<=now()
            FOR UPDATE OF n
        """,
            (history_id,),
        ).fetchone()
        if not event:
            return
        try:
            send_email(event)
        except (smtplib.SMTPException, OSError, ValueError) as error:
            logger.warning("Событие %s: %s, запланирован повтор", history_id, type(error).__name__)
            db.execute(
                """
                UPDATE notifications SET attempts=attempts+1, last_error=%s, published_at=NULL,
                    available_at=now() + interval '5 seconds' * pow(2, least(attempts, 9))
                WHERE history_id=%s
            """,
                (type(error).__name__, history_id),
            )
        else:
            db.execute(
                """
                UPDATE notifications SET sent_at=now(), attempts=attempts+1, last_error=NULL
                WHERE history_id=%s
            """,
                (history_id,),
            )


def run(mode):
    parameters = pika.ConnectionParameters(
        host=os.getenv("RABBITMQ_HOST", "rabbitmq"),
        credentials=pika.PlainCredentials(
            os.environ["RABBITMQ_USER"], os.environ["RABBITMQ_PASSWORD"]
        ),
        heartbeat=90,
        blocked_connection_timeout=30,
    )
    connection = pika.BlockingConnection(parameters)
    try:
        channel = connection.channel()
        channel.queue_declare(queue=QUEUE, durable=True)
        with connect() as db:
            if mode == "publisher":
                channel.confirm_delivery()
                while True:
                    if not publish_next(db, channel):
                        connection.sleep(0.5)
            else:

                def receive(ch, method, properties, body):
                    deliver(db, int(body))
                    ch.basic_ack(delivery_tag=method.delivery_tag)

                channel.basic_qos(prefetch_count=1)
                channel.basic_consume(queue=QUEUE, on_message_callback=receive)
                channel.start_consuming()
    finally:
        if connection.is_open:
            connection.close()


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode not in {"publisher", "mailer"}:
        raise SystemExit("publisher | mailer")
    while True:
        try:
            run(mode)
        except (pika.exceptions.AMQPError, psycopg.Error, OSError) as exc:
            logger.warning("Обрыв соединения (%s), повтор через 3 с", type(exc).__name__)
            time.sleep(3)
