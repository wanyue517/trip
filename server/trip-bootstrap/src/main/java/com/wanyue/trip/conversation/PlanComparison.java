package com.wanyue.trip.conversation;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Optional;
import java.util.Set;
import java.util.stream.IntStream;

/** Compares only routes for the same confirmed intent snapshot. */
final class PlanComparison {
    private static final int MAX_OPTIONS = 3;

    private PlanComparison() {}

    static Report compare(String intentId, List<Baseline> baselines, Detours detours, BigDecimal cap, boolean strict) {
        var candidates = new ArrayList<Candidate>();
        int excluded = 0;
        int invalid = 0;
        for (Baseline baseline : baselines) {
            if (baseline.route() == null) {
                invalid++;
            } else if (hasConflict(baseline.route())) {
                excluded++;
            } else {
                candidates.add(fromBaseline(baseline));
            }
        }
        Candidate detour = fromDetours(detours);
        if (detour != null) { candidates.add(detour); }

        List<Candidate> affordable = candidates.stream()
            .filter(candidate -> !strict || budget(candidate, cap, true) != RouteBudget.Assessment.EXCEEDS_LIMIT)
            .toList();
        var result = new ArrayList<Option>();
        Set<Signature> used = new HashSet<>();
        List<Candidate> complete = affordable.stream().filter(candidate -> candidate.inTransitSeconds() != null).toList();
        complete.stream().filter(candidate -> candidate.detourName() == null)
            .min(Comparator.comparingLong(Candidate::inTransitSeconds).thenComparing(candidate -> candidate.mode().name()))
            .ifPresent(candidate -> add(candidate, Strategy.EFFICIENCY, cap, strict, used, result));
        // An unpriced baseline cannot be eliminated from a monetary comparison.
        List<Candidate> budgetPool = affordable.stream().filter(candidate -> candidate.detourName() == null).toList();
        cheapest(budgetPool).ifPresent(candidate -> add(candidate, Strategy.BUDGET, cap, strict, used, result));
        if (detour != null && affordable.contains(detour)) {
            add(detour, Strategy.DETOUR, cap, strict, used, result);
        }
        Set<AmapReferences.Mode> selectedModes = new HashSet<>();
        for (Option option : result) { selectedModes.add(option.mode()); }
        for (Candidate candidate : affordable) {
            if (candidate.detourName() == null) {
                Strategy strategy = candidate.inTransitSeconds() == null || selectedModes.contains(candidate.mode())
                    ? Strategy.REFERENCE_ONLY : Strategy.ALTERNATIVE_MODE;
                if (add(candidate, strategy, cap, strict, used, result)) { selectedModes.add(candidate.mode()); }
            }
        }
        ResultState state = result.isEmpty() ? ResultState.EMPTY
            : invalid > 0 || result.stream().anyMatch(option -> option.unknownLegs() > 0) ? ResultState.PARTIAL : ResultState.READY;
        return new Report(intentId, cap, strict, baselines.size(), excluded, candidates.size() - affordable.size(),
            invalid, state, List.copyOf(result), PlanNarrative.Result.notRequested());
    }

    private static Optional<Candidate> cheapest(List<Candidate> candidates) {
        if (candidates.size() < 2 || candidates.stream().anyMatch(candidate -> candidate.inTransitSeconds() == null
            || candidate.budget() == null || candidate.budget().total() == null || candidate.budget().estimated()
            || !candidate.budget().missing().isEmpty() || !"CNY".equals(candidate.budget().currency()))) {
            return Optional.empty();
        }
        return candidates.stream().filter(candidate -> candidates.stream().allMatch(other -> other == candidate
            || candidate.budget().total().max().compareTo(other.budget().total().min()) < 0)).findFirst();
    }

    private static boolean add(Candidate candidate, Strategy strategy, BigDecimal cap, boolean strict,
                               Set<Signature> used, List<Option> result) {
        var signature = new Signature(candidate.mode(), candidate.stops().stream().map(Stop::key).toList());
        if (result.size() >= MAX_OPTIONS || !used.add(signature)) { return false; }
        Long includingStay = candidate.inTransitSeconds() == null ? null
            : candidate.inTransitSeconds() + candidate.addedStayMinutes() * 60L;
        result.add(new Option(strategy, candidate.jobId(), candidate.mode(), candidate.stops().stream().map(Stop::name).toList(),
            candidate.inTransitSeconds(), candidate.knownTravelSeconds(), candidate.unknownLegs(), candidate.addedStayMinutes(),
            includingStay, candidate.detourName(), candidate.budget(), budget(candidate, cap, strict), candidate.referenceCosts()));
        return true;
    }

    private static boolean hasConflict(BaselineRoutes.Route route) {
        return route.stops().stream().anyMatch(BaselineRoutes.Stop::excluded)
            || route.legs().stream().anyMatch(leg -> leg.status() == BaselineRoutes.LegStatus.EXCLUDED_STOP);
    }

    private static Candidate fromBaseline(Baseline baseline) {
        var route = baseline.route();
        return new Candidate(baseline.jobId(), route.mode(), stops(route), route.doorToDoorSeconds(),
            route.knownTravelSeconds(), route.unknownLegCount(), 0, null, route.transportBudget(), referenceCosts(route));
    }

    private static ReferenceCosts referenceCosts(BaselineRoutes.Route route) {
        var legs = route.legs().stream().filter(leg -> leg.status() != BaselineRoutes.LegStatus.SAME_LOCATION).toList();
        var references = legs.stream().map(BaselineRoutes.Leg::reference).filter(java.util.Objects::nonNull).toList();
        if (route.mode() == AmapReferences.Mode.RAIL) {
            return references.stream().flatMap(reference -> reference.railFares().stream()).map(AmapReferences.RailFare::priceCny)
                .min(BigDecimal::compareTo).map(price -> new ReferenceCosts(price, null, false)).orElse(null);
        }
        var tolls = references.stream().map(AmapReferences.Transport::tollCny).filter(java.util.Objects::nonNull).toList();
        return tolls.isEmpty() ? null
            : new ReferenceCosts(null, tolls.stream().reduce(BigDecimal.ZERO, BigDecimal::add), tolls.size() == legs.size());
    }

    private static Candidate fromDetours(Detours detours) {
        if (detours == null) { return null; }
        Baseline baseline = detours.baseline();
        var route = baseline.route();
        if (route.doorToDoorSeconds() == null || hasConflict(route)) { return null; }
        var best = detours.proposals().stream()
            .filter(proposal -> PlanValidation.detour(proposal, route))
            .min(Comparator.comparing(DetourEvaluator.Proposal::indicativeScore, Comparator.nullsLast(Comparator.reverseOrder()))
                .thenComparing(DetourEvaluator.Proposal::detourSeconds, Comparator.nullsLast(Comparator.naturalOrder())));
        if (best.isEmpty()) { return null; }
        var proposal = best.get();
        var orderedStops = new ArrayList<>(stops(route));
        orderedStops.add(proposal.to(), new Stop(proposal.name(), key(proposal.name(), proposal.place())));
        // Replace the saved original leg with both newly queried legs. Do not add an increment measured against a refreshed reference.
        long travel = route.doorToDoorSeconds() - route.legs().get(proposal.from()).doorToDoorSeconds() + proposal.insertedSeconds();
        var basis = route.mode() == AmapReferences.Mode.DRIVING ? RouteBudget.Basis.PER_VEHICLE : RouteBudget.Basis.PER_TRAVELER;
        var charges = IntStream.range(0, route.legs().size() + 1)
            .mapToObj(index -> new RouteBudget.Charge(RouteBudget.Category.TRANSPORT, basis, null, RouteBudget.Evidence.UNVERIFIED))
            .toList();
        var budget = RouteBudget.calculate(charges, new RouteBudget.Quantities(null, null, null, null), null);
        return new Candidate(baseline.jobId(), route.mode(), List.copyOf(orderedStops), travel, travel,
            0, proposal.stayMinutes(), proposal.name(), budget, null);
    }

    private static List<Stop> stops(BaselineRoutes.Route route) {
        return route.stops().stream().map(stop -> new Stop(stop.name(), key(stop.name(), stop.place()))).toList();
    }

    private static String key(String name, AmapReferences.Place place) {
        if (place == null) { return "name:" + name.strip().replaceAll("\\s+", "").toLowerCase(Locale.ROOT); }
        var point = place.coordinate();
        return point.crs() + ":" + point.longitude().stripTrailingZeros().toPlainString()
            + "," + point.latitude().stripTrailingZeros().toPlainString();
    }

    private static RouteBudget.Assessment budget(Candidate candidate, BigDecimal cap, boolean strict) {
        return RouteBudget.assessGroup(candidate.budget(), cap, strict);
    }

    enum Strategy { EFFICIENCY, BUDGET, DETOUR, ALTERNATIVE_MODE, REFERENCE_ONLY }
    enum ResultState { READY, PARTIAL, EMPTY }
    record Baseline(String jobId, BaselineRoutes.Route route) {}
    record Detours(Baseline baseline, List<DetourEvaluator.Proposal> proposals) {}
    record Report(String intentId, BigDecimal groupBudgetCny, boolean strictBudget, int baselineCount, int excludedByIntent,
                  int excludedByBudget, int discardedInvalid, ResultState state, List<Option> options,
                  PlanNarrative.Result explanation) {
        Report withExplanation(PlanNarrative.Result result) {
            return new Report(intentId, groupBudgetCny, strictBudget, baselineCount, excludedByIntent, excludedByBudget,
                discardedInvalid, state, options, result);
        }
    }
    record Option(Strategy strategy, String sourceJobId, AmapReferences.Mode mode, List<String> orderedStops,
                  Long inTransitSeconds, Long knownTravelSeconds, int unknownLegs, int addedStayMinutes,
                  Long timeIncludingAddedStaySeconds, String insertedPlace, RouteBudget.Summary transportBudget,
                  RouteBudget.Assessment budgetAssessment, ReferenceCosts referenceCosts) {}
    record ReferenceCosts(BigDecimal lowestRailFareCny, BigDecimal tollsSubtotalCny, boolean tollsComplete) {}
    private record Stop(String name, String key) {}
    private record Signature(AmapReferences.Mode mode, List<String> stops) {}
    private record Candidate(String jobId, AmapReferences.Mode mode, List<Stop> stops, Long inTransitSeconds,
                             Long knownTravelSeconds, int unknownLegs, int addedStayMinutes, String detourName,
                             RouteBudget.Summary budget, ReferenceCosts referenceCosts) {}
}
