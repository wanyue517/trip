package com.wanyue.trip.conversation;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.math.BigDecimal;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

class DetourEvaluatorTest {
    @Test
    void recalculatesTheOriginalLegAndSeparatesTimeAtTheStop() {
        var source = new Fixture(2700);
        var results = evaluator(source).evaluate(baseline(), intent(), List.of("顺路", "近处"), 60, Set.of(), () -> true);
        var result = results.get(0);
        assertEquals(DetourEvaluator.Status.WITHIN_DETOUR_LIMIT, result.status());
        assertEquals(Integer.valueOf(0), result.from());
        assertEquals(Integer.valueOf(1), result.to());
        assertEquals(Long.valueOf(7200), result.baselineSeconds());
        assertEquals(Long.valueOf(7800), result.insertedSeconds());
        assertEquals(Long.valueOf(600), result.detourSeconds());
        assertEquals(Long.valueOf(4200), result.extraWithStaySeconds());
        assertEquals(1, result.scoredDimensions());
        assertTrue(result.indicativeScore() < 60);
        assertEquals(1, source.originalCalls);
    }

    @Test
    void screensFarawayLockedExcludedAndAlreadyPresentPlaces() {
        var source = new Fixture(2700);
        var results = evaluator(source).evaluate(baseline(), intent(), List.of("远方", "顺路", "避开", "起点"),
            60, Set.of(0), () -> true);
        assertEquals(List.of(DetourEvaluator.Status.OUTSIDE_CORRIDOR, DetourEvaluator.Status.LOCKED,
            DetourEvaluator.Status.EXCLUDED, DetourEvaluator.Status.DUPLICATE),
            results.stream().map(DetourEvaluator.Proposal::status).toList());
        assertEquals(0, source.transportCalls);
    }

    @Test
    void neverScoresTravelWithMissingReferencesOrAThresholdBreach() {
        var unavailable = evaluator(new Fixture(null)).evaluate(baseline(), intent(), List.of("顺路"), 60, Set.of(),
            () -> true).get(0);
        assertEquals(DetourEvaluator.Status.TRANSPORT_UNVERIFIED, unavailable.status());
        assertNull(unavailable.indicativeScore());
        var excessive = evaluator(new Fixture(4000)).evaluate(baseline(), intent(), List.of("顺路"), 60, Set.of(),
            () -> true).get(0);
        assertEquals(DetourEvaluator.Status.OVER_DETOUR_LIMIT, excessive.status());
        assertEquals(Long.valueOf(3200), excessive.detourSeconds());
        assertNull(excessive.indicativeScore());
    }

    private static DetourEvaluator evaluator(Fixture source) {
        var references = new AmapReferences(source);
        return new DetourEvaluator(references, new BaselineRoutes(references));
    }

    private static IntentDetails intent() {
        return new IntentDetails("起点", "终点", null, null, 2, List.of(), List.of("避开"));
    }

    private static BaselineRoutes.Route baseline() {
        return new BaselineRoutes.Route(AmapReferences.Mode.DRIVING,
            List.of(stop(0, "起点", 100), stop(1, "终点", 101)),
            List.of(new BaselineRoutes.Leg(0, 1, BaselineRoutes.LegStatus.ESTIMATED, null, 600, 600, 0, 10_000L)),
            10_000L, 10_000L, 0, null, null);
    }

    private static BaselineRoutes.Stop stop(int order, String name, int longitude) {
        var point = new AmapReferences.Coordinate(BigDecimal.valueOf(longitude).setScale(6),
            BigDecimal.valueOf(30).setScale(6), "GCJ-02");
        var place = new AmapReferences.Place(name, name + "市", "某省", null, "市", point, "https://example.test");
        return new BaselineRoutes.Stop(order, name, AmapReferences.PlaceStatus.RESOLVED, place, false);
    }

    private static final class Fixture implements AmapReferences.Source {
        private final JsonMapper json = JsonMapper.builder().build();
        private final Integer insertSeconds;
        private int transportCalls;
        private int originalCalls;

        private Fixture(Integer insertSeconds) {
            this.insertSeconds = insertSeconds;
        }

        @Override
        public boolean configured() { return true; }

        @Override
        public JsonNode get(String path, Map<String, String> parameters) {
            if (path.equals(AmapReferences.GEOCODE)) {
                String place = parameters.get("address");
                String coordinate = switch (place) {
                    case "近处" -> "100.4,30";
                    case "远方" -> "100.5,35";
                    default -> "100.5,30";
                };
                return json.readTree("""
                    {"geocodes":[{"formatted_address":"某省%s市","city":"%s市","province":"某省",
                                   "level":"市","location":"%s"}]}
                    """.formatted(place, place, coordinate));
            }
            if (!path.equals(AmapReferences.DRIVING)) { throw new AssertionError("Unexpected route endpoint"); }
            transportCalls++;
            boolean original = "100.000000,30.000000".equals(parameters.get("origin"))
                && "101.000000,30.000000".equals(parameters.get("destination"));
            if (original) { originalCalls++; }
            Integer seconds = original ? Integer.valueOf(6000) : insertSeconds;
            if (seconds == null) { return json.readTree("{\"route\":{\"paths\":[]}}"); }
            return json.readTree("""
                {"route":{"paths":[{"distance":"30000","cost":{"duration":"%d"}}]}}
                """.formatted(seconds));
        }
    }
}
