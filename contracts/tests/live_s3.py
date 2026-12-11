"""Check a private S3-compatible test bucket using one synthetic image."""
import base64
import os
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import uuid4

from boto3 import client
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

PIXEL = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOQi9oCAAHGAS12wgv0AAAAAElFTkSuQmCC"
)


def assert_denied(url):
    try:
        with urlopen(url, timeout=10):
            pass
    except HTTPError as error:
        if error.code in (401, 403, 404):
            return
        raise RuntimeError(f"Unexpected object access status {error.code}") from None
    raise AssertionError("Private object was readable")


def main():
    s3 = client(
        "s3", endpoint_url=os.environ["TRIP_S3_ENDPOINT"], region_name=os.environ["AWS_DEFAULT_REGION"],
        config=Config(signature_version="s3v4", s3={"addressing_style": "path"}),
    )
    object_ref = {"Bucket": os.environ["TRIP_S3_TEST_BUCKET"], "Key": f"trip-poc/{uuid4()}.png"}
    try:
        upload_url = s3.generate_presigned_url(
            "put_object", Params={**object_ref, "ContentType": "image/png"}, ExpiresIn=30,
        )
        upload = Request(upload_url, data=PIXEL, method="PUT", headers={"Content-Type": "image/png"})
        with urlopen(upload, timeout=10) as response:
            assert 200 <= response.status < 300
        assert s3.head_object(**object_ref)["ContentLength"] == len(PIXEL)

        signed_url = s3.generate_presigned_url("get_object", Params=object_ref, ExpiresIn=15)
        with urlopen(signed_url, timeout=10) as response:
            assert response.read() == PIXEL
        assert_denied(signed_url.split("?", 1)[0])
        time.sleep(17)
        assert_denied(signed_url)
    finally:
        s3.delete_object(**object_ref)
    print("Private upload, HEAD, signed read, denial and expiry passed")


if __name__ == "__main__":
    try:
        main()
    except (BotoCoreError, ClientError, URLError, TimeoutError) as error:
        sys.exit(f"Storage probe request failed ({type(error).__name__})")
