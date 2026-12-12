package com.wanyue.trip.conversation;

import java.util.ArrayList;
import java.util.Objects;

/** Checks server-owned route facts without repeating map requests. */
final class PlanValidation {
    private PlanValidation() {}

    static boolean baseline(BaselineRoutes.Route route, IntentDetails intent, AmapReferences.Mode mode) {
        if (route == null || mode == null || route.mode() != mode || route.stops() == null || route.legs() == null) { return false; }
        var expected = new ArrayList<String>();
        expected.add(intent.origin());
        expected.addAll(intent.mustVisit());
        expected.add(intent.destination());
        if (route.stops().size() != expected.size() || route.legs().size() != expected.size() - 1) { return false; }
        for (int i = 0; i < expected.size(); i++) {
            var stop = route.stops().get(i);
            if (stop == null || stop.order() != i || !Objects.equals(stop.name(), expected.get(i))
                || stop.resolution() == null || (stop.resolution() == AmapReferences.PlaceStatus.RESOLVED) != (stop.place() != null)
                || (stop.place() != null && !hasCoordinates(stop.place().coordinate()))
                || stop.excluded() != (i > 0 && BaselineRoutes.isExcluded(intent, stop.name(), stop.place()))) { return false; }
        }
        int unknown = 0;
        long known = 0;
        for (int i = 0; i < route.legs().size(); i++) {
            var leg = route.legs().get(i);
            var from = route.stops().get(i);
            var to = route.stops().get(i + 1);
            if (leg == null || leg.from() != i || leg.to() != i + 1 || leg.status() == null
                || !validLeg(leg, from, to, mode)) { return false; }
            if (leg.doorToDoorSeconds() == null) { unknown++; } else { known += leg.doorToDoorSeconds(); }
        }
        Long subtotal = unknown == route.legs().size() ? null : known;
        return unknown == route.unknownLegCount() && Objects.equals(subtotal, route.knownTravelSeconds())
            && Objects.equals(unknown == 0 ? subtotal : null, route.doorToDoorSeconds())
            && validBudget(route.transportBudget());
    }

    static boolean detour(DetourEvaluator.Proposal proposal, BaselineRoutes.Route route) {
        if (proposal.status() != DetourEvaluator.Status.WITHIN_DETOUR_LIMIT || proposal.name() == null
            || proposal.name().isBlank() || proposal.place() == null || !hasCoordinates(proposal.place().coordinate())
            || proposal.from() == null || proposal.to() == null || proposal.from() < 0
            || proposal.from() >= route.legs().size() || proposal.to() != proposal.from() + 1
            || route.legs().get(proposal.from()).doorToDoorSeconds() == null
            || proposal.stayMinutes() < 15 || proposal.stayMinutes() > 720
            || proposal.baselineSeconds() == null || proposal.baselineSeconds() < 0
            || proposal.insertedSeconds() == null || proposal.insertedSeconds() < 0) { return false; }
        long delta = proposal.insertedSeconds() - proposal.baselineSeconds();
        return delta <= DetourEvaluator.detourLimit(proposal.baselineSeconds())
            && Objects.equals(delta, proposal.detourSeconds())
            && Objects.equals(delta + proposal.stayMinutes() * 60L, proposal.extraWithStaySeconds());
    }

    private static boolean validLeg(BaselineRoutes.Leg leg, BaselineRoutes.Stop from, BaselineRoutes.Stop to,
                                    AmapReferences.Mode mode) {
        var reference = leg.reference();
        var seconds = leg.doorToDoorSeconds();
        if (from.excluded() || to.excluded()) {
            return leg.status() == BaselineRoutes.LegStatus.EXCLUDED_STOP && reference == null && seconds == null;
        }
        if (from.place() == null || to.place() == null) {
            return leg.status() == BaselineRoutes.LegStatus.PLACE_UNRESOLVED && reference == null && seconds == null;
        }
        if (from.place().coordinate().equals(to.place().coordinate())) {
            return leg.status() == BaselineRoutes.LegStatus.SAME_LOCATION && reference == null && Long.valueOf(0).equals(seconds);
        }
        if (reference == null || reference.mode() != mode) { return false; }
        Integer duration = reference.durationSeconds();
        if (duration == null) { return leg.status() == BaselineRoutes.LegStatus.DURATION_UNVERIFIED && seconds == null; }
        return leg.status() == BaselineRoutes.LegStatus.ESTIMATED && duration >= 0
            && nonnegative(leg.accessSeconds()) && nonnegative(leg.egressSeconds()) && nonnegative(leg.boardingSeconds())
            && Long.valueOf((long) duration + leg.accessSeconds() + leg.egressSeconds() + leg.boardingSeconds()).equals(seconds);
    }

    private static boolean nonnegative(Integer value) { return value != null && value >= 0; }

    private static boolean validBudget(RouteBudget.Summary summary) {
        if (summary == null) { return true; }
        if (!"CNY".equals(summary.currency()) || summary.missing() == null || summary.assessment() == null
            || summary.missing().stream().anyMatch(gap -> gap == null || gap.category() != RouteBudget.Category.TRANSPORT
                || gap.basis() == null || (!gap.priceMissing() && !gap.quantityMissing()))) { return false; }
        return summary.missing().isEmpty() ? Objects.equals(summary.total(), summary.knownSubtotal()) : summary.total() == null;
    }

    private static boolean hasCoordinates(AmapReferences.Coordinate coordinate) {
        return coordinate != null && coordinate.crs() != null && coordinate.longitude() != null && coordinate.latitude() != null;
    }
}
