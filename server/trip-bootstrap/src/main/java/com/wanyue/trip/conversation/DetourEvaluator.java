package com.wanyue.trip.conversation;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.function.BooleanSupplier;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;

@Service
@Profile("auth & !poc")
class DetourEvaluator {
    private static final long MAX_DETOUR_SECONDS = 90 * 60;
    private static final double EARTH_RADIUS_KM = 6_371.0088;
    private final AmapReferences references;
    private final BaselineRoutes baselines;

    DetourEvaluator(AmapReferences references, BaselineRoutes baselines) {
        this.references = references;
        this.baselines = baselines;
    }

    List<Proposal> evaluate(BaselineRoutes.Route route, IntentDetails intent, List<String> names,
                            int stayMinutes, Set<Integer> lockedLegs, BooleanSupplier active) {
        Set<String> usedNames = new HashSet<>();
        Set<AmapReferences.Coordinate> usedCoordinates = new HashSet<>();
        for (BaselineRoutes.Stop stop : route.stops()) {
            usedNames.add(key(stop.name()));
            if (stop.place() != null) { usedCoordinates.add(stop.place().coordinate()); }
        }

        var proposals = new ArrayList<Proposal>();
        var originalLegs = new HashMap<Integer, BaselineRoutes.Leg>();
        for (String name : names) {
            String cleaned = name.strip();
            if (!usedNames.add(key(cleaned))) {
                proposals.add(Proposal.pending(cleaned, stayMinutes, Status.DUPLICATE, null, null));
                continue;
            }
            proposals.add(evaluateOne(route, intent, cleaned, stayMinutes, lockedLegs, active, usedCoordinates, originalLegs));
        }
        proposals.sort(Comparator.comparing(Proposal::indicativeScore, Comparator.nullsLast(Comparator.reverseOrder())));
        return List.copyOf(proposals);
    }

    private Proposal evaluateOne(BaselineRoutes.Route route, IntentDetails intent, String name, int stayMinutes,
                                 Set<Integer> lockedLegs, BooleanSupplier active, Set<AmapReferences.Coordinate> used,
                                 Map<Integer, BaselineRoutes.Leg> originalLegs) {
        if (BaselineRoutes.isExcluded(intent, name, null)) {
            return Proposal.pending(name, stayMinutes, Status.EXCLUDED, null, null);
        }
        if (!active.getAsBoolean()) { return Proposal.pending(name, stayMinutes, Status.QUERY_LIMIT, null, null); }
        var resolution = references.resolve(name);
        var place = resolution.place();
        if (place == null) { return Proposal.pending(name, stayMinutes, Status.PLACE_UNRESOLVED, null, null); }
        if (BaselineRoutes.isExcluded(intent, name, place)) {
            return Proposal.pending(name, stayMinutes, Status.EXCLUDED, place, null);
        }
        if (!used.add(place.coordinate())) { return Proposal.pending(name, stayMinutes, Status.DUPLICATE, place, null); }

        var corridors = new ArrayList<Corridor>();
        boolean unresolvedBaseline = false;
        for (BaselineRoutes.Leg leg : route.legs()) {
            var from = route.stops().get(leg.from());
            var to = route.stops().get(leg.to());
            if (from.place() == null || to.place() == null) {
                unresolvedBaseline = true;
                continue;
            }
            var projected = projection(from.place().coordinate(), to.place().coordinate(), place.coordinate());
            if (projected.length() < 0.01) { continue; }
            if (projected.distance() <= Math.min(80.0, Math.max(15.0, projected.length() * 0.20))) {
                corridors.add(new Corridor(leg, projected.distance()));
            }
        }
        if (corridors.isEmpty()) {
            return Proposal.pending(name, stayMinutes, unresolvedBaseline ? Status.BASELINE_UNVERIFIED : Status.OUTSIDE_CORRIDOR,
                place, null);
        }
        var unlocked = corridors.stream().filter(candidate -> !lockedLegs.contains(candidate.leg().from())).toList();
        if (unlocked.isEmpty()) { return Proposal.pending(name, stayMinutes, Status.LOCKED, place, null); }
        var nearest = unlocked.stream().filter(candidate -> candidate.leg().status() == BaselineRoutes.LegStatus.ESTIMATED
                || candidate.leg().status() == BaselineRoutes.LegStatus.DURATION_UNVERIFIED)
            .min(Comparator.comparingDouble(Corridor::kilometers).thenComparingInt(candidate -> candidate.leg().from()));
        if (nearest.isEmpty()) { return Proposal.pending(name, stayMinutes, Status.BASELINE_UNVERIFIED, place, null); }

        var corridor = nearest.get();
        if (!active.getAsBoolean()) { return Proposal.pending(name, stayMinutes, Status.QUERY_LIMIT, place, corridor); }
        var from = route.stops().get(corridor.leg().from());
        var to = route.stops().get(corridor.leg().to());
        var originalLeg = originalLegs.computeIfAbsent(from.order(), ignored -> baselines.leg(route.mode(), from, to));
        if (originalLeg.doorToDoorSeconds() == null) {
            return Proposal.pending(name, stayMinutes, Status.BASELINE_UNVERIFIED, place, corridor);
        }
        if (!active.getAsBoolean()) { return Proposal.pending(name, stayMinutes, Status.QUERY_LIMIT, place, corridor); }
        var stop = new BaselineRoutes.Stop(-1, name, resolution.status(), place, false);
        var left = baselines.leg(route.mode(), from, stop);
        if (left.doorToDoorSeconds() == null) {
            return Proposal.pending(name, stayMinutes, Status.TRANSPORT_UNVERIFIED, place, corridor);
        }
        if (!active.getAsBoolean()) { return Proposal.pending(name, stayMinutes, Status.QUERY_LIMIT, place, corridor); }
        var right = baselines.leg(route.mode(), stop, to);
        if (right.doorToDoorSeconds() == null) {
            return Proposal.pending(name, stayMinutes, Status.TRANSPORT_UNVERIFIED, place, corridor);
        }

        long original = originalLeg.doorToDoorSeconds();
        long inserted = left.doorToDoorSeconds() + right.doorToDoorSeconds();
        long delta = inserted - original;
        long limit = detourLimit(original);
        boolean qualifies = delta <= limit;
        // Only detour efficiency currently has evidence; neutral inputs do not imply verified attraction or season scores.
        double efficiency = Math.max(0.0, 1.0 - Math.max(delta, 0) / (double) Math.max(limit, 1));
        Integer score = qualifies ? (int) Math.round(100 * (0.8 * 0.5 + 0.2 * efficiency)) : null;
        return new Proposal(name, qualifies ? Status.WITHIN_DETOUR_LIMIT : Status.OVER_DETOUR_LIMIT,
            place, corridor.leg().from(), corridor.leg().to(), corridor.kilometers(), original, inserted, delta,
            stayMinutes, delta + stayMinutes * 60L, score, score == null ? 0 : 1, originalLeg.reference(),
            left.reference(), right.reference());
    }

    static long detourLimit(long originalSeconds) { return Math.min(MAX_DETOUR_SECONDS, originalSeconds * 3 / 10); }

    private static Projection projection(AmapReferences.Coordinate origin, AmapReferences.Coordinate destination,
                                         AmapReferences.Coordinate point) {
        double latitude = origin.latitude().doubleValue();
        double longitude = origin.longitude().doubleValue();
        double scale = Math.cos(Math.toRadians((latitude + destination.latitude().doubleValue()) / 2));
        double x = radiansLongitude(destination.longitude().doubleValue() - longitude) * scale;
        double y = Math.toRadians(destination.latitude().doubleValue() - latitude);
        double px = radiansLongitude(point.longitude().doubleValue() - longitude) * scale;
        double py = Math.toRadians(point.latitude().doubleValue() - latitude);
        double lengthSquared = x * x + y * y;
        double fraction = lengthSquared == 0 ? 0 : Math.max(0, Math.min(1, (px * x + py * y) / lengthSquared));
        return new Projection(Math.sqrt(lengthSquared) * EARTH_RADIUS_KM,
            Math.hypot(px - fraction * x, py - fraction * y) * EARTH_RADIUS_KM);
    }

    private static double radiansLongitude(double degrees) {
        return Math.toRadians(Math.IEEEremainder(degrees, 360.0));
    }

    private static String key(String name) { return name.strip().replaceAll("\\s+", "").toLowerCase(Locale.ROOT); }

    private record Projection(double length, double distance) {}
    private record Corridor(BaselineRoutes.Leg leg, double kilometers) {}

    enum Status {
        WITHIN_DETOUR_LIMIT, OVER_DETOUR_LIMIT, DUPLICATE, EXCLUDED, PLACE_UNRESOLVED, OUTSIDE_CORRIDOR,
        LOCKED, BASELINE_UNVERIFIED, TRANSPORT_UNVERIFIED, QUERY_LIMIT
    }

    record Report(List<Proposal> proposals, PlanComparison.Report comparison) {}

    record Proposal(String name, Status status, AmapReferences.Place place, Integer from, Integer to, Double corridorKm,
                    Long baselineSeconds, Long insertedSeconds, Long detourSeconds, int stayMinutes,
                    Long extraWithStaySeconds, Integer indicativeScore, int scoredDimensions,
                    AmapReferences.Transport baselineReference, AmapReferences.Transport firstReference,
                    AmapReferences.Transport secondReference) {
        private static Proposal pending(String name, int stayMinutes, Status status, AmapReferences.Place place, Corridor corridor) {
            return new Proposal(name, status, place, corridor == null ? null : corridor.leg().from(),
                corridor == null ? null : corridor.leg().to(), corridor == null ? null : corridor.kilometers(),
                corridor == null ? null : corridor.leg().doorToDoorSeconds(), null, null, stayMinutes,
                null, null, 0, null, null, null);
        }
    }
}
