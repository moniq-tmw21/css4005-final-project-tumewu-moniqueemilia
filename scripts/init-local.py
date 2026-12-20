"""Create a private local-only environment with fresh generated secrets."""

import os
import secrets
import string
from pathlib import Path


def password(length: int = 24) -> str:
    alphabet = string.ascii_letters + string.digits
    # satisfy all enforced rules without requiring punctuation
    while True:
        value = "".join(secrets.choice(alphabet) for _ in range(length))
        if any(c.isupper() for c in value) and any(c.islower() for c in value) and any(c.isdigit() for c in value):
            return value


def main() -> None:
    root = Path(__file__).resolve().parents[1]
    values = (root / ".env.example").read_text()
    for name, value in {
        "SECRET_KEY": secrets.token_urlsafe(48),
        "DB_PASSWORD": password(),
        "GRAFANA_ADMIN_PASSWORD": password(),
    }.items():
        values = values.replace(f"{name}=\n", f"{name}={value}\n")
    target = root / ".env"
    # Never overwrite the user's existing local credentials.
    fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as stream:
        stream.write(values)
    print("Created .env with private generated secrets. Do not commit it.")


if __name__ == "__main__":
    main()
