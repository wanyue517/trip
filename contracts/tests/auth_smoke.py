"""Test the opt-in auth profile against a fresh database seeded with auth-fixtures.sql."""
import json
import os
from concurrent.futures import ThreadPoolExecutor
from time import monotonic, sleep
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from uuid import uuid4

from smoke import BASE_URL

PASSWORD = "Synthetic-password-42"


def call(method, path, payload=None, token=None, expected=200, request_key=None):
    headers = {"Accept": "application/json"}
    if payload is not None:
        headers["Content-Type"] = "application/json"
    if token is not None:
        headers["Authorization"] = f"Bearer {token}"
    if request_key is not None:
        headers["Idempotency-Key"] = request_key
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


def verify_conversation_history(other):
    path = "/ai/conversations"
    session = call("POST", "/auth/login", {"username": "history-traveler", "password": PASSWORD})
    token = session["accessToken"]
    other_token = other["accessToken"]
    call("GET", path, expected=401)
    call("GET", f"{path}/102/messages", expected=401)
    call("GET", f"{path}?limit=51", token=token, expected=400)
    call("GET", f"{path}?cursor=0", token=token, expected=400)
    assert call("GET", path, token=other_token) == {"list": [], "nextCursor": None}

    first_page = call("GET", f"{path}?limit=1", token=token)
    assert [entry["id"] for entry in first_page["list"]] == ["102"]
    assert first_page["nextCursor"] == "101"
    second_page = call("GET", f"{path}?limit=1&cursor={first_page['nextCursor']}", token=token)
    assert [entry["id"] for entry in second_page["list"]] == ["101"]
    assert second_page["nextCursor"] is None
    assert call("GET", f"{path}/102", token=token) == first_page["list"][0]
    assert call("GET", f"{path}/101/messages", token=token) == {"list": [], "nextCursor": None}

    messages = call("GET", f"{path}/102/messages?limit=2", token=token)
    assert [entry["id"] for entry in messages["list"]] == ["203", "202"]
    assert messages["list"][1]["role"] == "assistant"
    older = call("GET", f"{path}/102/messages?cursor={messages['nextCursor']}", token=token)
    assert [entry["id"] for entry in older["list"]] == ["201"]
    assert older["nextCursor"] is None
    for conversation, credentials in (("102", other_token), ("103", token), ("999", token)):
        call("GET", f"{path}/{conversation}", token=credentials, expected=404)
        call("GET", f"{path}/{conversation}/messages", token=credentials, expected=404)
    print("Conversation and message pagination, archival and account isolation passed")


def verify_conversation_writes(first, other):
    path = "/ai/conversations"
    token, other_token = first["accessToken"], other["accessToken"]
    request_key = str(uuid4())
    draft = {"title": "周末去乐山", "firstMessage": "从成都出发。"}
    call("POST", path, draft, request_key=request_key, expected=401)
    call("POST", path, draft, token=token, expected=400)

    def create_draft(_):
        return call("POST", path, draft, token=token, request_key=request_key, expected=201)

    with ThreadPoolExecutor(max_workers=2) as workers:
        created, replay = workers.map(create_draft, range(2))
    assert created["id"] == replay["id"]
    call("POST", path, {**draft, "firstMessage": "改去大理。"}, token=token, request_key=request_key, expected=409)
    assert [item["id"] for item in call("GET", path, token=token)["list"]] == [created["id"]]
    messages_path = f"{path}/{created['id']}/messages"
    initial = call("GET", messages_path, token=token)["list"]
    assert [(item["role"], item["content"]) for item in initial] == [("user", draft["firstMessage"])]

    message = {"clientMessageId": str(uuid4()), "content": "一共两位旅客。"}
    call("POST", messages_path, message, token=other_token, expected=404)
    call("POST", messages_path, {**message, "content": " "}, token=token, expected=400)

    def send_message(_):
        return call("POST", messages_path, message, token=token, expected=201)

    with ThreadPoolExecutor(max_workers=2) as workers:
        sent, repeated = workers.map(send_message, range(2))
    assert sent == repeated
    call("POST", messages_path, {**message, "content": "一共三位旅客。"}, token=token, expected=409)
    assert [item["id"] for item in call("GET", messages_path, token=token)["list"]] == [sent["id"], initial[0]["id"]]
    print("Conversation creation, first-message atomicity, concurrent replay, conflict and ownership checks passed")
    return created["id"], sent["id"]


def verify_intent_snapshots(first, other, conversation_id, message_id):
    current_path = f"/ai/conversations/{conversation_id}/intent"
    parse_path = "/ai/intents/parse"
    token, other_token = first["accessToken"], other["accessToken"]
    parse = {"conversationId": conversation_id, "messageId": message_id, "baseIntentVersion": 0,
             "timeZone": "Asia/Shanghai", "mode": "MANUAL"}
    assert call("GET", current_path, token=token) == {"intent": None}
    call("POST", parse_path, parse, expected=401)
    call("POST", parse_path, parse, token=other_token, expected=404)
    call("POST", parse_path, {**parse, "timeZone": "Not/AZone"}, token=token, expected=400)
    draft = call("POST", parse_path, parse, token=token)
    assert draft["status"] == "DRAFT" and draft["version"] == 1 and draft["sourceMessageId"] == message_id
    call("POST", parse_path, parse, token=token, expected=409)
    confirm_path = f"/ai/intents/{draft['id']}"
    fields = {"origin": "成都", "destination": "乐山", "startDate": None, "endDate": None, "days": 2,
              "mustVisit": ["乐山大佛"], "excluded": ["峨眉山"]}
    call("PATCH", confirm_path, fields, token=other_token, expected=404)
    for invalid in ({"origin": None}, {"excluded": ["乐山大佛"]},
                    {"startDate": "2027-02-03", "endDate": "2027-02-02"},
                    {"startDate": "2027-02-03", "endDate": "2027-02-05"}):
        call("PATCH", confirm_path, {**fields, **invalid}, token=token, expected=400)
    confirmed = call("PATCH", confirm_path, fields, token=token)
    assert confirmed["version"] == 2 and confirmed["status"] == "CONFIRMED" and confirmed["details"] == fields
    assert call("PATCH", confirm_path, fields, token=token) == confirmed
    assert call("GET", current_path, token=token) == {"intent": confirmed}
    call("GET", current_path, token=other_token, expected=404)
    newer = call("POST", f"/ai/conversations/{conversation_id}/messages", {
        "clientMessageId": str(uuid4()), "content": "改为三天。",
    }, token=token, expected=201)
    call("PATCH", f"/ai/intents/{confirmed['id']}", fields, token=token, expected=409)
    updated = call("POST", parse_path, {**parse, "messageId": newer["id"], "baseIntentVersion": 2}, token=token)
    assert updated["status"] == "DRAFT" and updated["version"] == 3 and updated["details"] == fields
    print("Intent ownership, validation, versioning, confirmation replay and stale-message protection passed")
    return updated["id"], call("PATCH", f"/ai/intents/{updated['id']}", {**fields, "days": 3}, token=token)["id"]


def job_events(path, token, cursor):
    request = Request(BASE_URL + "/api/v1" + path, headers={
        "Accept": "text/event-stream", "Authorization": f"Bearer {token}", "Last-Event-ID": str(cursor),
    })
    events, record = [], {}
    with urlopen(request, timeout=10) as response:
        assert response.headers.get_content_type() == "text/event-stream"
        for raw in response:
            line = raw.decode().rstrip("\r\n")
            if not line:
                if record:
                    events.append((int(record["id"]), record["event"], json.loads(record["data"])))
                    record = {}
            elif not line.startswith(":"):
                key, _, value = line.partition(":")
                record[key] = value.lstrip()
    return events


def verify_planning_jobs(first, other, draft_id, confirmed_id):
    path = "/planning/jobs"
    token, other_token = first["accessToken"], other["accessToken"]
    request_key = str(uuid4())
    payload = {"kind": "PREPARE", "intentId": confirmed_id}
    call("POST", path, {**payload, "intentId": draft_id}, token=token, request_key=request_key, expected=409)
    call("POST", path, payload, token=other_token, request_key=request_key, expected=404)
    created = call("POST", path, payload, token=token, request_key=request_key, expected=202)
    assert created["state"] == "QUEUED" and created["lastSeq"] == 1
    repeated = call("POST", path, payload, token=token, request_key=request_key, expected=202)
    assert repeated["id"] == created["id"]
    call("POST", path, {**payload, "intentId": draft_id}, token=token, request_key=request_key, expected=409)
    job_path = f"{path}/{created['id']}"
    call("GET", job_path, token=other_token, expected=404)
    call("POST", f"{job_path}/cancel", token=other_token, expected=404)

    deadline = monotonic() + 8
    while True:
        status = call("GET", job_path, token=token)
        if status["state"] not in {"QUEUED", "RUNNING"}:
            break
        assert monotonic() < deadline, "the worker did not finish preparing the intent"
        sleep(0.2)
    assert status["state"] == "SUCCEEDED" and status["stage"] == "INPUT_READY" and status["candidateIds"] == []
    assert call("GET", f"{path}?intentId={confirmed_id}", token=token) == {"job": status}
    assert call("GET", f"{path}?intentId={confirmed_id}", token=other_token) == {"job": None}
    for credentials, cursor, code in ((other_token, 0, 404), (token, status["lastSeq"] + 1, 400)):
        try:
            job_events(f"{job_path}/events", credentials, cursor)
        except HTTPError as error:
            assert error.code == code
            error.close()
        else:
            raise AssertionError(f"Event stream unexpectedly accepted a request expected to return {code}")
    all_events = job_events(f"{job_path}/events", token, 0)
    assert [name for _, name, _ in all_events] == ["queued", "progress", "completed"]
    assert [seq for seq, _, _ in all_events] == list(range(1, status["lastSeq"] + 1))
    assert job_events(f"{job_path}/events", token, 1) == all_events[1:]
    assert call("POST", f"{job_path}/cancel", token=token) == status

    retry = call("POST", path, payload, token=token, request_key=str(uuid4()), expected=202)
    retry_path = f"{path}/{retry['id']}"
    canceled = call("POST", f"{retry_path}/cancel", token=token)
    assert canceled["state"] in {"CANCELED", "SUCCEEDED"}
    assert call("POST", f"{retry_path}/cancel", token=token) == canceled
    terminal = job_events(f"{retry_path}/events", token, canceled["lastSeq"] - 1)
    assert terminal == [(canceled["lastSeq"], "canceled" if canceled["state"] == "CANCELED" else "completed", canceled)]
    print("Planning job ownership, idempotency, worker execution, terminal cancellation and SSE replay passed")

    if not os.environ.get("AMAP_WEB_KEY", "").strip():
        payload = {"kind": "BASELINE_DRIVING", "intentId": confirmed_id}
        baseline = call("POST", path, payload, token=token, request_key=str(uuid4()), expected=202)
        baseline_path = f"{path}/{baseline['id']}"
        deadline = monotonic() + 8
        while baseline["state"] in {"QUEUED", "RUNNING"}:
            assert monotonic() < deadline, "the worker did not save the baseline"
            sleep(0.2)
            baseline = call("GET", baseline_path, token=token)
        assert baseline["state"] == "PARTIAL" and baseline["stage"] == "BASELINE_PARTIAL"
        assert call("GET", f"{path}?intentId={confirmed_id}&kind=BASELINE_DRIVING", token=token) == {"job": baseline}
        call("GET", f"{baseline_path}/plans", token=other_token, expected=404)
        candidates = call("GET", f"{baseline_path}/plans", token=token)["list"]
        assert [item["id"] for item in candidates] == baseline["candidateIds"]
        route = candidates[0]["route"]
        assert [stop["name"] for stop in route["stops"]] == ["成都", "乐山大佛", "乐山"]
        assert route["mode"] == "DRIVING" and route["unknownLegCount"] == 2
        assert route["doorToDoorSeconds"] is None and route["totalPriceCny"] is None
        options_path = f"/planning/intents/{confirmed_id}/options"
        call("POST", options_path, {}, expected=401)
        call("POST", options_path, {}, token=other_token, expected=404)
        call("POST", options_path, {"strictBudget": True}, token=token, expected=400)
        call("POST", options_path, {"groupBudgetCny": -1}, token=token, expected=400)
        comparison = call("POST", options_path, {"groupBudgetCny": 300, "strictBudget": True}, token=token)
        assert comparison["intentId"] == confirmed_id and comparison["baselineCount"] == 1
        assert comparison["state"] == "PARTIAL" and comparison["discardedInvalid"] == 0
        assert comparison["explanation"] == {"status": "NOT_REQUESTED", "notes": []}
        assert comparison["excludedByBudget"] == 0 and len(comparison["options"]) == 1
        option = comparison["options"][0]
        assert option["sourceJobId"] == baseline["id"] and option["strategy"] == "REFERENCE_ONLY"
        assert option["unknownLegs"] == 2 and option["inTransitSeconds"] is None
        assert option["transportBudget"]["total"] is None and option["budgetAssessment"] == "NEEDS_VERIFICATION"
        if not os.environ.get("TRIP_MODEL_ENDPOINT", "").strip():
            explained = call("POST", options_path, {
                "groupBudgetCny": 300, "strictBudget": True, "includeExplanation": True,
            }, token=token)
            assert explained["state"] == "PARTIAL" and explained["options"] == comparison["options"]
            assert explained["explanation"] == {"status": "UNAVAILABLE", "notes": []}
        detours = {"candidates": ["成都", "峨眉山", "资阳"], "stayMinutes": 60, "lockedLegs": [0]}
        call("POST", f"{baseline_path}/detours", detours, token=other_token, expected=404)
        call("POST", f"{baseline_path}/detours", {**detours, "lockedLegs": [2]}, token=token, expected=400)
        report = call("POST", f"{baseline_path}/detours", detours, token=token)
        assert [item["status"] for item in report["proposals"]] == ["DUPLICATE", "EXCLUDED", "PLACE_UNRESOLVED"]
        assert all(item["detourSeconds"] is None and item["indicativeScore"] is None
                   for item in report["proposals"])
        assert report["comparison"] == call("POST", options_path, {}, token=token)
        print("Baseline worker, route comparison, ownership and unknown estimates passed")


def verify_baseline_batch(first, other):
    token, other_token = first["accessToken"], other["accessToken"]
    conversation = call("POST", "/ai/conversations", {"title": "Batch planning", "firstMessage": "成都到乐山"},
                        token=token, request_key=str(uuid4()), expected=201)
    draft = call("POST", "/ai/intents/parse", {
        "conversationId": conversation["id"], "baseIntentVersion": 0, "timeZone": "Asia/Shanghai", "mode": "MANUAL",
    }, token=token)
    fields = {"origin": "成都", "destination": "乐山", "startDate": None, "endDate": None, "days": 2,
              "mustVisit": [], "excluded": []}
    confirmed = call("PATCH", f"/ai/intents/{draft['id']}", fields, token=token)
    path = f"/planning/intents/{confirmed['id']}/baselines"
    key = str(uuid4())
    assert call("GET", path, token=token) == {"driving": None, "rail": None}
    call("GET", path, token=other_token, expected=404)
    call("POST", path, token=other_token, request_key=key, expected=404)
    call("POST", f"/planning/intents/{draft['id']}/baselines", token=token, request_key=key, expected=409)

    def submit(_):
        batch = call("POST", path, token=token, request_key=key, expected=202)
        assert batch["driving"]["kind"] == "BASELINE_DRIVING" and batch["rail"]["kind"] == "BASELINE_RAIL"
        return tuple(batch[mode]["id"] for mode in ("driving", "rail"))

    with ThreadPoolExecutor(max_workers=2) as workers:
        left, right = workers.map(submit, range(2))
    assert left == right and left[0] != left[1]
    deadline = monotonic() + 10
    while True:
        batch = call("GET", path, token=token)
        if all(job["state"] == "PARTIAL" for job in batch.values()):
            break
        assert monotonic() < deadline, "both baseline jobs did not finish"
        sleep(0.2)
    assert submit(None) == left
    report = call("POST", f"/planning/intents/{confirmed['id']}/options", {}, token=token)
    assert {option["sourceJobId"] for option in report["options"]} == set(left)
    print("Baseline batch ownership, atomic submission, concurrent replay and comparison passed")


def verify_conversation_guide(first, other):
    token, other_token = first["accessToken"], other["accessToken"]
    conversation = call("POST", "/ai/conversations", {"title": "乐山散心", "firstMessage": "我想去乐山"},
                        token=token, request_key=str(uuid4()), expected=201)
    path = f"/ai/conversations/{conversation['id']}"
    guide = f"{path}/guide"
    zone = {"timeZone": "Asia/Shanghai"}
    call("POST", guide, zone, token=other_token, expected=404)
    first_turn = call("POST", guide, zone, token=token)
    assert first_turn["state"] == "ASKING" and first_turn["reply"]["content"] == "你打算从哪里出发？"
    assert call("POST", guide, zone, token=token) == first_turn

    origin = call("POST", f"{path}/messages", {"clientMessageId": str(uuid4()), "content": "成都"}, token=token, expected=201)
    second = call("POST", guide, {**zone, "messageId": origin["id"]}, token=token)
    assert second["state"] == "ASKING" and second["reply"]["content"].startswith("这次想玩几天？")
    duration = call("POST", f"{path}/messages", {
        "clientMessageId": str(uuid4()), "content": "玩两天，只坐高铁",
    }, token=token, expected=201)
    call("POST", guide, {**zone, "messageId": origin["id"]}, token=token, expected=409)
    third = call("POST", guide, {**zone, "messageId": duration["id"]}, token=token)
    assert third["state"] == "PLANNING"
    assert third["intent"]["details"]["origin"] == "成都" and third["intent"]["details"]["destination"] == "乐山"
    assert third["intent"]["details"]["days"] == 2
    batch_path = f"/planning/intents/{third['intent']['id']}/baselines"
    batch = call("GET", batch_path, token=token)
    assert batch["driving"] is None and batch["rail"]["kind"] == "BASELINE_RAIL"
    assert call("POST", guide, zone, token=token)["reply"]["id"] == third["reply"]["id"]
    assert call("GET", batch_path, token=token)["rail"]["id"] == batch["rail"]["id"]
    history = call("GET", f"{path}/messages", token=token)["list"]
    assert [message["role"] for message in reversed(history)] == ["user", "assistant"] * 3
    print("Conversation guide questions, persisted replies, ownership, replay and automatic rail planning passed")
    return batch["rail"]["id"]


def verify_saved_trips(first, other, job_id):
    token, other_token = first["accessToken"], other["accessToken"]
    call("GET", "/trips", expected=401)
    assert call("GET", "/trips", token=token)["list"] == []
    call("POST", "/trips", {}, token=token, expected=400)
    body = {"sourceJobId": int(job_id)}
    call("POST", "/trips", body, token=other_token, expected=404)

    job_path = f"/planning/jobs/{job_id}"
    deadline = monotonic() + 30
    while True:
        job = call("GET", job_path, token=token)
        if job["state"] not in {"QUEUED", "RUNNING"}:
            break
        assert monotonic() < deadline, job
        sleep(0.2)
    assert job["state"] in {"SUCCEEDED", "PARTIAL"}, job
    route = call("GET", f"{job_path}/plans", token=token)["list"][0]["route"]

    with ThreadPoolExecutor(max_workers=2) as workers:
        results = list(workers.map(lambda _: call("POST", "/trips", body, token=token), range(2)))
    saved = results[0]
    assert saved == results[1]
    summary = saved["summary"]
    assert summary["title"] == "乐山之旅" and summary["state"] == "DRAFT" and summary["version"] == 1
    assert saved["snapshot"]["route"] == route
    assert saved["snapshot"]["intent"]["days"] == 2
    path = f"/trips/{summary['id']}"
    assert call("GET", path, token=token) == saved
    assert call("GET", "/trips", token=token) == {"list": [summary], "nextCursor": None}
    assert call("GET", f"/trips?cursor={summary['id']}", token=token)["list"] == []
    assert call("GET", "/trips", token=other_token)["list"] == []
    call("GET", path, token=other_token, expected=404)
    print("Saved trip creation, concurrent replay, account isolation, list and snapshot read passed")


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
    verify_conversation_history(other)
    conversation_id, message_id = verify_conversation_writes(first, other)
    draft_id, confirmed_id = verify_intent_snapshots(first, other, conversation_id, message_id)
    references = f"/planning/intents/{confirmed_id}/references"
    call("GET", references, expected=401)
    call("GET", references, token=other["accessToken"], expected=404)
    call("GET", f"/planning/intents/{draft_id}/references", token=first["accessToken"], expected=409)
    verify_planning_jobs(first, other, draft_id, confirmed_id)
    if not os.environ.get("AMAP_WEB_KEY", "").strip():
        verify_baseline_batch(first, other)
        if not os.environ.get("TRIP_MODEL_ENDPOINT", "").strip():
            job_id = verify_conversation_guide(first, other)
            verify_saved_trips(first, other, job_id)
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
