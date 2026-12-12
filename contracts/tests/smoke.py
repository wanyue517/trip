"""Check the packaged local app against the PoC contract using only the standard library."""
import codecs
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


def replay(cursor):
    request = Request(BASE_URL + "/api/v1/poc/events", headers={"Last-Event-ID": str(cursor)})
    decoder = codecs.getincrementaldecoder("utf-8")()
    with urlopen(request, timeout=3) as response:
        assert response.headers.get_content_type() == "text/event-stream"
        chunks = [decoder.decode(chunk) for chunk in iter(lambda: response.read(1), b"")]
    return ("".join(chunks) + decoder.decode(b"", final=True)).splitlines()


def main():
    wait_for_readiness()
    _, health = get("/actuator/health")
    assert json.loads(health)["status"] == "UP"
    is_poc = os.environ.get("SPRING_PROFILES_ACTIVE", "poc") == "poc"
    headers, body = get("/api/v1/poc/status" if is_poc else "/api/v1/status")
    payload = json.loads(body)
    assert payload["code"] == 0 and payload["data"]["database"] == "UP"
    assert payload["requestId"] == headers["X-Request-Id"]

    try:
        get("/api/v1/poc/protected")
    except HTTPError as error:
        assert error.code == 401
        denied = json.loads(error.read())
        assert denied["code"] == 401
        assert denied["requestId"] == error.headers["X-Request-Id"]
        assert denied["data"] is None
    else:
        raise AssertionError("The protected endpoint accepted an anonymous request")

    if is_poc:
        try:
            get("/api/v1/poc/events", {"Last-Event-ID": "invalid"})
        except HTTPError as error:
            assert error.code == 400
            assert json.loads(error.read())["requestId"] == error.headers["X-Request-Id"]
        else:
            raise AssertionError("An invalid SSE cursor should return 400")
        lines = replay(1)
        assert [line for line in lines if line.startswith("id:")] == ["id:2", "id:3"]
        events = [json.loads(line[5:]) for line in lines if line.startswith("data:")]
        assert [event["seq"] for event in events] == [2, 3]
        assert events[0]["message"] == "正在核实交通"
        assert not replay(3)
    else:
        assert int(payload["data"]["schemaVersion"]) == 8
    print("Packaged application smoke passed")


if __name__ == "__main__":
    main()
