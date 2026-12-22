import hashlib
import re
import secrets
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Security
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, ConfigDict, EmailStr, Field, SecretStr, field_validator

from .db import DB

router = APIRouter(tags=["Аккаунты"])


class Input(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Login(Input):
    email: EmailStr
    password: SecretStr = Field(min_length=8, max_length=128)


class Registration(Login):
    full_name: str = Field(min_length=1, max_length=150, pattern=r"\S")
    phone: str | None = Field(
        default=None,
        max_length=32,
        description="Необязательный номер из 10–15 цифр. Разрешены + в начале, пробелы, скобки и дефисы.",
        examples=["+7 (999) 123-45-67"],
    )

    @field_validator("phone")
    @classmethod
    def validate_phone(cls, value: str | None) -> str | None:
        if value is None or value == "":
            return None
        # Сначала проверяем исходную строку, чтобы не принять номер с буквами.
        number = value.strip(" ")
        pattern = r"\+?(?:[0-9]{1,3}[ -]?)?(?:\([0-9]{2,5}\)[ -]?)?[0-9]+(?:[ -][0-9]+)*"
        digits = re.sub(r"[^0-9]", "", number)
        if not re.fullmatch(pattern, number) or not 10 <= len(digits) <= 15:
            raise ValueError("Укажите 10–15 цифр, например +7 (999) 123-45-67")
        return ("+" if number.startswith("+") else "") + digits


class Store(Input):
    store_name: str = Field(min_length=1, max_length=120, pattern=r"\S")
    description: str = Field(default="", max_length=2000)


def hash_password(password, salt):
    digest = hashlib.scrypt(
        password.get_secret_value().encode(),
        salt=salt,
        n=32768,
        r=8,
        p=1,
        maxmem=64 * 1024 * 1024,
        dklen=32,
    )
    return salt.hex() + ":" + digest.hex()


def token_hash(token):
    return hashlib.sha256(token.encode()).hexdigest()


def issue_token(db, uid):
    token = secrets.token_urlsafe(32)
    db.execute("DELETE FROM sessions WHERE expires_at <= now()")
    db.execute(
        """
        INSERT INTO sessions(token_hash, user_id, expires_at)
        VALUES (%s, %s, now() + interval '24 hours')
    """,
        (token_hash(token), uid),
    )
    return {"access_token": token, "token_type": "bearer", "user_id": uid, "expires_in": 86400}


Bearer = Annotated[HTTPAuthorizationCredentials, Security(HTTPBearer())]


def current_user(db: DB, credentials: Bearer):
    row = db.execute(
        """
        SELECT u.id, u.full_name, u.email, u.phone, u.role, s.id AS seller_id, c.id AS cart_id
        FROM sessions t JOIN users u ON u.id = t.user_id
        JOIN carts c ON c.user_id = u.id LEFT JOIN sellers s ON s.user_id = u.id
        WHERE t.token_hash = %s AND t.expires_at > now()
    """,
        (token_hash(credentials.credentials),),
    ).fetchone()
    if not row:
        raise HTTPException(401, "Войдите заново")
    return row


User = Annotated[dict, Depends(current_user, scope="function")]


def seller(user: User):
    if user["seller_id"] is None:
        raise HTTPException(403, "Сначала зарегистрируйте магазин")
    return user


def admin(user: User):
    if user["role"] != "admin":
        raise HTTPException(403, "Требуются права администратора")
    return user


Seller = Annotated[dict, Depends(seller, scope="function")]
Admin = Annotated[dict, Depends(admin, scope="function")]


@router.post("/auth/register", status_code=201, summary="Создать аккаунт и получить токен")
def register(data: Registration, db: DB):
    password_hash = hash_password(data.password, secrets.token_bytes(16))
    uid = db.execute(
        """
        INSERT INTO users(full_name,email,phone,password_hash)
        VALUES (%s,%s,%s,%s) RETURNING id
    """,
        (data.full_name.strip(), data.email.lower(), data.phone, password_hash),
    ).fetchone()["id"]
    db.execute("INSERT INTO carts(user_id) VALUES (%s)", (uid,))
    return issue_token(db, uid)


@router.post("/auth/login", summary="Войти по почте и паролю")
def login(data: Login, db: DB):
    user = db.execute(
        "SELECT id, password_hash FROM users WHERE email = %s", (data.email.lower(),)
    ).fetchone()
    stored = user["password_hash"] if user else "00" * 16 + ":"
    salt = bytes.fromhex(stored.split(":")[0])
    if not secrets.compare_digest(hash_password(data.password, salt), stored) or not user:
        raise HTTPException(401, "Неверная почта или пароль")
    return issue_token(db, user["id"])


@router.delete("/auth/session", status_code=204, summary="Завершить текущий сеанс")
def logout(credentials: Bearer, db: DB):
    db.execute("DELETE FROM sessions WHERE token_hash = %s", (token_hash(credentials.credentials),))


@router.get("/me", summary="Посмотреть свой профиль")
def me(user: User):
    return user


@router.post("/sellers", status_code=201, summary="Открыть магазин со своего аккаунта")
def open_store(data: Store, user: User, db: DB):
    row = db.execute(
        """
        INSERT INTO sellers(user_id,store_name,description) VALUES (%s,%s,%s) RETURNING *
    """,
        (user["id"], data.store_name.strip(), data.description),
    ).fetchone()
    db.execute("UPDATE users SET role='seller' WHERE id=%s AND role='buyer'", (user["id"],))
    return row
