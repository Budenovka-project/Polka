"""Первый запуск: создаёт уникальные реквизиты без перезаписи существующего файла."""

import secrets
from pathlib import Path

target = Path(__file__).with_name(".env")
if target.exists():
    print("Файл .env уже существует. Используются сохранённые параметры.")
else:
    with target.open("x", encoding="utf-8") as stream:
        target.chmod(0o600)
        stream.write("FRONTEND_PORT=3000\nSEED_CATALOG=1\n")
        stream.write(f"DEMO_SELLER_PASSWORD={secrets.token_hex(12)}\n")
        for name in ["POSTGRES_PASSWORD", "APP_PASSWORD", "RABBITMQ_PASSWORD", "CARRIER_KEY"]:
            stream.write(f"{name}={secrets.token_hex(32)}\n")
        stream.write("API_PORT=8000\nDB_PORT=5433\nMAIL_PORT=8025\n")
        stream.write("SMTP_HOST=mailpit\nSMTP_PORT=1025\nSMTP_SECURITY=plain\n")
        stream.write("SMTP_FROM=orders@marketplace.local\nSMTP_USER=\nSMTP_PASSWORD=\n")
    print("Создан .env с отдельными паролями и ключом перевозчика.")
