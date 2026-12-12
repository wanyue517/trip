"""Sample approved AMap endpoints using the ten public city pairs."""
import csv
import json
import os
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.error import URLError
from urllib.parse import urlencode
from urllib.request import urlopen

BASE_URL = "https://restapi.amap.com"
SOURCE = {
    "driving": "https://lbs.amap.com/api/webservice/guide/api/newroute",
    "rail": "https://lbs.amap.com/api/webservice/guide/api/direction",
}
TRAIN_NUMBER = re.compile(r"[A-Z]?[0-9]{1,6}(?:[/／][A-Z]?[0-9]{1,6})*")
CASES = Path(__file__).resolve().parents[1] / "fixtures" / "transport-samples.csv"


class ProviderError(Exception):
    """A sanitized provider failure without the request URL or API key."""


def query(path, key, **params):
    query_string = urlencode(dict(params, key=key))
    try:
        with urlopen(f"{BASE_URL}{path}?{query_string}", timeout=12) as response:
            result = json.load(response)
    except (URLError, TimeoutError, ValueError) as error:
        raise ProviderError(type(error).__name__) from None
    if not isinstance(result, dict):
        raise ProviderError("INVALID_RESPONSE")
    if result.get("status") != "1":
        code = str(result.get("infocode", ""))
        raise ProviderError(f"AMAP_{code}" if code.isdecimal() else "AMAP_ERROR")
    return result


def locate(city, key):
    places = query("/v3/geocode/geo", key, address=city, city=city).get("geocodes", [])
    normalized = admin_name(city)
    candidates = set()
    for place in objects(places):
        if normalized not in {admin_name(place.get(field)) for field in ("province", "city", "district")}:
            continue
        location = place.get("location")
        if not isinstance(location, str) or not re.fullmatch(r"-?\d{1,3}(?:\.\d{1,6})?,-?\d{1,3}(?:\.\d{1,6})?", location):
            continue
        longitude, latitude = map(float, location.split(","))
        if -180 <= longitude <= 180 and -90 <= latitude <= 90 and (longitude != 0 or latitude != 0):
            candidates.add(location)
    if not candidates:
        raise ProviderError("PLACE_UNRESOLVED")
    if len(candidates) != 1:
        raise ProviderError("PLACE_AMBIGUOUS")
    return candidates.pop()


def admin_name(value):
    return re.sub(r"[省市区县]$", "", value.strip()) if isinstance(value, str) else ""


def objects(value):
    return [item for item in value if isinstance(item, dict)] if isinstance(value, list) else []


def object_or_empty(value):
    return value if isinstance(value, dict) else {}


def positive(value):
    text = str(value)
    return int(text) if re.fullmatch(r"[1-9][0-9]{0,8}", text) else None


def driving_reference(data):
    for path in objects(object_or_empty(data.get("route")).get("paths")):
        duration = positive(object_or_empty(path.get("cost")).get("duration"))
        distance = positive(path.get("distance"))
        if duration is not None or distance is not None:
            return {"durationSeconds": duration, "distanceMeters": distance, "durationScope": "DRIVING_ROUTE"}
    return None


def rail_reference(data):
    for option in objects(object_or_empty(data.get("route")).get("transits")):
        trips = []
        for segment in objects(option.get("segments")):
            train = object_or_empty(segment.get("railway")).get("trip")
            if isinstance(train, str) and TRAIN_NUMBER.fullmatch(train.strip()):
                trips.append(train.strip())
        if trips:
            return {"durationSeconds": positive(option.get("duration")), "durationScope": "TRANSIT_ITINERARY",
                    "trainNumbers": list(dict.fromkeys(trips))[:8]}
    return None


def sample(case, key):
    result = {
        "id": case["id"],
        "origin": case["origin"],
        "destination": case["destination"],
        "source": SOURCE,
        "checkedAt": datetime.now(timezone.utc).isoformat(),
        "driving": "UNVERIFIED",
        "rail": "UNVERIFIED",
        "references": {"driving": None, "rail": None},
        "priceCny": {"driving": None, "rail": None},
    }
    try:
        origin = locate(case["origin"], key)
        destination = locate(case["destination"], key)
    except ProviderError as error:
        result["error"] = str(error)
        return result
    if origin == destination:
        result["error"] = "SAME_LOCATION"
        return result

    modes = {
        "driving": ("/v5/direction/driving", {"show_fields": "cost"}, driving_reference),
        "rail": ("/v3/direction/transit/integrated", {"city": case["origin"], "cityd": case["destination"]}, rail_reference),
    }
    errors = {}
    for mode, (path, parameters, interpret) in modes.items():
        try:
            reference = interpret(query(path, key, origin=origin, destination=destination, **parameters))
            result["references"][mode] = reference
            if reference is not None:
                result[mode] = "REFERENCE_AVAILABLE"
        except ProviderError as error:
            errors[mode] = str(error)
    if errors:
        result["errors"] = errors
    return result


def main():
    key = os.environ.get("AMAP_WEB_KEY")
    if not key:
        sys.exit("Set AMAP_WEB_KEY for an authorized test account")
    with CASES.open(encoding="utf-8", newline="") as source:
        results = [sample(case, key) for case in csv.DictReader(source)]
    print(json.dumps(results, ensure_ascii=False, indent=2))
    if any("error" in result or "errors" in result for result in results):
        sys.exit(1)


if __name__ == "__main__":
    main()
