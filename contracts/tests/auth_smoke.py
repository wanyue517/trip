"""Test the opt-in auth profile against a fresh database seeded with auth-fixtures.sql."""
import json
from concurrent.futures import ThreadPoolExecutor
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from smoke import BASE_URL

PASSWORD = "Synthetic-password-42"


def call(method, path, payload=None, token=None, expected=200):
    headers = {"Accept": "application/json"}
    if payload is not None:
        headers["Content-Type"] = "application/json"
    if token is not None:
        headers["Authorization"] = f"Bearer {token}"
    body = None if payload is None else json.dumps(payload).encode()
    request = Request(BASE_URL + "/api/v1" + path, data=body, headers=headers, method=method)

    try:
        response = urlopen(request, timeout=10)
    except HTTPError as error:
        response = error
    with response:
        assert response.status == expected, f"{path}: expected {expected}, got {response.status}"
        envelope = json.load(response)
        assert envelope["requestId"] == response.headers["X-Request-Id"]
        assert envelope["code"] == (0 if expected < 400 else expected)
        return envelope.get("data")


def register(username, invite):
    return call("POST", "/auth/register", {
        "username": username, "password": PASSWORD, "inviteCode": invite,
    }, expected=201)


def one_time_invite():
    outcomes = []
    with ThreadPoolExecutor(max_workers=2) as workers:
        def attempt(username):
            request = Request(
                BASE_URL + "/api/v1/auth/register", method="POST",
                data=json.dumps({"username": username, "password": PASSWORD, "inviteCode": "ci-invite-one-time"}).encode(),
                headers={"Content-Type": "application/json"},
            )
            try:
                response = urlopen(request, timeout=10)
            except HTTPError as error:
                response = error
            with response:
                return response.status, json.load(response).get("data")
        outcomes.extend(workers.map(attempt, ["traveler-a", "traveler-b"]))
    assert sorted(status for status, _ in outcomes) == [201, 403]
    return next(data for status, data in outcomes if status == 201)


def verify_preferences(first, other):
    path = "/users/me/preferences"
    defaults = {"homeCity": "", "budget": "UNSPECIFIED", "excludedTransport": [], "pace": "UNSPECIFIED"}
    token, other_token = first["accessToken"], other["accessToken"]
    assert call("GET", path, token=token) == defaults
    call("GET", path, expected=401)
    call("PATCH", path, {"budget": "ECONOMY"}, expected=401)
    for invalid in ({"homeCity": "城" * 81}, {"pace": "FAST"}, {"excludedTransport": [None]}):
        call("PATCH", path, invalid, token=token, expected=400)

    stored = {"homeCity": "成都", "budget": "ECONOMY", "excludedTransport": ["FLIGHT"], "pace": "RELAXED"}
    assert call("PATCH", path, {**stored, "homeCity": " 成都 "}, token=token) == stored
    assert call("GET", path, token=token) == stored
    assert call("GET", path, token=other_token) == defaults

    assert call("PATCH", path, {"budget": "COMFORT"}, token=other_token) == {**defaults, "budget": "COMFORT"}
    cleared = {**stored, "homeCity": "", "excludedTransport": []}
    assert call("PATCH", path, {"homeCity": "", "excludedTransport": []}, token=token) == cleared
    assert call("GET", path, token=token) == cleared
    print("Travel preference defaults, validation, partial updates, clearing and account isolation passed")


def main():
    call("GET", "/users/me", expected=401)
    call("POST", "/auth/register", {
        "username": "uninvited", "password": PASSWORD, "inviteCode": "invalid",
    }, expected=403)
    first = one_time_invite()
    other = register("other-traveler", "ci-invite-other")

    user = first["user"]
    assert isinstance(user["id"], str) and user["id"] != other["user"]["id"]
    assert call("GET", "/users/me", token=first["accessToken"]) == user
    verify_preferences(first, other)
    call("POST", "/auth/login", {"username": user["username"], "password": "invalid"}, expected=401)
    login = call("POST", "/auth/login", {"username": user["username"].upper(), "password": PASSWORD})
    assert login["user"] == user
    head, claims, signature = login["accessToken"].split(".")
    tampered = ".".join((head, claims, ("b" if signature.startswith("a") else "a") + signature[1:]))
    call("GET", "/users/me", token=tampered, expected=401)

    old = login["refreshToken"]
    renewed = call("POST", "/auth/token/refresh", {"refreshToken": old})
    assert renewed["refreshToken"] != old
    assert call("GET", "/users/me", token=renewed["accessToken"]) == user
    call("POST", "/auth/token/refresh", {"refreshToken": old}, expected=401)
    call("POST", "/auth/token/refresh", {"refreshToken": renewed["refreshToken"]}, expected=401)
    call("GET", "/users/me", token=renewed["accessToken"], expected=401)
    assert call("GET", "/users/me", token=other["accessToken"]) == other["user"]

    assert call("POST", "/auth/logout", token=first["accessToken"]) == {"revoked": True}
    call("GET", "/users/me", token=first["accessToken"], expected=401)
    call("POST", "/auth/token/refresh", {"refreshToken": first["refreshToken"]}, expected=401)

    limited = False
    for _ in range(25):
        request = Request(
            BASE_URL + "/api/v1/auth/login", method="POST",
            data=json.dumps({"username": "missing-user", "password": PASSWORD}).encode(),
            headers={"Content-Type": "application/json"},
        )
        try:
            with urlopen(request, timeout=10):
                raise AssertionError("An unknown account accepted login")
        except HTTPError as error:
            with error:
                if error.code == 429:
                    limited = True
                    break
                assert error.code == 401
    assert limited
    print("Invite concurrency, sign-in, bearer verification, rotation, replay, logout and throttling passed")


if __name__ == "__main__":
    main()
