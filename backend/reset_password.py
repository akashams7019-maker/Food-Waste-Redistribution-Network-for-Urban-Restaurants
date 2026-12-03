
import os
import hashlib
import secrets
import getpass

from dotenv import load_dotenv
from sqlalchemy import create_engine, text
from urllib.parse import quote_plus

load_dotenv(".env")

DB_USER = os.getenv("DB_USER")
DB_PASSWORD = quote_plus(os.getenv("DB_PASSWORD", ""))
DB_HOST = os.getenv("DB_HOST", "127.0.0.1")
DB_PORT = os.getenv("DB_PORT", "3306")
DB_NAME = os.getenv("DB_NAME", "food_rescue")

DATABASE_URL = (
    f"mysql+pymysql://{DB_USER}:{DB_PASSWORD}"
    f"@{DB_HOST}:{DB_PORT}/{DB_NAME}"
)

def hash_password(password):
    salt = secrets.token_bytes(16)
    password_hash = hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt, 310_000
    )
    return f"pbkdf2_sha256$310000${salt.hex()}${password_hash.hex()}"

email = input("Enter your registered email: ").strip().lower()
new_password = getpass.getpass("Enter your new password: ")
confirm_password = getpass.getpass("Confirm your new password: ")

if len(new_password) < 8:
    raise SystemExit("Password must contain at least 8 characters.")

if new_password != confirm_password:
    raise SystemExit("Passwords do not match.")

engine = create_engine(DATABASE_URL)

with engine.begin() as connection:
    result = connection.execute(
        text("""
            UPDATE app_users
            SET password_hash = :password_hash
            WHERE LOWER(email) = :email
        """),
        {
            "password_hash": hash_password(new_password),
            "email": email,
        },
    )

if result.rowcount == 1:
    print("Password reset successful!")
else:
    print("No account found with that email.")

engine.dispose()
