package com.wanyue.trip.conversation;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;

class PlanComparisonTest {
    @Test
    void acceptsAnEmptyComparisonRequestWithoutAStrictBudget() {
        var query = JsonMapper.builder().build().readValue("{}", PlanComparisonController.Query.class);
        assertNull(query.groupBudgetCny());
        assertFalse(query.hasStrictBudget());
    }

    @Test
    void usesTheSavedLegForDetourTotalsAndDeduplicatesLocationAliases() {
        var driving = baseline("1", AmapReferences.Mode.DRIVING, "起点", 10_000L, price(50, 70), false);
        var alias = baseline("2", AmapReferences.Mode.DRIVING, "起点别名", 9600L, price(50, 70), false);
        var rail = baseline("3", AmapReferences.Mode.RAIL, "起点", 11_000L, null, false);
        var proposal = new DetourEvaluator.Proposal("顺路地", DetourEvaluator.Status.WITHIN_DETOUR_LIMIT,
            place("顺路地", 101), 0, 1, 1.0, 7200L, 7800L, 600L, 30, 2400L, 60, 1, null, null, null);

        var report = PlanComparison.compare("10", List.of(driving, alias, rail),
            new PlanComparison.Detours(driving, List.of(proposal)), BigDecimal.valueOf(100), false);

        assertEquals(List.of(PlanComparison.Strategy.EFFICIENCY, PlanComparison.Strategy.DETOUR,
            PlanComparison.Strategy.ALTERNATIVE_MODE), report.options().stream().map(PlanComparison.Option::strategy).toList());
        assertEquals("2", report.options().get(0).sourceJobId());
        var detour = report.options().get(1);
        assertEquals("1", detour.sourceJobId());
        assertEquals(List.of("起点", "顺路地", "终点"), detour.orderedStops());
        assertEquals(Long.valueOf(7800), detour.inTransitSeconds());
        assertEquals(Long.valueOf(9600), detour.timeIncludingAddedStaySeconds());
        assertNull(detour.transportBudget().total());
        assertEquals(RouteBudget.Assessment.NEEDS_VERIFICATION, detour.budgetAssessment());
    }

    @Test
    void needsDisjointVerifiedRangesForTheBudgetStrategy() {
        var driving = baseline("1", AmapReferences.Mode.DRIVING, "起点", 6000L, price(90, 110), false);
        var rail = baseline("2", AmapReferences.Mode.RAIL, "起点", 7800L, price(40, 80), false);
        var overlap = baseline("3", AmapReferences.Mode.RAIL, "起点", 7800L, price(40, 95), false);

        var report = PlanComparison.compare("10", List.of(driving, rail), null, null, false);
        assertEquals(PlanComparison.Strategy.BUDGET, report.options().get(1).strategy());

        var uncertain = PlanComparison.compare("10", List.of(driving, overlap), null, null, false);
        assertEquals(PlanComparison.Strategy.ALTERNATIVE_MODE, uncertain.options().get(1).strategy());
    }

    @Test
    void strictCapOmitsVerifiedOverrunsAndAvoidedStopsButKeepsUnknownRoutes() {
        var expensive = baseline("1", AmapReferences.Mode.DRIVING, "起点", 6000L, price(110, 120), false);
        var unknown = baseline("2", AmapReferences.Mode.RAIL, "起点", null, null, false);
        var conflict = baseline("3", AmapReferences.Mode.RAIL, "起点", 5000L, price(30, 50), true);

        var report = PlanComparison.compare("10", List.of(expensive, unknown, conflict), null, BigDecimal.valueOf(100), true);

        assertEquals(1, report.excludedByBudget());
        assertEquals(1, report.excludedByIntent());
        assertEquals(1, report.options().size());
        var option = report.options().get(0);
        assertEquals(PlanComparison.Strategy.REFERENCE_ONLY, option.strategy());
        assertEquals(RouteBudget.Assessment.NEEDS_VERIFICATION, option.budgetAssessment());
        assertNull(option.inTransitSeconds());
        assertEquals(1, option.unknownLegs());
    }

    @Test
    void retainsAUsableRouteWhenAnotherSavedRouteIsInvalid() {
        var valid = baseline("2", AmapReferences.Mode.DRIVING, "起点", 6000L, null, false);
        var invalid = new PlanComparison.Baseline("1", null);
        var report = PlanComparison.compare("10", List.of(invalid, valid), null, null, false);
        assertEquals(PlanComparison.ResultState.PARTIAL, report.state());
        assertEquals(1, report.discardedInvalid());
        assertEquals(List.of("2"), report.options().stream().map(PlanComparison.Option::sourceJobId).toList());
        assertEquals(PlanComparison.ResultState.EMPTY,
            PlanComparison.compare("10", List.of(invalid), null, null, false).state());
    }

    @Test
    void verifiesConfirmedStopsAndDoesNotConvertMissingDurationsToZero() {
        var intent = new IntentDetails("起点", "终点", null, null, 2, List.of(), List.of());
        var mode = AmapReferences.Mode.DRIVING;
        var stops = List.of(
            new BaselineRoutes.Stop(0, "起点", AmapReferences.PlaceStatus.PROVIDER_NOT_CONFIGURED, null, false),
            new BaselineRoutes.Stop(1, "终点", AmapReferences.PlaceStatus.PROVIDER_NOT_CONFIGURED, null, false));
        var legs = List.of(new BaselineRoutes.Leg(0, 1, BaselineRoutes.LegStatus.PLACE_UNRESOLVED,
            null, null, null, null, null));
        assertTrue(PlanValidation.baseline(new BaselineRoutes.Route(mode, stops, legs, null, null, 1, null, null), intent, mode));
        assertFalse(PlanValidation.baseline(new BaselineRoutes.Route(mode, stops, legs, 0L, 0L, 0, null, null), intent, mode));
        var reversed = List.of(stops.get(1), stops.get(0));
        assertFalse(PlanValidation.baseline(new BaselineRoutes.Route(mode, reversed, legs, null, null, 1, null, null), intent, mode));
    }

    @Test
    void repairsOneUnsupportedModelFocusThenAcceptsOnlyEvidenceBackedNotes() {
        var json = JsonMapper.builder().build();
        var fact = new PlanNarrative.Fact("O1", PlanComparison.Strategy.REFERENCE_ONLY, AmapReferences.Mode.RAIL,
            null, 1, null, List.of(PlanNarrative.Focus.UNVERIFIED));
        var attempts = new ArrayList<Boolean>();
        var result = PlanNarrative.request(List.of(fact), repair -> {
            attempts.add(repair);
            String focus = repair ? "UNVERIFIED" : "TRANSPORT_BUDGET";
            return json.readTree("{\"notes\":[{\"optionId\":\"O1\",\"focus\":\"" + focus + "\"}]}");
        });
        assertEquals(List.of(false, true), attempts);
        assertEquals(PlanNarrative.Status.AVAILABLE, result.status());
        assertEquals(List.of(new PlanNarrative.Note("O1", PlanNarrative.Focus.UNVERIFIED)), result.notes());

        attempts.clear();
        var invalid = PlanNarrative.request(List.of(fact), repair -> {
            attempts.add(repair);
            return json.readTree("""
                {"notes":[{"optionId":"O2","focus":"UNVERIFIED"}]}
                """);
        });
        assertEquals(List.of(false, true), attempts);
        assertEquals(PlanNarrative.Status.INVALID_OUTPUT, invalid.status());
        assertEquals(List.of(), invalid.notes());
    }

    private static PlanComparison.Baseline baseline(String jobId, AmapReferences.Mode mode, String origin,
                                                     Long seconds, RouteBudget.Summary budget, boolean excluded) {
        var stops = List.of(
            new BaselineRoutes.Stop(0, origin, AmapReferences.PlaceStatus.RESOLVED, place(origin, 100), false),
            new BaselineRoutes.Stop(1, "终点", AmapReferences.PlaceStatus.RESOLVED, place("终点", 102), excluded));
        var status = excluded ? BaselineRoutes.LegStatus.EXCLUDED_STOP
            : seconds == null ? BaselineRoutes.LegStatus.DURATION_UNVERIFIED : BaselineRoutes.LegStatus.ESTIMATED;
        var legs = List.of(new BaselineRoutes.Leg(0, 1, status, null, null, null, null, seconds));
        return new PlanComparison.Baseline(jobId, new BaselineRoutes.Route(mode, stops, legs,
            seconds, seconds, seconds == null ? 1 : 0, null, budget));
    }

    private static AmapReferences.Place place(String name, int longitude) {
        var point = new AmapReferences.Coordinate(BigDecimal.valueOf(longitude), BigDecimal.valueOf(30), "GCJ-02");
        return new AmapReferences.Place(name, null, null, null, null, point, null);
    }

    private static RouteBudget.Summary price(int minimum, int maximum) {
        var range = new RouteBudget.Range(BigDecimal.valueOf(minimum), BigDecimal.valueOf(maximum));
        var charge = new RouteBudget.Charge(RouteBudget.Category.TRANSPORT, RouteBudget.Basis.PER_GROUP,
            range, RouteBudget.Evidence.VERIFIED_REFERENCE);
        return RouteBudget.calculate(List.of(charge), new RouteBudget.Quantities(null, null, null, null), null);
    }
}
