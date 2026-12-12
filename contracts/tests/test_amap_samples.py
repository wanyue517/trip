import unittest
from unittest.mock import patch

from live_amap import ProviderError, locate, sample

CASE = {"id": "T03", "origin": "成都", "destination": "乐山"}


class AmapSampleTest(unittest.TestCase):
    def test_driving_failure_does_not_erase_rail_reference(self):
        def provider(path, key, **parameters):
            if path.endswith("driving"):
                raise ProviderError("TIMEOUT")
            self.assertEqual(parameters["city"], "成都")
            return {"route": {"transits": [{"duration": "4620", "segments": [
                {"railway": {"trip": "C6251"}}, {"railway": {"trip": "C6251"}},
            ]}]}}

        with patch("live_amap.locate", side_effect=["104,30", "103,29"]), patch("live_amap.query", side_effect=provider):
            result = sample(CASE, "fixture-key")
        self.assertEqual(result["driving"], "UNVERIFIED")
        self.assertEqual(result["rail"], "REFERENCE_AVAILABLE")
        self.assertEqual(result["references"]["rail"], {
            "durationSeconds": 4620, "durationScope": "TRANSIT_ITINERARY", "trainNumbers": ["C6251"],
        })
        self.assertEqual(result["errors"], {"driving": "TIMEOUT"})
        self.assertEqual(result["priceCny"], {"driving": None, "rail": None})

    def test_driving_tolls_and_bus_options_do_not_create_a_total_price_or_rail_quote(self):
        driving = {"route": {"paths": [{"distance": "160000", "cost": {"duration": "9000", "tolls": "0"}}]}}
        transit = {"route": {"transits": [{"duration": "4100", "segments": [
            {"bus": {"buslines": [{"name": "地铁1号线"}]}}, {"railway": {"trip": "待定"}},
        ]}]}}
        with patch("live_amap.locate", side_effect=["104,30", "103,29"]), patch("live_amap.query", side_effect=[driving, transit]):
            result = sample(CASE, "fixture-key")
        self.assertEqual(result["references"]["driving"], {
            "durationSeconds": 9000, "distanceMeters": 160000, "durationScope": "DRIVING_ROUTE",
        })
        self.assertEqual(result["rail"], "UNVERIFIED")
        self.assertIsNone(result["references"]["rail"])
        self.assertIsNone(result["priceCny"]["driving"])

    def test_ambiguous_geocodes_do_not_choose_first(self):
        places = {"geocodes": [{"city": "长春市", "district": "朝阳区", "location": "125,43"},
                              {"city": "北京市", "district": "朝阳区", "location": "116,39"}]}
        with patch("live_amap.query", return_value=places), self.assertRaisesRegex(ProviderError, "PLACE_AMBIGUOUS"):
            locate("朝阳区", "fixture-key")
