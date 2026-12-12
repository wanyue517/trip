package com.wanyue.trip.conversation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.function.BooleanSupplier;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;

@Service
@Profile("auth & !poc")
class BaselineRoutes {
    static final int MAX_REQUIRED_STOPS = 10;
    private static final int DRIVING_ACCESS_SECONDS = 10 * 60;
    private static final int RAIL_BOARDING_SECONDS = 30 * 60;
    private final AmapReferences references;

    BaselineRoutes(AmapReferences references) {
        this.references = references;
    }

    Route generate(IntentDetails intent, AmapReferences.Mode mode, BooleanSupplier active) {
        var names = new ArrayList<String>();
        names.add(intent.origin());
        names.addAll(intent.mustVisit());
        names.add(intent.destination());

        Map<String, AmapReferences.Resolution> resolved = new LinkedHashMap<>();
        var stops = new ArrayList<Stop>();
        for (int index = 0; index < names.size(); index++) {
            if (!active.getAsBoolean()) { return null; }
            String name = names.get(index);
            var location = resolved.computeIfAbsent(key(name), ignored -> references.resolve(name));
            boolean excluded = index > 0 && isExcluded(intent, name, location.place());
            stops.add(new Stop(index, name, location.status(), location.place(), excluded));
        }

        var legs = new ArrayList<Leg>();
        for (int index = 0; index < stops.size() - 1; index++) {
            if (!active.getAsBoolean()) { return null; }
            legs.add(leg(mode, stops.get(index), stops.get(index + 1)));
        }
        int unknown = (int) legs.stream().filter(leg -> leg.doorToDoorSeconds() == null).count();
        Long known = unknown == legs.size() ? null : legs.stream().map(Leg::doorToDoorSeconds)
            .filter(java.util.Objects::nonNull).mapToLong(Long::longValue).sum();
        var basis = mode == AmapReferences.Mode.DRIVING ? RouteBudget.Basis.PER_VEHICLE : RouteBudget.Basis.PER_TRAVELER;
        var charges = legs.stream().filter(leg -> leg.status() != LegStatus.SAME_LOCATION)
            .map(leg -> new RouteBudget.Charge(RouteBudget.Category.TRANSPORT, basis, null, RouteBudget.Evidence.UNVERIFIED))
            .toList();
        var budget = RouteBudget.calculate(charges, new RouteBudget.Quantities(null, null, null, null), null);
        return new Route(mode, List.copyOf(stops), List.copyOf(legs), known, unknown == 0 ? known : null, unknown, null, budget);
    }

    Leg leg(AmapReferences.Mode mode, Stop from, Stop to) {
        if (from.excluded() || to.excluded()) {
            return new Leg(from.order(), to.order(), LegStatus.EXCLUDED_STOP, null, null, null, null, null);
        }
        if (from.place() == null || to.place() == null) {
            return new Leg(from.order(), to.order(), LegStatus.PLACE_UNRESOLVED, null, null, null, null, null);
        }
        if (from.place().coordinate().equals(to.place().coordinate())) {
            return new Leg(from.order(), to.order(), LegStatus.SAME_LOCATION, null, 0, 0, 0, 0L);
        }
        var reference = references.leg(mode, from.place(), to.place());
        Integer provider = reference.durationSeconds();
        if (provider == null) {
            return new Leg(from.order(), to.order(), LegStatus.DURATION_UNVERIFIED, reference, null, null, null, null);
        }
        int access = mode == AmapReferences.Mode.DRIVING ? DRIVING_ACCESS_SECONDS : 0;
        int egress = access;
        int boarding = mode == AmapReferences.Mode.RAIL ? RAIL_BOARDING_SECONDS : 0;
        return new Leg(from.order(), to.order(), LegStatus.ESTIMATED, reference, access, egress, boarding,
            (long) provider + access + egress + boarding);
    }

    static boolean isExcluded(IntentDetails intent, String name, AmapReferences.Place place) {
        return intent.excluded().stream().anyMatch(blocked -> excluded(blocked, name, place));
    }

    private static boolean excluded(String blocked, String name, AmapReferences.Place place) {
        if (key(blocked).equals(key(name))) { return true; }
        if (place == null) { return false; }
        String target = administrativeKey(blocked);
        return AmapReferences.matches(blocked, place) || java.util.stream.Stream.of(place.city(), place.province(), place.district())
            .filter(java.util.Objects::nonNull).map(BaselineRoutes::administrativeKey).anyMatch(target::equals);
    }

    private static String administrativeKey(String name) { return key(name).replaceFirst("[省市区县]$", ""); }
    private static String key(String name) { return name.strip().replaceAll("\\s+", "").toLowerCase(Locale.ROOT); }

    enum LegStatus { ESTIMATED, SAME_LOCATION, PLACE_UNRESOLVED, EXCLUDED_STOP, DURATION_UNVERIFIED }
    record Stop(int order, String name, AmapReferences.PlaceStatus resolution, AmapReferences.Place place, boolean excluded) {}
    record Leg(int from, int to, LegStatus status, AmapReferences.Transport reference, Integer accessSeconds,
               Integer egressSeconds, Integer boardingSeconds, Long doorToDoorSeconds) {}
    record Route(AmapReferences.Mode mode, List<Stop> stops, List<Leg> legs, Long knownTravelSeconds,
                 Long doorToDoorSeconds, int unknownLegCount, java.math.BigDecimal totalPriceCny,
                 RouteBudget.Summary transportBudget) {}
}
