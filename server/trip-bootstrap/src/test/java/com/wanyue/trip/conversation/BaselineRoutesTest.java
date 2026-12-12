package com.wanyue.trip.conversation;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

class BaselineRoutesTest {
    private final JsonMapper json = JsonMapper.builder().build();

    @Test
    void keepsConfirmedOrderAndAddsDrivingAccessAtEachEnd() {
        var route = routes(false).generate(intent(List.of("眉山"), List.of()), AmapReferences.Mode.DRIVING, () -> true);
        assertEquals(List.of("成都", "眉山", "乐山"), route.stops().stream().map(BaselineRoutes.Stop::name).toList());
        assertEquals(List.of(0, 1), route.legs().stream().map(BaselineRoutes.Leg::from).toList());
        assertEquals(List.of(1, 2), route.legs().stream().map(BaselineRoutes.Leg::to).toList());
        assertEquals(Long.valueOf(4800), route.doorToDoorSeconds());
        assertNull(route.totalPriceCny());
    }

    @Test
    void addsOnlyBoardingBufferToTransitAndKeepsMissingRailTimeUnknown() {
        var route = routes(true).generate(intent(List.of("眉山"), List.of()), AmapReferences.Mode.RAIL, () -> true);
        assertEquals(Long.valueOf(3600), route.knownTravelSeconds());
        assertNull(route.doorToDoorSeconds());
        assertEquals(1, route.unknownLegCount());
        var first = route.legs().get(0);
        assertEquals(Integer.valueOf(0), first.accessSeconds());
        assertEquals(Integer.valueOf(1800), first.boardingSeconds());
        assertEquals(BaselineRoutes.LegStatus.DURATION_UNVERIFIED, route.legs().get(1).status());
    }

    @Test
    void blocksAnExcludedAliasAndStopsAfterCancellation() {
        var baseline = routes(false);
        var route = baseline.generate(intent(List.of("眉山"), List.of("眉山市")), AmapReferences.Mode.DRIVING, () -> true);
        assertEquals(List.of(BaselineRoutes.LegStatus.EXCLUDED_STOP, BaselineRoutes.LegStatus.EXCLUDED_STOP),
            route.legs().stream().map(BaselineRoutes.Leg::status).toList());
        assertNull(route.knownTravelSeconds());
        assertNull(baseline.generate(intent(List.of(), List.of()), AmapReferences.Mode.DRIVING, () -> false));
    }

    private IntentDetails intent(List<String> stops, List<String> excluded) {
        return new IntentDetails("成都", "乐山", null, null, 2, stops, excluded);
    }

    private BaselineRoutes routes(boolean missingSecondRail) {
        return new BaselineRoutes(new AmapReferences(new AmapReferences.Source() {
            @Override
            public boolean configured() { return true; }

            @Override
            public JsonNode get(String path, Map<String, String> parameters) {
                return switch (path) {
                    case AmapReferences.GEOCODE -> {
                        String city = parameters.get("address");
                        int latitude = switch (city) {
                            case "成都" -> 31;
                            case "眉山" -> 30;
                            default -> 29;
                        };
                        yield json.readTree("""
                            {"geocodes":[{"formatted_address":"四川省%s市","province":"四川省",
                                          "city":"%s市","level":"市","location":"104,%d"}]}
                            """.formatted(city, city, latitude));
                    }
                    case AmapReferences.DRIVING -> json.readTree("""
                        {"route":{"paths":[{"distance":"20000","cost":{"duration":"1200"}}]}}
                        """);
                    case AmapReferences.RAIL -> missingSecondRail && "眉山市".equals(parameters.get("city"))
                        ? json.readTree("{\"route\":{\"transits\":[]}}")
                        : json.readTree("""
                            {"route":{"transits":[{"duration":"1800","segments":[{"railway":{"trip":"C6151"}}]}]}}
                            """);
                    default -> throw new AssertionError("Unexpected provider call: " + path);
                };
            }
        }));
    }
}
