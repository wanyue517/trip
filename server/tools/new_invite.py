"""Create a private one-use invitation and its corresponding SQL insert."""
import argparse
import hashlib
import secrets


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hours", type=int, default=24)
    args = parser.parse_args()
    if not 1 <= args.hours <= 168:
        parser.error("--hours must be between 1 and 168")

    code = f"{secrets.randbelow(1_000_000):06d}"
    digest = hashlib.sha256(code.encode()).hexdigest()
    invite_id = secrets.randbelow((1 << 63) - 1) + 1
    print(f"Invitation: {code}")
    print("SQL for the auth database:")
    print("INSERT INTO auth_invite(id, code_hash, expires_at, max_uses)")
    print(f"VALUES ({invite_id}, UNHEX('{digest}'), UTC_TIMESTAMP(3) + INTERVAL {args.hours} HOUR, 1);")


if __name__ == "__main__":
    main()
