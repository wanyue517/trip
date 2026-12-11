"""Check the packaged local app against the PoC contract using only the standard library."""
import json
import os
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

BASE_URL = os.environ.get("TRIP_POC_BASE_URL", "http://127.0.0.1:8080")


def get(path, headers=None):
    with urlopen(Request(BASE_URL + path, headers=headers or {}), timeout=3) as response:
        return response.headers, response.read()


def wait_for_readiness():
    deadline = time.monotonic() + 60
    while True:
        try:
            _, body = get("/actuator/health/readiness")
            assert json.loads(body)["status"] == "UP"
            return
        except (URLError, TimeoutError):
            if time.monotonic() >= deadline:
                raise
            time.sleep(1)


def main():
    wait_for_readiness()
    _, health = get("/actuator/health")
    assert json.loads(health)["status"] == "UP"
    headers, body = get("/api/v1/poc/status")
    payload = json.loads(body)
    assert payload["code"] == 0 and payload["data"]["database"] == "UP"
    assert payload["requestId"] == headers["X-Request-Id"]

    try:
        get("/api/v1/poc/protected")
    except HTTPError as error:
        assert error.code == 401
    else:
        raise AssertionError("The protected endpoint accepted an anonymous request")

    headers, stream = get("/api/v1/poc/events", {"Last-Event-ID": "1"})
    assert headers.get_content_type() == "text/event-stream"
    lines = stream.decode("utf-8").splitlines()
    assert [line for line in lines if line.startswith("id:")] == ["id:2", "id:3"]
    events = [json.loads(line[5:]) for line in lines if line.startswith("data:")]
    assert [event["seq"] for event in events] == [2, 3]
    assert events[0]["message"] == "正在核实交通"
    print("Packaged application smoke passed")


if __name__ == "__main__":
    main()
