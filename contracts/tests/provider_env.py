"""Validate live M0 probe settings without exposing their values."""
import argparse
import os
from urllib.parse import urlsplit

REQUIRED = {
    "amap": ("AMAP_WEB_KEY",),
    "model": ("TRIP_MODEL_ENDPOINT", "TRIP_MODEL_NAME", "TRIP_MODEL_KEY"),
    "storage": (
        "TRIP_S3_ENDPOINT", "TRIP_S3_TEST_BUCKET", "AWS_DEFAULT_REGION",
        "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY",
    ),
}
ENDPOINT = {"model": "TRIP_MODEL_ENDPOINT", "storage": "TRIP_S3_ENDPOINT"}


def issues(provider, environment):
    errors = []
    for name in REQUIRED[provider]:
        if not environment.get(name, "").strip():
            errors.append(f"Missing {name} in the m0-providers environment")

    endpoint = ENDPOINT.get(provider)
    if endpoint and environment.get(endpoint, "").strip():
        address = environment[endpoint]
        try:
            url = urlsplit(address)
            valid = (
                address == address.strip()
                and not any(char.isspace() for char in address)
                and url.scheme == "https"
                and bool(url.hostname)
                and url.port != 0
                and url.username is None
                and url.password is None
                and not url.query
                and not url.fragment
            )
        except ValueError:
            valid = False
        if not valid:
            errors.append(f"{endpoint} must be an HTTPS URL without credentials, a query, or a fragment")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("provider", choices=REQUIRED)
    provider = parser.parse_args().provider
    errors = issues(provider, os.environ)
    if errors:
        parser.exit(1, "\n".join(errors) + "\n")


if __name__ == "__main__":
    main()
