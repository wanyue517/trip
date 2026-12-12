package com.wanyue.trip.conversation;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.function.BiFunction;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

class AmapReferencesTest {
    private final JsonMapper json = JsonMapper.builder().build();

    @Test
    void returnsUnknownWhenProviderKeyIsMissing() {
        var source = new Fixture(false, (path, parameters) -> { throw new AssertionError("Unexpected provider call"); });
        var result = new AmapReferences(source).query("成都", "乐山");
        assertEquals(AmapReferences.PlaceStatus.PROVIDER_NOT_CONFIGURED, result.origin().status());
        assertEquals(AmapReferences.Evidence.UNVERIFIED, result.driving().evidence());
        assertNull(result.driving().totalPriceCny());
        assertTrue(source.paths.isEmpty());
    }

    @Test
    void waitsForAQualifiedDistrictBeforeQueryingRoutes() {
        var source = new Fixture(true, (path, parameters) -> {
            if (path.equals(AmapReferences.POI)) { return json.readTree("{\"pois\":[]}"); }
            if (!path.equals(AmapReferences.GEOCODE)) { throw new AssertionError("Unexpected route call"); }
            if ("朝阳区".equals(parameters.get("address"))) {
                return json.readTree("""
                    {"geocodes":[{"formatted_address":"北京市朝阳区","province":"北京市","city":"北京市",
                                  "district":"朝阳区","level":"区县","location":"116.44,39.92"}]}
                    """);
            }
            return city("成都市", "四川省", "104.0665,30.5723");
        });
        var result = new AmapReferences(source).query("成都", "朝阳区");
        assertEquals(AmapReferences.PlaceStatus.NEEDS_CONFIRMATION, result.destination().status());
        assertEquals("北京市朝阳区", result.destination().candidates().get(0).name());
        assertEquals(AmapReferences.Reason.PLACE_UNRESOLVED, result.rail().reason());
    }

    @Test
    void keepsDrivingDistanceButNeverSubstitutesItForRailOrPrice() {
        var source = cityPair((path, parameters) -> switch (path) {
            case AmapReferences.DRIVING -> {
                assertEquals("cost,polyline", parameters.get("show_fields"));
                yield json.readTree("""
                    {"route":{"paths":[{"distance":"145000","cost":{"duration":"7800","tolls":"0"},
                    "steps":[{"polyline":"104.0665,30.5723;104.01,30.1"},{"polyline":"104.01,30.1;103.766,29.552"}]}]}}
                    """);
            }
            case AmapReferences.RAIL -> json.readTree("""
                {"route":{"transits":[{"duration":"6500","segments":[{"bus":{"buslines":[{"name":"地铁1号线"}]}}]}]}}
                """);
            default -> throw new AssertionError("Unexpected endpoint");
        });
        var result = new AmapReferences(source).query("成都", "乐山");
        assertEquals("GCJ-02", result.origin().place().coordinate().crs());
        assertEquals(AmapReferences.Evidence.VERIFIED_REFERENCE, result.driving().evidence());
        assertEquals(7800, result.driving().durationSeconds());
        assertEquals(145000, result.driving().distanceMeters());
        assertNull(result.driving().totalPriceCny());
        assertEquals(java.math.BigDecimal.ZERO, result.driving().tollCny());
        assertEquals(3, result.driving().shape().size());
        assertEquals(result.destination().place().coordinate(), result.driving().shape().get(2));
        assertEquals(AmapReferences.Evidence.UNVERIFIED, result.rail().evidence());
        assertNull(result.rail().durationSeconds());
        assertNull(result.rail().totalPriceCny());
    }

    @Test
    void railwayReferenceSurvivesASeparateDrivingFailure() {
        var source = cityPair((path, parameters) -> {
            if (path.equals(AmapReferences.DRIVING)) { throw new AmapReferences.Unavailable(); }
            assertEquals("成都市", parameters.get("city"));
            assertEquals("乐山市", parameters.get("cityd"));
            assertEquals("all", parameters.get("extensions"));
            return json.readTree("""
                {"route":{"transits":[{"duration":"6400","cost":"91","segments":[{"railway":{"trip":"C6251",
                "spaces":[{"code":"13","cost":"46.50"},{"code":12,"cost":65},{"code":"21","cost":"0"},{"code":"9","cost":"bad"}]}}]}]}}
                """);
        });
        var result = new AmapReferences(source).query("成都", "乐山");
        assertEquals(AmapReferences.Reason.PROVIDER_UNAVAILABLE, result.driving().reason());
        assertEquals(List.of("C6251"), result.rail().trainNumbers());
        assertEquals("TRANSIT_ITINERARY", result.rail().durationScope());
        assertEquals(6400, result.rail().durationSeconds());
        assertEquals(List.of(new AmapReferences.RailFare("C6251", "13", new java.math.BigDecimal("46.50")),
            new AmapReferences.RailFare("C6251", "12", new java.math.BigDecimal("65"))), result.rail().railFares());
        assertNull(result.rail().totalPriceCny());

        var intent = new IntentDetails("成都", "乐山", null, null, 2, List.of(), List.of());
        var route = new BaselineRoutes(new AmapReferences(source)).generate(intent, AmapReferences.Mode.RAIL, () -> true);
        var option = PlanComparison.compare("1", List.of(new PlanComparison.Baseline("1", route)), null, null, false)
            .options().get(0);
        assertEquals(new java.math.BigDecimal("46.50"), option.referenceCosts().lowestRailFareCny());
        assertNull(option.transportBudget().total());
    }

    @Test
    void readsSavedTransportWithoutGeometryOrFareFields() {
        var transport = json.readValue("""
            {"mode":"RAIL","evidence":"VERIFIED_REFERENCE","durationSeconds":6400,"trainNumbers":["C6251"]}
            """, AmapReferences.Transport.class);
        assertTrue(transport.shape().isEmpty());
        assertTrue(transport.railFares().isEmpty());
        assertNull(transport.tollCny());
    }

    @Test
    void matchesQualifiedPoiWithoutUsingAnApproximateGeocode() {
        var source = new Fixture(true, (path, parameters) -> switch (path) {
            case AmapReferences.GEOCODE -> "成都宽窄巷子".equals(parameters.get("address"))
                ? city("成都市", "四川省", "104.0665,30.5723")
                : city("乐山市", "四川省", "103.766,29.552");
            case AmapReferences.POI -> json.readTree("""
                {"pois":[{"name":"宽窄巷子","cityname":"成都市","pname":"四川省","adname":"青羊区","location":"104.057,30.669"}]}
                """);
            default -> json.readTree("{\"route\":{}}");
        });
        var result = new AmapReferences(source).query("成都宽窄巷子", "乐山");
        assertEquals(AmapReferences.PlaceStatus.RESOLVED, result.origin().status());
        assertEquals("宽窄巷子", result.origin().place().name());
        assertEquals("104.057000,30.669000", result.origin().place().coordinate().parameter());
    }

    private Fixture cityPair(BiFunction<String, Map<String, String>, JsonNode> routes) {
        return new Fixture(true, (path, parameters) -> {
            if (!path.equals(AmapReferences.GEOCODE)) { return routes.apply(path, parameters); }
            return "成都".equals(parameters.get("address")) ? city("成都市", "四川省", "104.0665,30.5723")
                : city("乐山市", "四川省", "103.766,29.552");
        });
    }

    private JsonNode city(String name, String province, String coordinate) {
        return json.readTree("""
            {"geocodes":[{"formatted_address":"%s%s","city":"%s","province":"%s","level":"市","location":"%s"}]}
            """.formatted(province, name, name, province, coordinate));
    }

    private static final class Fixture implements AmapReferences.Source {
        private final boolean enabled;
        private final BiFunction<String, Map<String, String>, JsonNode> response;
        private final List<String> paths = new ArrayList<>();

        private Fixture(boolean enabled, BiFunction<String, Map<String, String>, JsonNode> response) {
            this.enabled = enabled;
            this.response = response;
        }

        @Override
        public boolean configured() { return enabled; }

        @Override
        public JsonNode get(String path, Map<String, String> parameters) {
            paths.add(path);
            return response.apply(path, parameters);
        }
    }
}
