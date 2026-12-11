"""Sample approved AMap endpoints using the ten public city pairs."""
import csv
import json
import os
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
    if result.get("status") != "1":
        code = str(result.get("infocode", ""))
        raise ProviderError(f"AMAP_{code}" if code.isdecimal() else "AMAP_ERROR")
    return result


def locate(city, key):
    places = query("/v3/geocode/geo", key, address=city, city=city).get("geocodes", [])
    if not places or not places[0].get("location"):
        raise ProviderError("PLACE_UNRESOLVED")
    return places[0]["location"]


def sample(case, key):
    result = {
        "id": case["id"],
        "origin": case["origin"],
        "destination": case["destination"],
        "source": SOURCE,
        "checkedAt": datetime.now(timezone.utc).isoformat(),
        "driving": "UNVERIFIED",
        "rail": "UNVERIFIED",
    }
    try:
        origin = locate(case["origin"], key)
        destination = locate(case["destination"], key)
        driving = query("/v5/direction/driving", key, origin=origin, destination=destination)
        if driving.get("route", {}).get("paths"):
            result["driving"] = "REFERENCE_AVAILABLE"
        transit = query(
            "/v3/direction/transit/integrated", key,
            origin=origin, destination=destination, city=case["origin"], cityd=case["destination"],
        )
        for option in transit.get("route", {}).get("transits", []):
            for segment in option.get("segments", []):
                railway = segment.get("railway")
                if isinstance(railway, dict) and railway.get("trip"):
                    result["rail"] = "REFERENCE_AVAILABLE"
    except ProviderError as error:
        result["error"] = str(error)
    return result


def main():
    key = os.environ.get("AMAP_WEB_KEY")
    if not key:
        sys.exit("Set AMAP_WEB_KEY for an authorized test account")
    with CASES.open(encoding="utf-8", newline="") as source:
        results = [sample(case, key) for case in csv.DictReader(source)]
    print(json.dumps(results, ensure_ascii=False, indent=2))
    if any("error" in result for result in results):
        sys.exit(1)


if __name__ == "__main__":
    main()
