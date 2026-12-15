"""Fail closed for distribution archives without the public account configuration."""
import base64
import binascii
import json
import os
import re
import sys
from urllib.parse import urlsplit


def valid_origin(value):
    try:
        parsed = urlsplit(value)
        return bool(
            value == value.strip()
            and parsed.scheme == "https"
            and parsed.hostname
            and re.fullmatch(r"[a-zA-Z0-9.-]+", parsed.hostname)
            and parsed.username is None
            and parsed.password is None
            and parsed.path in ("", "/")
            and not parsed.query
            and not parsed.fragment
        )
    except ValueError:
        return False


def public_key(value):
    if re.fullmatch(r"sb_publishable_[a-zA-Z0-9_-]+", value):
        return True
    parts = value.split(".")
    if len(parts) != 3 or not all(re.fullmatch(r"[a-zA-Z0-9_-]+", part) for part in parts):
        return False
    # Older projects supply a public JWT with the anon role. An admin or service
    # credential must never be copied into the distributable app.
    try:
        claims = json.loads(base64.urlsafe_b64decode(parts[1] + "=" * (-len(parts[1]) % 4)))
        return isinstance(claims, dict) and claims.get("role") == "anon"
    except (binascii.Error, UnicodeError, ValueError):
        return False


def main():
    if os.environ.get("ACTION") != "install" or os.environ.get("CONFIGURATION") != "Release":
        return 0
    if not valid_origin(os.environ.get("NEXT_SUPABASE_URL", "")):
        print("error: Configure the public Supabase HTTPS origin before archiving Next.", file=sys.stderr)
        return 1
    if not public_key(os.environ.get("NEXT_SUPABASE_PUBLISHABLE_KEY", "")):
        print("error: Configure a Supabase publishable or anon key before archiving Next.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
