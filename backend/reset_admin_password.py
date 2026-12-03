from getpass import getpass
from sqlalchemy import text

from main import engine, hash_admin_password


def main():
    username = input("Enter your admin username: ").strip()
    if not username:
        print("Username cannot be empty.")
        return

    new_password = getpass("Enter your new admin password (minimum 8 characters): ")
    confirm_password = getpass("Confirm your new password: ")

    if len(new_password) < 8:
        print("Password must be at least 8 characters.")
        return

    if new_password != confirm_password:
        print("Passwords do not match.")
        return

    with engine.begin() as connection:
        admin = connection.execute(
            text("SELECT id FROM admin_users WHERE username = :username"),
            {"username": username},
        ).first()

        if admin is None:
            print("No admin account found with that username.")
            return

        connection.execute(
            text("""
                UPDATE admin_users
                SET password_hash = :password_hash
                WHERE username = :username
            """),
            {
                "password_hash": hash_admin_password(new_password),
                "username": username,
            },
        )

    print("Admin password updated successfully. You can now log in.")


if __name__ == "__main__":
    main()
