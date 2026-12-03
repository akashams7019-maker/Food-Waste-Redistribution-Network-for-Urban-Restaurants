import os
import asyncio
import hashlib
import hmac
import secrets
from datetime import datetime
from contextlib import asynccontextmanager
from urllib.parse import quote_plus

from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException, Header
import base64
import json
import time
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field
from sqlalchemy import create_engine, text
from sqlalchemy.exc import IntegrityError
from firebase_push import send_push_notification

load_dotenv(".env")

ADMIN_TOKEN_SECRET = os.getenv("ADMIN_TOKEN_SECRET")

if not ADMIN_TOKEN_SECRET:
    raise RuntimeError("ADMIN_TOKEN_SECRET is missing from backend/.env")

USER_TOKEN_SECRET = os.getenv("USER_TOKEN_SECRET")

if not USER_TOKEN_SECRET:
    raise RuntimeError("USER_TOKEN_SECRET is missing from backend/.env")

DB_USER = os.getenv("DB_USER")
DB_PASSWORD = quote_plus(os.getenv("DB_PASSWORD", ""))
DB_HOST = os.getenv("DB_HOST", "127.0.0.1")
DB_PORT = os.getenv("DB_PORT", "3306")
DB_NAME = os.getenv("DB_NAME", "food_rescue")

if not DB_USER:
    raise RuntimeError("DB_USER is missing from backend/.env")

DATABASE_URL = (
    f"mysql+pymysql://{DB_USER}:{DB_PASSWORD}"
    f"@{DB_HOST}:{DB_PORT}/{DB_NAME}"
)

engine = create_engine(
    DATABASE_URL,
    pool_pre_ping=True,
    pool_recycle=1800,
)

EXPIRY_CHECK_SECONDS = 60



# AUTOMATIC EXPIRY


def expire_old_donations(connection):
    result = connection.execute(
        text("""
            UPDATE donations
            SET status = 'Expired'
            WHERE LOWER(status) = 'available'
              AND pickup_end < NOW()
        """)
    )
    return result.rowcount


def create_notification(
    connection,
    title,
    message,
    notification_type="general",
    donation_id=None,
):
    connection.execute(
        text("""
            INSERT INTO notifications
                (donation_id, title, message, notification_type)
            VALUES
                (:donation_id, :title, :message, :notification_type)
        """),
        {
            "donation_id": donation_id,
            "title": title,
            "message": message,
            "notification_type": notification_type,
        },
    )


def log_admin_activity(connection, action, details):
    """Store an application event for the administrator activity log."""
    connection.execute(text("""
        CREATE TABLE IF NOT EXISTS admin_activity_logs (
            id BIGINT AUTO_INCREMENT PRIMARY KEY,
            action VARCHAR(100) NOT NULL,
            details TEXT NOT NULL,
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        )
    """))
    connection.execute(
        text("""
            INSERT INTO admin_activity_logs (action, details)
            VALUES (:action, :details)
        """),
        {"action": action, "details": details},
    )


def run_expiry_check():
    with engine.begin() as connection:
        expiring_soon = connection.execute(
            text("""
                SELECT d.id, d.food_name, d.pickup_end
                FROM donations d
                WHERE LOWER(d.status) = 'available'
                  AND d.pickup_end > NOW()
                  AND d.pickup_end <= DATE_ADD(NOW(), INTERVAL 2 HOUR)
                  AND NOT EXISTS (
                      SELECT 1
                      FROM notifications n
                      WHERE n.donation_id = d.id
                        AND n.notification_type = 'expiring_soon'
                  )
            """)
        ).mappings().all()

        for donation in expiring_soon:
            create_notification(
                connection,
                "Donation Expiring Soon",
                f"{donation['food_name']} (Donation ID {donation['id']}) "
                "has a pickup deadline within 2 hours.",
                "expiring_soon",
                donation["id"],
            )

        expired = connection.execute(
            text("""
                SELECT id, food_name
                FROM donations
                WHERE LOWER(status) = 'available'
                  AND pickup_end < NOW()
            """)
        ).mappings().all()

        expire_old_donations(connection)

        for donation in expired:
            create_notification(
                connection,
                "Donation Expired",
                f"{donation['food_name']} (Donation ID "
                f"{donation['id']}) has expired.",
                "expired",
                donation["id"],
            )
            log_admin_activity(
                connection,
                "Donation Expired",
                f"Donation ID {donation['id']} ({donation['food_name']}) "
                "was automatically marked as expired after its pickup deadline.",
            )

    if expired:
        print(f"Automatic expiry: {len(expired)} donation(s) expired.")


async def expiry_scheduler():
    while True:
        try:
            await asyncio.to_thread(run_expiry_check)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            print(f"Automatic expiry check failed: {exc}")

        await asyncio.sleep(EXPIRY_CHECK_SECONDS)


def ensure_pickup_pin_columns():
    """Add PIN fields safely for existing MySQL installations."""
    with engine.begin() as connection:
        columns = {
            row["Field"] for row in connection.execute(
                text("SHOW COLUMNS FROM donations")
            ).mappings().all()
        }
        if "pickup_pin" not in columns:
            connection.execute(text("ALTER TABLE donations ADD COLUMN pickup_pin VARCHAR(6) NULL"))
        if "created_by_user_id" not in columns:
            connection.execute(text("ALTER TABLE donations ADD COLUMN created_by_user_id INT NULL"))


async def lifespan(app: FastAPI):
    ensure_pickup_pin_columns()
    task = asyncio.create_task(expiry_scheduler())
    try:
        yield
    finally:
        task.cancel()
        try:
            await task
        except asyncio.CancelledError:
            pass
        engine.dispose()


app = FastAPI(
    title="Food Waste Redistribution Network",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


# --------------------------------------------------
# REQUEST MODELS
# --------------------------------------------------

class Donation(BaseModel):
    food_name: str
    quantity: str
    description: str
    pickup_start: str
    pickup_end: str
    latitude: float | None = None
    longitude: float | None = None


class EditDonationRequest(BaseModel):
    food_name: str = Field(min_length=2, max_length=150)
    quantity: str = Field(min_length=1, max_length=50)
    description: str = Field(default="", max_length=1000)


class ClaimRequest(BaseModel):
    volunteer_name: str = Field(min_length=1, max_length=100)


class PickupCompletionRequest(BaseModel):
    pickup_pin: str = Field(min_length=6, max_length=6, pattern=r"^\d{6}$")


class DonationFeedbackRequest(BaseModel):
    rating: int = Field(ge=1, le=5)
    comment: str = Field(default="", max_length=1000)




class VolunteerLocationUpdate(BaseModel):
    volunteer_name: str = Field(min_length=1, max_length=100)
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)

class AdminRegisterRequest(BaseModel):
    username: str = Field(min_length=3, max_length=100)
    password: str = Field(min_length=8, max_length=128)
    full_name: str = Field(min_length=1, max_length=150)


class AdminLoginRequest(BaseModel):
    username: str = Field(min_length=1, max_length=100)
    password: str = Field(min_length=1, max_length=128)


class AppUserRegisterRequest(BaseModel):
    full_name: str = Field(min_length=1, max_length=150)
    username: str = Field(min_length=3, max_length=100)
    email: str = Field(min_length=5, max_length=255)
    password: str = Field(min_length=8, max_length=128)
    role: str = Field(min_length=1, max_length=30)


class AppUserLoginRequest(BaseModel):
    email: str = Field(min_length=5, max_length=255)
    password: str = Field(min_length=1, max_length=128)


class PushTokenRequest(BaseModel):
    token: str = Field(min_length=20, max_length=512)


def hash_admin_password(password: str) -> str:
    """Hash a password with PBKDF2-HMAC-SHA256 and a unique random salt."""
    salt = secrets.token_bytes(16)
    password_hash = hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt, 310_000
    )
    return f"pbkdf2_sha256$310000${salt.hex()}${password_hash.hex()}"


def verify_admin_password(password: str, stored_hash: str) -> bool:
    """Verify a password against the stored PBKDF2 hash."""
    try:
        algorithm, iterations_text, salt_hex, expected_hex = stored_hash.split("$", 3)
        if algorithm != "pbkdf2_sha256":
            return False
        iterations = int(iterations_text)
        salt = bytes.fromhex(salt_hex)
        expected = bytes.fromhex(expected_hex)
        actual = hashlib.pbkdf2_hmac(
            "sha256", password.encode("utf-8"), salt, iterations
        )
        return hmac.compare_digest(actual, expected)
    except (ValueError, TypeError):
        return False



def create_admin_token(admin_id: int, username: str) -> str:
    """Create an HMAC-signed admin token that expires after eight hours."""
    payload = {
        "admin_id": admin_id,
        "username": username,
        "expires_at": int(time.time()) + 8 * 60 * 60,
    }
    payload_bytes = json.dumps(payload, separators=(",", ":")).encode("utf-8")
    encoded_payload = base64.urlsafe_b64encode(payload_bytes).decode("ascii").rstrip("=")

    signature = hmac.new(
        ADMIN_TOKEN_SECRET.encode("utf-8"),
        encoded_payload.encode("ascii"),
        hashlib.sha256,
    ).digest()
    encoded_signature = base64.urlsafe_b64encode(signature).decode("ascii").rstrip("=")
    return f"{encoded_payload}.{encoded_signature}"


def verify_admin_token(authorization: str | None):
    """Validate the bearer token signature and expiry."""
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Admin login required")

    token = authorization.split(" ", 1)[1].strip()
    try:
        encoded_payload, encoded_signature = token.split(".", 1)

        expected_signature = hmac.new(
            ADMIN_TOKEN_SECRET.encode("utf-8"),
            encoded_payload.encode("ascii"),
            hashlib.sha256,
        ).digest()
        supplied_signature = base64.urlsafe_b64decode(
            encoded_signature + "=" * (-len(encoded_signature) % 4)
        )

        if not hmac.compare_digest(expected_signature, supplied_signature):
            raise HTTPException(status_code=401, detail="Invalid admin token")

        payload_bytes = base64.urlsafe_b64decode(
            encoded_payload + "=" * (-len(encoded_payload) % 4)
        )
        payload = json.loads(payload_bytes.decode("utf-8"))

        if int(payload.get("expires_at", 0)) <= int(time.time()):
            raise HTTPException(status_code=401, detail="Admin session expired")
        if not payload.get("admin_id") or not payload.get("username"):
            raise HTTPException(status_code=401, detail="Invalid admin token")

        return payload
    except HTTPException:
        raise
    except (ValueError, TypeError, KeyError, json.JSONDecodeError):
        raise HTTPException(status_code=401, detail="Invalid admin token")


def create_user_token(user_id: int) -> str:
    """Create an HMAC-signed app-user token valid for 30 days."""
    payload = {
        "user_id": user_id,
        "expires_at": int(time.time()) + 30 * 24 * 60 * 60,
    }
    payload_bytes = json.dumps(payload, separators=(",", ":")).encode("utf-8")
    encoded_payload = base64.urlsafe_b64encode(payload_bytes).decode("ascii").rstrip("=")

    signature = hmac.new(
        USER_TOKEN_SECRET.encode("utf-8"),
        encoded_payload.encode("ascii"),
        hashlib.sha256,
    ).digest()
    encoded_signature = base64.urlsafe_b64encode(signature).decode("ascii").rstrip("=")
    return f"{encoded_payload}.{encoded_signature}"


def verify_user_token(authorization: str | None) -> int:
    """Validate an app-user bearer token and return its user ID."""
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="User login required")

    token = authorization.split(" ", 1)[1].strip()
    try:
        encoded_payload, encoded_signature = token.split(".", 1)
        expected_signature = hmac.new(
            USER_TOKEN_SECRET.encode("utf-8"),
            encoded_payload.encode("ascii"),
            hashlib.sha256,
        ).digest()
        supplied_signature = base64.urlsafe_b64decode(
            encoded_signature + "=" * (-len(encoded_signature) % 4)
        )
        if not hmac.compare_digest(expected_signature, supplied_signature):
            raise HTTPException(status_code=401, detail="Invalid user token")

        payload_bytes = base64.urlsafe_b64decode(
            encoded_payload + "=" * (-len(encoded_payload) % 4)
        )
        payload = json.loads(payload_bytes.decode("utf-8"))
        if int(payload.get("expires_at", 0)) <= int(time.time()):
            raise HTTPException(status_code=401, detail="User session expired")

        user_id = int(payload.get("user_id", 0))
        if user_id <= 0:
            raise HTTPException(status_code=401, detail="Invalid user token")
        return user_id
    except HTTPException:
        raise
    except (ValueError, TypeError, KeyError, json.JSONDecodeError):
        raise HTTPException(status_code=401, detail="Invalid user token")


def get_authenticated_app_user(authorization: str | None):
    """Return the active app user represented by a valid bearer token."""
    user_id = verify_user_token(authorization)

    with engine.connect() as connection:
        user = connection.execute(
            text("""
                SELECT id, full_name, role, status
                FROM app_users
                WHERE id = :user_id
                LIMIT 1
            """),
            {"user_id": user_id},
        ).mappings().first()

    if user is None:
        raise HTTPException(status_code=401, detail="User account not found")

    if str(user["status"]).strip().lower() not in {"active", "approved"}:
        raise HTTPException(status_code=403, detail="Active account required")

    return dict(user)


# --------------------------------------------------
# APP USER ACCOUNT SETUP, REGISTRATION AND LOGIN
# --------------------------------------------------

ALLOWED_APP_ROLES = {"restaurant", "ngo", "volunteer"}


def ensure_app_users_table():
    """Create the app user table if this database does not already have it."""
    with engine.begin() as connection:
        connection.execute(text("""
            CREATE TABLE IF NOT EXISTS app_users (
                id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
                full_name VARCHAR(150) NOT NULL,
                username VARCHAR(100) NOT NULL,
                email VARCHAR(255) NOT NULL,
                password_hash VARCHAR(255) NOT NULL,
                role VARCHAR(30) NOT NULL,
                status VARCHAR(30) NOT NULL DEFAULT 'Active',
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                UNIQUE KEY uq_app_users_username (username),
                UNIQUE KEY uq_app_users_email (email)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """))


@app.post("/users/register", status_code=201)
def register_app_user(user: AppUserRegisterRequest):
    full_name = user.full_name.strip()
    username = user.username.strip()
    email = user.email.strip().lower()
    role = user.role.strip().lower()

    if not full_name or not username or not email:
        raise HTTPException(status_code=422, detail="All fields are required")
    if role not in ALLOWED_APP_ROLES:
        raise HTTPException(
            status_code=422,
            detail="Role must be Restaurant, NGO, or Volunteer",
        )

    ensure_app_users_table()
    with engine.begin() as connection:
        existing = connection.execute(
            text("""
                SELECT id FROM app_users
                WHERE LOWER(email) = :email OR LOWER(username) = :username
                LIMIT 1
            """),
            {"email": email, "username": username.lower()},
        ).first()
        if existing:
            raise HTTPException(
                status_code=409,
                detail="An account with this email or username already exists",
            )

        try:
            connection.execute(
                text("""
                    INSERT INTO app_users
                        (full_name, username, email, password_hash, role, status)
                    VALUES
                        (:full_name, :username, :email, :password_hash, :role, 'Active')
                """),
                {
                    "full_name": full_name,
                    "username": username,
                    "email": email,
                    "password_hash": hash_admin_password(user.password),
                    "role": role,
                },
            )
        except IntegrityError:
            raise HTTPException(
                status_code=409,
                detail="An account with this email or username already exists",
            )

    return {
        "message": "Registration successful",
        "user": {
            "full_name": full_name,
            "username": username,
            "email": email,
            "role": role,
            "status": "Active",
        },
    }


@app.post("/users/login")
def login_app_user(credentials: AppUserLoginRequest):
    email = credentials.email.strip().lower()
    ensure_app_users_table()

    with engine.connect() as connection:
        user = connection.execute(
            text("""
                SELECT id, full_name, username, email, password_hash, role, status
                FROM app_users
                WHERE LOWER(email) = :email
                LIMIT 1
            """),
            {"email": email},
        ).mappings().first()

    if user is None or not verify_admin_password(
        credentials.password, user["password_hash"]
    ):
        raise HTTPException(status_code=401, detail="Invalid email or password")

    if str(user["status"]).strip().lower() not in {"active", "approved"}:
        raise HTTPException(
            status_code=403,
            detail="This account is not active. Please contact the administrator.",
        )

    access_token = create_user_token(int(user["id"]))

    return {
        "message": "Login successful",
        "access_token": access_token,
        "token_type": "bearer",
        "user": {
            "id": user["id"],
            "full_name": user["full_name"],
            "username": user["username"],
            "email": user["email"],
            "role": str(user["role"]).strip().lower(),
            "status": user["status"],
        },
    }


# --------------------------------------------------
# FIREBASE DEVICE TOKEN REGISTRATION
# --------------------------------------------------

def ensure_user_fcm_tokens_table(connection):
    connection.execute(text("""
        CREATE TABLE IF NOT EXISTS user_fcm_tokens (
            id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
            user_id BIGINT NOT NULL,
            fcm_token VARCHAR(512) NOT NULL,
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                ON UPDATE CURRENT_TIMESTAMP,
            UNIQUE KEY uq_user_fcm_token (fcm_token),
            KEY ix_user_fcm_user_id (user_id)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
    """))


@app.post("/users/push-token")
def register_push_token(
    request: PushTokenRequest,
    authorization: str | None = Header(default=None),
):
    user_id = verify_user_token(authorization)
    token = request.token.strip()
    if not token:
        raise HTTPException(status_code=422, detail="Push token is required")

    with engine.begin() as connection:
        ensure_user_fcm_tokens_table(connection)
        user = connection.execute(
            text("SELECT id, status FROM app_users WHERE id = :user_id"),
            {"user_id": user_id},
        ).mappings().first()
        if user is None or str(user["status"]).strip().lower() not in {"active", "approved"}:
            raise HTTPException(status_code=403, detail="Active user account required")

        connection.execute(
            text("""
                INSERT INTO user_fcm_tokens (user_id, fcm_token)
                VALUES (:user_id, :token)
                ON DUPLICATE KEY UPDATE
                    user_id = VALUES(user_id),
                    updated_at = CURRENT_TIMESTAMP
            """),
            {"user_id": user_id, "token": token},
        )

    return {"message": "Push token registered successfully"}


@app.delete("/users/push-token")
def unregister_push_token(
    request: PushTokenRequest,
    authorization: str | None = Header(default=None),
):
    user_id = verify_user_token(authorization)
    with engine.begin() as connection:
        ensure_user_fcm_tokens_table(connection)
        result = connection.execute(
            text("DELETE FROM user_fcm_tokens WHERE user_id = :user_id AND fcm_token = :token"),
            {"user_id": user_id, "token": request.token.strip()},
        )
    return {"message": "Push token removed", "deleted": result.rowcount}


def send_new_donation_push(title: str, message: str):
    try:
        with engine.begin() as connection:
            ensure_user_fcm_tokens_table(connection)
            tokens = connection.execute(text("""
                SELECT DISTINCT t.fcm_token
                FROM user_fcm_tokens t
                JOIN app_users u ON u.id = t.user_id
                WHERE LOWER(u.status) IN ('active', 'approved')
            """)).scalars().all()

        sent = 0
        for token in tokens:
            if send_push_notification(token, title, message):
                sent += 1
        print(f"New donation push notifications sent: {sent}/{len(tokens)}")
    except Exception as error:
        # Push delivery must not undo a donation that is already saved.
        print(f"New donation push dispatch failed: {error}")


# --------------------------------------------------
# ADMIN ACCOUNT SETUP AND LOGIN
# --------------------------------------------------

@app.post("/admin/register")
def register_first_admin(admin: AdminRegisterRequest):
    """Create the first admin only; public registration closes afterward."""
    username = admin.username.strip()
    full_name = admin.full_name.strip()

    if not username or not full_name:
        raise HTTPException(status_code=422, detail="Username and full name are required")

    with engine.begin() as connection:
        admin_count = connection.execute(
            text("SELECT COUNT(*) FROM admin_users")
        ).scalar_one()

        if admin_count:
            raise HTTPException(
                status_code=409,
                detail="An admin account already exists. Public registration is closed.",
            )

        connection.execute(
            text("""
                INSERT INTO admin_users (username, password_hash, full_name)
                VALUES (:username, :password_hash, :full_name)
            """),
            {
                "username": username,
                "password_hash": hash_admin_password(admin.password),
                "full_name": full_name,
            },
        )

    return {
        "message": "First admin account created successfully",
        "username": username,
        "full_name": full_name,
    }


@app.post("/admin/login")
def admin_login(credentials: AdminLoginRequest):
    username = credentials.username.strip()

    with engine.connect() as connection:
        admin = connection.execute(
            text("""
                SELECT id, username, password_hash, full_name
                FROM admin_users
                WHERE username = :username
            """),
            {"username": username},
        ).mappings().first()

    if admin is None or not verify_admin_password(
        credentials.password, admin["password_hash"]
    ):
        raise HTTPException(status_code=401, detail="Invalid username or password")

    token = create_admin_token(admin["id"], admin["username"])

    return {
        "message": "Admin login successful",
        "access_token": token,
        "token_type": "bearer",
        "admin": {
            "id": admin["id"],
            "username": admin["username"],
            "full_name": admin["full_name"],
        },
    }


# BASIC ROUTES

@app.get("/")
def home():
    return {
        "message": "Food Waste Redistribution Network API is running"
    }


@app.get("/health")
def health():
    return {"status": "OK"}


@app.get("/db-test")
def db_test():
    with engine.connect() as connection:
        connection.execute(text("SELECT 1"))
    return {"database": "MySQL connected", "status": "OK"}



# DONATIONS


@app.get("/donations")
def get_donations():
    with engine.begin() as connection:
        # Record notifications for donations that expire during this check.
        expired = connection.execute(
            text("""
                SELECT id, food_name
                FROM donations
                WHERE LOWER(status) = 'available'
                  AND pickup_end < NOW()
            """)
        ).mappings().all()

        expire_old_donations(connection)

        for donation in expired:
            create_notification(
                connection,
                "Donation Expired",
                f"{donation['food_name']} (Donation ID "
                f"{donation['id']}) has expired.",
                "expired",
                donation["id"],
            )

        result = connection.execute(
            text("""
                SELECT id, food_name, quantity, description,
                       pickup_start, pickup_end, latitude, longitude, status,
                       volunteer_name, created_at
                FROM donations
                ORDER BY id DESC
            """)
        )
        return [dict(row) for row in result.mappings().all()]


@app.post("/donations")
def create_donation(
    donation: Donation,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    if str(user["role"]).strip().lower() != "restaurant":
        raise HTTPException(
            status_code=403,
            detail="Only restaurant accounts can create donations",
        )
    # Validate pickup times before writing anything to the database.
    try:
        pickup_start = datetime.fromisoformat(donation.pickup_start)
        pickup_end = datetime.fromisoformat(donation.pickup_end)
    except (TypeError, ValueError):
        raise HTTPException(
            status_code=422,
            detail="Invalid pickup date/time format. Use YYYY-MM-DD HH:MM:SS.",
        )

    now = datetime.now()
    if pickup_start <= now:
        raise HTTPException(
            status_code=422,
            detail="Pickup start time must be in the future.",
        )

    if pickup_end <= pickup_start:
        raise HTTPException(
            status_code=422,
            detail="Pickup end time must be after start time.",
        )

    with engine.begin() as connection:
        expire_old_donations(connection)

        result = connection.execute(
            text("""
                INSERT INTO donations
                    (food_name, quantity, description,
                     pickup_start, pickup_end, latitude, longitude, created_by_user_id)
                VALUES
                    (:food_name, :quantity, :description,
                     :pickup_start, :pickup_end, :latitude, :longitude, :created_by_user_id)
            """),
            {**donation.model_dump(), "created_by_user_id": user["id"]},
        )
        donation_id = result.lastrowid

        create_notification(
            connection,
            "New Food Donation",
            f"{donation.food_name} is available for collection. "
            f"Quantity: {donation.quantity}.",
            "new_donation",
            donation_id,
        )
        log_admin_activity(
            connection,
            "Donation created",
            f"{donation.food_name} (Donation ID {donation_id}) was created by "
            f"{user.get('full_name') or user.get('username') or 'Restaurant user'}",
        )

    send_new_donation_push(
        "New Food Donation",
        f"{donation.food_name} is available for collection. Quantity: {donation.quantity}.",
    )

    return {
        "message": "Donation created successfully",
        "donation_id": donation_id,
        "donation": {
            "id": donation_id,
            **donation.model_dump(),
            "status": "Available",
        },
    }


# --------------------------------------------------
# CLAIM DONATION
# --------------------------------------------------

@app.put("/donations/{donation_id}")
def update_donation(
    donation_id: int,
    request: EditDonationRequest,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    if str(user["role"]).strip().lower() != "restaurant":
        raise HTTPException(403, "Only restaurant accounts can edit donations")

    with engine.begin() as connection:
        expire_old_donations(connection)
        result = connection.execute(
            text("""
                UPDATE donations
                SET food_name = :food_name,
                    quantity = :quantity,
                    description = :description
                WHERE id = :donation_id
                  AND created_by_user_id = :user_id
                  AND LOWER(status) = 'available'
                  AND pickup_end >= NOW()
            """),
            {
                "food_name": request.food_name.strip(),
                "quantity": request.quantity.strip(),
                "description": request.description.strip(),
                "donation_id": donation_id,
                "user_id": user["id"],
            },
        )
        if result.rowcount == 0:
            raise HTTPException(
                409,
                "Donation cannot be edited. It may not belong to your account, may already be claimed, or may have expired.",
            )
        log_admin_activity(
            connection,
            "Donation updated",
            f"Donation ID {donation_id} was updated by {user.get('full_name') or user.get('username') or 'Restaurant user'}",
        )
    return {"message": "Donation updated successfully", "donation_id": donation_id}


@app.post("/donations/{donation_id}/claim")
def claim_donation(
    donation_id: int,
    claim: ClaimRequest,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    role = str(user["role"]).strip().lower()

    if role not in {"ngo", "volunteer"}:
        raise HTTPException(403, "Only NGO or volunteer accounts can claim donations")

    if role == "volunteer":
        volunteer_name = str(user["full_name"]).strip()
    else:
        volunteer_name = claim.volunteer_name.strip()

    if not volunteer_name:
        raise HTTPException(
            status_code=422,
            detail="Volunteer name cannot be empty",
        )

    with engine.begin() as connection:
        expire_old_donations(connection)

        result = connection.execute(
            text("""
                UPDATE donations
                SET status = 'Claimed',
                    volunteer_name = :volunteer_name,
                    pickup_pin = :pickup_pin
                WHERE id = :donation_id
                  AND LOWER(status) = 'available'
                  AND pickup_end >= NOW()
            """),
            {
                "donation_id": donation_id,
                "volunteer_name": volunteer_name,
                "pickup_pin": f"{secrets.randbelow(1000000):06d}",
            },
        )

        if result.rowcount == 0:
            existing = connection.execute(
                text("""
                    SELECT status FROM donations
                    WHERE id = :donation_id
                """),
                {"donation_id": donation_id},
            ).mappings().first()

            if existing is None:
                raise HTTPException(404, "Donation not found")

            raise HTTPException(
                409,
                f"Donation cannot be claimed. Current status: "
                f"{existing['status']}",
            )

        donation = connection.execute(
            text("""
                SELECT food_name FROM donations
                WHERE id = :donation_id
            """),
            {"donation_id": donation_id},
        ).mappings().first()

        create_notification(
            connection,
            "Donation Claimed",
            f"{donation['food_name']} has been claimed by "
            f"{volunteer_name}.",
            "claimed",
            donation_id,
        )
        log_admin_activity(
            connection,
            "Donation claimed",
            f"{donation['food_name']} (Donation ID {donation_id}) was claimed by {volunteer_name}",
        )

    return {
        "message": "Pickup claimed successfully",
        "donation_id": donation_id,
        "status": "Claimed",
        "volunteer_name": volunteer_name,
    }



# --------------------------------------------------
# CANCEL CLAIMED PICKUP
# --------------------------------------------------

@app.post("/donations/{donation_id}/cancel-claim")
def cancel_donation_claim(
    donation_id: int,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    role = str(user["role"]).strip().lower()
    if role != "volunteer":
        raise HTTPException(403, "Only the assigned volunteer can cancel this pickup")

    volunteer_name = str(user["full_name"]).strip()
    with engine.begin() as connection:
        expire_old_donations(connection)
        result = connection.execute(
            text("""
                UPDATE donations
                SET status = 'Available',
                    volunteer_name = NULL,
                    pickup_pin = NULL
                WHERE id = :donation_id
                  AND LOWER(status) = 'claimed'
                  AND LOWER(TRIM(volunteer_name)) = LOWER(TRIM(:volunteer_name))
                  AND pickup_end >= NOW()
            """),
            {"donation_id": donation_id, "volunteer_name": volunteer_name},
        )
        if result.rowcount == 0:
            existing = connection.execute(
                text("SELECT status FROM donations WHERE id = :id"),
                {"id": donation_id},
            ).mappings().first()
            if existing is None:
                raise HTTPException(404, "Donation not found")
            raise HTTPException(409, "This pickup cannot be cancelled. It may be assigned to another volunteer, already completed, or expired.")

        donation = connection.execute(
            text("SELECT food_name FROM donations WHERE id = :id"),
            {"id": donation_id},
        ).mappings().first()
        create_notification(
            connection,
            "Pickup Claim Cancelled",
            f"The claim for {donation['food_name']} was cancelled and the donation is available again.",
            "available",
            donation_id,
        )
        log_admin_activity(
            connection,
            "Pickup claim cancelled",
            f"{donation['food_name']} (Donation ID {donation_id}) was released by {volunteer_name}",
        )

    return {"message": "Pickup claim cancelled successfully", "donation_id": donation_id, "status": "Available"}


# MARK PICKUP COMPLETED


@app.get("/donations/{donation_id}/pickup-pin")
def get_pickup_pin(
    donation_id: int,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    if str(user["role"]).strip().lower() != "restaurant":
        raise HTTPException(403, "Only restaurant accounts can view pickup PINs")
    with engine.connect() as connection:
        row = connection.execute(
            text("""SELECT pickup_pin, created_by_user_id, status
                    FROM donations WHERE id = :donation_id"""),
            {"donation_id": donation_id},
        ).mappings().first()
    if row is None:
        raise HTTPException(404, "Donation not found")
    if row["created_by_user_id"] != user["id"]:
        raise HTTPException(403, "You can only view PINs for your own donations")
    if str(row["status"]).lower() != "claimed":
        raise HTTPException(409, "PIN is available only for claimed donations")
    return {"donation_id": donation_id, "pickup_pin": row["pickup_pin"]}


@app.post("/donations/{donation_id}/complete")
def complete_donation(
    donation_id: int,
    request: PickupCompletionRequest,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    if str(user["role"]).strip().lower() != "volunteer":
        raise HTTPException(403, "Only volunteer accounts can complete pickups")

    # Lock the donation while checking it so two requests cannot complete it
    # at the same time. Compare normalized strings to avoid whitespace/type issues.
    submitted_pin = str(request.pickup_pin).strip()
    volunteer_name = str(user["full_name"]).strip()

    with engine.begin() as connection:
        donation = connection.execute(
            text("""
                SELECT id, food_name, status, pickup_pin, volunteer_name
                FROM donations
                WHERE id = :donation_id
                FOR UPDATE
            """),
            {"donation_id": donation_id},
        ).mappings().first()

        if donation is None:
            raise HTTPException(404, "Donation not found")

        current_status = str(donation["status"] or "").strip().lower()
        if current_status == "completed":
            raise HTTPException(409, "Pickup is already completed")
        if current_status != "claimed":
            raise HTTPException(
                409,
                f"Only claimed donations can be completed. Current status: {donation['status']}",
            )

        stored_pin = str(donation["pickup_pin"] or "").strip()
        if not stored_pin or not hmac.compare_digest(stored_pin, submitted_pin):
            raise HTTPException(403, "Incorrect pickup PIN. Ask the restaurant for the current PIN.")

        assigned_volunteer = str(donation["volunteer_name"] or "").strip()
        if assigned_volunteer.casefold() != volunteer_name.casefold():
            raise HTTPException(
                403,
                "This pickup is assigned to a different volunteer account.",
            )

        result = connection.execute(
            text("""
                UPDATE donations
                SET status = 'Completed'
                WHERE id = :donation_id
                  AND LOWER(TRIM(status)) = 'claimed'
            """),
            {"donation_id": donation_id},
        )

        if result.rowcount != 1:
            raise HTTPException(
                409,
                "Pickup status changed while completing it. Refresh and try again.",
            )

        create_notification(
            connection,
            "Pickup Completed",
            f"Pickup for {donation['food_name']} has been completed.",
            "completed",
            donation_id,
        )
        log_admin_activity(
            connection,
            "Donation completed",
            f"{donation['food_name']} (Donation ID {donation_id}) was completed by {volunteer_name}",
        )

    return {
        "message": "Pickup completed successfully",
        "donation_id": donation_id,
        "status": "Completed",
    }



# --------------------------------------------------
# DONATION FEEDBACK AND RATINGS
# --------------------------------------------------

@app.post("/donations/{donation_id}/feedback", status_code=201)
def submit_donation_feedback(
    donation_id: int,
    request: DonationFeedbackRequest,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    if str(user["role"]).strip().lower() != "volunteer":
        raise HTTPException(403, "Only the volunteer who completed the pickup can submit feedback")

    comment = request.comment.strip()
    with engine.begin() as connection:
        connection.execute(text("""
            CREATE TABLE IF NOT EXISTS donation_feedback (
                id BIGINT AUTO_INCREMENT PRIMARY KEY,
                donation_id BIGINT NOT NULL,
                user_id BIGINT NOT NULL,
                volunteer_name VARCHAR(150) NOT NULL,
                rating TINYINT NOT NULL,
                comment VARCHAR(1000) NOT NULL DEFAULT '',
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                UNIQUE KEY uq_feedback_donation_user (donation_id, user_id),
                CONSTRAINT chk_feedback_rating CHECK (rating BETWEEN 1 AND 5)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """))
        donation = connection.execute(text("""
            SELECT id, food_name, status, volunteer_name
            FROM donations WHERE id = :donation_id
        """), {"donation_id": donation_id}).mappings().first()
        if donation is None:
            raise HTTPException(404, "Donation not found")
        if str(donation["status"]).strip().lower() != "completed":
            raise HTTPException(409, "Feedback is available only after pickup completion")
        if str(donation["volunteer_name"] or "").strip().lower() != str(user["full_name"]).strip().lower():
            raise HTTPException(403, "Only the volunteer assigned to this pickup can submit feedback")
        try:
            connection.execute(text("""
                INSERT INTO donation_feedback
                    (donation_id, user_id, volunteer_name, rating, comment)
                VALUES (:donation_id, :user_id, :volunteer_name, :rating, :comment)
            """), {
                "donation_id": donation_id, "user_id": user["id"],
                "volunteer_name": user["full_name"], "rating": request.rating,
                "comment": comment,
            })
        except IntegrityError:
            raise HTTPException(409, "You have already submitted feedback for this donation")

    return {"message": "Feedback submitted successfully", "donation_id": donation_id, "rating": request.rating}


@app.get("/admin/feedback")
def get_admin_donation_feedback(authorization: str | None = Header(default=None)):
    verify_admin_token(authorization)
    with engine.begin() as connection:
        connection.execute(text("""
            CREATE TABLE IF NOT EXISTS donation_feedback (
                id BIGINT AUTO_INCREMENT PRIMARY KEY,
                donation_id BIGINT NOT NULL,
                user_id BIGINT NOT NULL,
                volunteer_name VARCHAR(150) NOT NULL,
                rating TINYINT NOT NULL,
                comment VARCHAR(1000) NOT NULL DEFAULT '',
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                UNIQUE KEY uq_feedback_donation_user (donation_id, user_id)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """))
        rows = connection.execute(text("""
            SELECT f.id, f.donation_id, d.food_name, f.volunteer_name,
                   f.rating, f.comment, f.created_at
            FROM donation_feedback f
            LEFT JOIN donations d ON d.id = f.donation_id
            ORDER BY f.created_at DESC, f.id DESC LIMIT 300
        """)).mappings().all()
    return {"feedback": [
        {**dict(row), "created_at": row["created_at"].isoformat() if row["created_at"] else None}
        for row in rows
    ]}

# --------------------------------------------------
# NOTIFICATIONS
# --------------------------------------------------

@app.get("/notifications")
def get_notifications(unread_only: bool = False):
    with engine.begin() as connection:
        if unread_only:
            result = connection.execute(
                text("""
                    SELECT id, donation_id, title, message,
                           notification_type, is_read, created_at
                    FROM notifications
                    WHERE is_read = FALSE
                    ORDER BY id DESC
                """)
            )
        else:
            result = connection.execute(
                text("""
                    SELECT id, donation_id, title, message,
                           notification_type, is_read, created_at
                    FROM notifications
                    ORDER BY id DESC
                """)
            )

        return [dict(row) for row in result.mappings().all()]


@app.get("/notifications/unread-count")
def unread_notification_count():
    with engine.connect() as connection:
        count = connection.execute(
            text("""
                SELECT COUNT(*) FROM notifications
                WHERE is_read = FALSE
            """)
        ).scalar_one()

    return {"unread_count": count}


@app.post("/notifications/{notification_id}/read")
def mark_notification_read(notification_id: int):
    with engine.begin() as connection:
        result = connection.execute(
            text("""
                UPDATE notifications
                SET is_read = TRUE
                WHERE id = :notification_id
            """),
            {"notification_id": notification_id},
        )

        if result.rowcount == 0:
            existing = connection.execute(
                text("""
                    SELECT id FROM notifications
                    WHERE id = :notification_id
                """),
                {"notification_id": notification_id},
            ).first()

            if existing is None:
                raise HTTPException(404, "Notification not found")

    return {
        "message": "Notification marked as read",
        "notification_id": notification_id,
    }


@app.post("/notifications/read-all")
def mark_all_notifications_read():
    with engine.begin() as connection:
        result = connection.execute(
            text("""
                UPDATE notifications
                SET is_read = TRUE
                WHERE is_read = FALSE
            """)
        )

    return {
        "message": "All notifications marked as read",
        "updated_count": result.rowcount,
    }





# --------------------------------------------------
# VOLUNTEER LIVE LOCATION (CONSENT-BASED, FOREGROUND)
# --------------------------------------------------

def ensure_volunteer_locations_table(connection):
    connection.execute(text("""
        CREATE TABLE IF NOT EXISTS volunteer_live_locations (
            donation_id INT NOT NULL PRIMARY KEY,
            volunteer_name VARCHAR(100) NOT NULL,
            latitude DOUBLE NOT NULL,
            longitude DOUBLE NOT NULL,
            updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
                ON UPDATE CURRENT_TIMESTAMP,
            CONSTRAINT fk_live_location_donation
                FOREIGN KEY (donation_id) REFERENCES donations(id)
                ON DELETE CASCADE
        ) ENGINE=InnoDB
    """))


@app.post("/donations/{donation_id}/live-location")
def update_volunteer_live_location(
    donation_id: int,
    location: VolunteerLocationUpdate,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    if str(user["role"]).strip().lower() != "volunteer":
        raise HTTPException(403, "Only volunteer accounts can share pickup location")
    volunteer_name = location.volunteer_name.strip()
    if volunteer_name.casefold() != str(user["full_name"]).strip().casefold():
        raise HTTPException(403, "Volunteer name does not match the logged-in account")
    if not volunteer_name:
        raise HTTPException(422, "Volunteer name is required")

    with engine.begin() as connection:
        ensure_volunteer_locations_table(connection)
        donation = connection.execute(
            text("""
                SELECT volunteer_name, status FROM donations
                WHERE id = :donation_id
            """),
            {"donation_id": donation_id},
        ).mappings().first()

        if donation is None:
            raise HTTPException(404, "Donation not found")
        if str(donation["status"]).lower() != "claimed":
            raise HTTPException(409, "Live location is only available for claimed pickups")
        if (donation["volunteer_name"] or "").strip().casefold() != volunteer_name.casefold():
            raise HTTPException(403, "Volunteer name does not match this claimed pickup")

        connection.execute(
            text("""
                INSERT INTO volunteer_live_locations
                    (donation_id, volunteer_name, latitude, longitude, updated_at)
                VALUES
                    (:donation_id, :volunteer_name, :latitude, :longitude, NOW())
                ON DUPLICATE KEY UPDATE
                    volunteer_name = VALUES(volunteer_name),
                    latitude = VALUES(latitude),
                    longitude = VALUES(longitude),
                    updated_at = NOW()
            """),
            {
                "donation_id": donation_id,
                "volunteer_name": volunteer_name,
                "latitude": location.latitude,
                "longitude": location.longitude,
            },
        )

    return {"message": "Live location updated", "donation_id": donation_id}


@app.delete("/donations/{donation_id}/live-location")
def stop_volunteer_live_location(
    donation_id: int,
    volunteer_name: str,
    authorization: str | None = Header(default=None),
):
    user = get_authenticated_app_user(authorization)
    if str(user["role"]).strip().lower() != "volunteer":
        raise HTTPException(403, "Only volunteer accounts can stop location sharing")
    volunteer_name = volunteer_name.strip()
    if volunteer_name.casefold() != str(user["full_name"]).strip().casefold():
        raise HTTPException(403, "Volunteer name does not match the logged-in account")
    with engine.begin() as connection:
        ensure_volunteer_locations_table(connection)
        result = connection.execute(
            text("""
                DELETE FROM volunteer_live_locations
                WHERE donation_id = :donation_id
                  AND LOWER(volunteer_name) = LOWER(:volunteer_name)
            """),
            {"donation_id": donation_id, "volunteer_name": volunteer_name},
        )
    return {"message": "Location sharing stopped", "deleted": result.rowcount}


@app.get("/admin/live-locations")
def admin_get_volunteer_live_locations(authorization: str | None = Header(default=None)):
    verify_admin_token(authorization)
    with engine.begin() as connection:
        ensure_volunteer_locations_table(connection)
        rows = connection.execute(
            text("""
                SELECT l.donation_id, l.volunteer_name, l.latitude, l.longitude,
                       l.updated_at, d.food_name, d.status
                FROM volunteer_live_locations l
                JOIN donations d ON d.id = l.donation_id
                WHERE LOWER(d.status) = 'claimed'
                ORDER BY l.updated_at DESC
            """)
        ).mappings().all()
    return [dict(row) for row in rows]


# ADMIN DASHBOARD DATA


@app.get("/admin/overview")
def admin_overview(authorization: str | None = Header(default=None)):
    verify_admin_token(authorization)
    """Return system-wide donation counts for the admin dashboard."""
    with engine.connect() as connection:
        row = connection.execute(
            text("""
                SELECT
                    COUNT(*) AS total,
                    SUM(CASE WHEN LOWER(status) = 'available' THEN 1 ELSE 0 END) AS available,
                    SUM(CASE WHEN LOWER(status) = 'claimed' THEN 1 ELSE 0 END) AS claimed,
                    SUM(CASE WHEN LOWER(status) = 'completed' THEN 1 ELSE 0 END) AS completed,
                    SUM(CASE WHEN LOWER(status) = 'expired' THEN 1 ELSE 0 END) AS expired
                FROM donations
            """)
        ).mappings().one()

    total = int(row["total"] or 0)
    completed = int(row["completed"] or 0)
    return {
        "total": total,
        "available": int(row["available"] or 0),
        "claimed": int(row["claimed"] or 0),
        "completed": completed,
        "expired": int(row["expired"] or 0),
        "completion_rate": round(completed / total * 100, 2) if total else 0,
    }


@app.get("/admin/donations")
def admin_get_donations(authorization: str | None = Header(default=None)):
    verify_admin_token(authorization)
    """Return donation records for admin management and search screens."""
    with engine.connect() as connection:
        rows = connection.execute(
            text("""
                SELECT id, food_name, quantity, description, status,
                       volunteer_name, pickup_start, pickup_end,
                       latitude, longitude, created_at
                FROM donations
                ORDER BY id DESC
            """)
        ).mappings().all()
    return [dict(row) for row in rows]



@app.get("/ngo/demand-insights")
def ngo_demand_insights(authorization: str | None = Header(default=None)):
    """Summarize observed demand from donations NGOs/volunteers have claimed.

    This is a history-based demand signal, not a machine-learning forecast.
    """
    user = get_authenticated_app_user(authorization)
    if str(user["role"]).strip().lower() != "ngo":
        raise HTTPException(status_code=403, detail="Only NGO accounts can view demand insights")

    with engine.connect() as connection:
        rows = connection.execute(
            text("""
                SELECT food_name,
                       COUNT(*) AS claimed_count,
                       SUM(CASE WHEN LOWER(status) = 'completed' THEN 1 ELSE 0 END) AS completed_count,
                       SUM(CASE WHEN LOWER(status) = 'claimed' THEN 1 ELSE 0 END) AS in_progress_count
                FROM donations
                WHERE LOWER(status) IN ('claimed', 'completed')
                GROUP BY food_name
                ORDER BY claimed_count DESC, food_name ASC
                LIMIT 10
            """)
        ).mappings().all()

        totals = connection.execute(
            text("""
                SELECT COUNT(*) AS total_claims,
                       SUM(CASE WHEN LOWER(status) = 'completed' THEN 1 ELSE 0 END) AS completed_claims
                FROM donations
                WHERE LOWER(status) IN ('claimed', 'completed')
            """)
        ).mappings().one()

    items = [
        {
            "food_name": row["food_name"],
            "claim_count": int(row["claimed_count"] or 0),
            "completed_count": int(row["completed_count"] or 0),
            "in_progress_count": int(row["in_progress_count"] or 0),
        }
        for row in rows
    ]
    return {
        "basis": "Historical claimed and completed donations; this is not an ML forecast.",
        "total_claims": int(totals["total_claims"] or 0),
        "completed_claims": int(totals["completed_claims"] or 0),
        "top_foods": items,
    }


# DONATION HISTORY AND REPORTS


@app.get("/reports")
def get_reports():
    with engine.connect() as connection:
        summary = connection.execute(
            text("""
                SELECT
                    COUNT(*) AS total,
                    SUM(CASE WHEN LOWER(status) = 'available'
                        THEN 1 ELSE 0 END) AS available,
                    SUM(CASE WHEN LOWER(status) = 'claimed'
                        THEN 1 ELSE 0 END) AS claimed,
                    SUM(CASE WHEN LOWER(status) = 'completed'
                        THEN 1 ELSE 0 END) AS completed,
                    SUM(CASE WHEN LOWER(status) = 'expired'
                        THEN 1 ELSE 0 END) AS expired
                FROM donations
            """)
        ).mappings().one()

        history = connection.execute(
            text("""
                SELECT id, food_name, quantity, description, status,
                       volunteer_name, pickup_start, pickup_end,
                       latitude, longitude, created_at
                FROM donations
                ORDER BY id DESC
            """)
        ).mappings().all()

    total = int(summary["total"] or 0)
    available = int(summary["available"] or 0)
    claimed = int(summary["claimed"] or 0)
    completed = int(summary["completed"] or 0)
    expired = int(summary["expired"] or 0)

    completion_rate = round(
        completed / total * 100, 2
    ) if total else 0

    return {
        "summary": {
            "total": total,
            "available": available,
            "claimed": claimed,
            "completed": completed,
            "expired": expired,
            "completion_rate": completion_rate,
        },
        "history": [dict(row) for row in history],
    }


# ADMIN: DONATION ANALYTICS

@app.get("/admin/analytics")
def get_admin_analytics(authorization: str | None = Header(default=None)):
    verify_admin_token(authorization)
    with engine.connect() as connection:
        summary = connection.execute(text("""
            SELECT
                COUNT(*) AS total_donations,
                SUM(CASE WHEN LOWER(status) = 'available' THEN 1 ELSE 0 END) AS available,
                SUM(CASE WHEN LOWER(status) = 'claimed' THEN 1 ELSE 0 END) AS claimed,
                SUM(CASE WHEN LOWER(status) = 'completed' THEN 1 ELSE 0 END) AS completed,
                SUM(CASE WHEN LOWER(status) = 'expired' THEN 1 ELSE 0 END) AS expired
            FROM donations
        """)).mappings().one()
        users = connection.execute(text("""
            SELECT
                SUM(CASE WHEN LOWER(role) = 'restaurant' THEN 1 ELSE 0 END) AS restaurants,
                SUM(CASE WHEN LOWER(role) = 'ngo' THEN 1 ELSE 0 END) AS ngos,
                SUM(CASE WHEN LOWER(role) = 'volunteer' THEN 1 ELSE 0 END) AS volunteers
            FROM app_users
        """)).mappings().one()
        monthly = connection.execute(text("""
            SELECT DATE_FORMAT(created_at, '%Y-%m') AS month, COUNT(*) AS donations
            FROM donations
            WHERE created_at >= DATE_SUB(CURDATE(), INTERVAL 5 MONTH)
            GROUP BY DATE_FORMAT(created_at, '%Y-%m')
            ORDER BY month ASC
        """)).mappings().all()
    return {
        "summary": {key: int(summary[key] or 0) for key in (
            "total_donations", "available", "claimed", "completed", "expired"
        )},
        "users": {key: int(users[key] or 0) for key in (
            "restaurants", "ngos", "volunteers"
        )},
        "monthly": [dict(row) for row in monthly],
    }


# ADMIN: MANAGE USERS


@app.get("/admin/users")
def get_admin_users(authorization: str | None = Header(default=None)):
    verify_admin_token(authorization)
    """Return app users for the admin Manage Users screen."""
    with engine.connect() as connection:
        users = connection.execute(
            text("""
                SELECT id, full_name, username, email, role, status, created_at
                FROM app_users
                ORDER BY created_at DESC, id DESC
            """)
        ).mappings().all()

    return {
        "total": len(users),
        "users": [
            {
                **dict(user),
                "created_at": (
                    user["created_at"].isoformat()
                    if user["created_at"] is not None else None
                ),
            }
            for user in users
        ],
    }

class AdminUserStatusRequest(BaseModel):
    status: str = Field(min_length=1, max_length=30)


@app.patch("/admin/users/{user_id}/status")
def update_admin_user_status(
    user_id: int,
    request: AdminUserStatusRequest,
    authorization: str | None = Header(default=None),
):
    """Allow an authenticated administrator to activate or deactivate an app user."""
    verify_admin_token(authorization)
    new_status = request.status.strip().lower()
    if new_status not in {"active", "inactive"}:
        raise HTTPException(
            status_code=422,
            detail="Status must be Active or Inactive",
        )

    with engine.begin() as connection:
        connection.execute(text("""
            CREATE TABLE IF NOT EXISTS admin_activity_logs (
                id BIGINT AUTO_INCREMENT PRIMARY KEY,
                action VARCHAR(100) NOT NULL,
                details TEXT NOT NULL,
                created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
            )
        """))
        user_row = connection.execute(
            text("SELECT full_name, username FROM app_users WHERE id = :user_id"),
            {"user_id": user_id},
        ).mappings().first()
        result = connection.execute(
            text("""
                UPDATE app_users
                SET status = :status
                WHERE id = :user_id
            """),
            {"status": new_status.title(), "user_id": user_id},
        )
        if result.rowcount == 0:
            existing = connection.execute(
                text("SELECT id FROM app_users WHERE id = :user_id"),
                {"user_id": user_id},
            ).first()
            if existing is None:
                raise HTTPException(status_code=404, detail="User not found")
        if user_row is not None:
            display_name = user_row["full_name"] or user_row["username"] or f"User {user_id}"
            connection.execute(
                text("""
                    INSERT INTO admin_activity_logs (action, details)
                    VALUES (:action, :details)
                """),
                {
                    "action": "User status changed",
                    "details": f"{display_name} (ID {user_id}) was set to {new_status.title()}",
                },
            )

    return {
        "message": f"User status updated to {new_status.title()}",
        "user_id": user_id,
        "status": new_status.title(),
    }


# ADMIN: ACTIVITY LOG

@app.get("/admin/activity-logs")
def get_admin_activity_logs(authorization: str | None = Header(default=None)):
    verify_admin_token(authorization)
    with engine.begin() as connection:
        connection.execute(text("""
            CREATE TABLE IF NOT EXISTS admin_activity_logs (
                id BIGINT AUTO_INCREMENT PRIMARY KEY,
                action VARCHAR(100) NOT NULL,
                details TEXT NOT NULL,
                created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
            )
        """))
        rows = connection.execute(text("""
            SELECT id, action, details, created_at
            FROM admin_activity_logs
            ORDER BY id DESC
            LIMIT 200
        """)).mappings().all()
    return {"activities": [
        {**dict(row), "created_at": row["created_at"].isoformat() if row["created_at"] else None}
        for row in rows
    ]}
