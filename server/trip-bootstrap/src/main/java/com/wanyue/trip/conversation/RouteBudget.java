package com.wanyue.trip.conversation;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** Calculates CNY group totals. A missing quote or quantity stays unknown. */
final class RouteBudget {
    private RouteBudget() {}

    static Summary calculate(List<Charge> charges, Quantities quantities, Limit limit) {
        Range subtotal = null;
        BigDecimal verifiedMinimum = BigDecimal.ZERO;
        var missing = new ArrayList<Gap>();
        boolean estimated = false;
        for (Charge charge : charges) {
            Long count = quantities.forBasis(charge.basis());
            if (Long.valueOf(0).equals(count)) {
                subtotal = add(subtotal, Range.zero());
                continue;
            }
            if (charge.unitPrice() == null || count == null) {
                missing.add(new Gap(charge.category(), charge.basis(), charge.unitPrice() == null, count == null));
                continue;
            }
            Range line = charge.unitPrice().multiply(count);
            subtotal = add(subtotal, line);
            if (charge.evidence() == Evidence.ESTIMATED) {
                estimated = true;
            } else {
                verifiedMinimum = verifiedMinimum.add(line.min());
            }
        }
        Range total = missing.isEmpty() ? subtotal : null;
        BigDecimal groupLimit = limit == null ? null : limit.groupLimit(quantities);
        Assessment assessment = assessment(limit, groupLimit, verifiedMinimum, total, estimated);
        return new Summary("CNY", subtotal, total, List.copyOf(missing), estimated, groupLimit, assessment);
    }

    private static Assessment assessment(Limit limit, BigDecimal groupLimit, BigDecimal verifiedMinimum,
                                         Range total, boolean estimated) {
        if (limit == null) { return Assessment.NO_LIMIT; }
        if (groupLimit == null) { return Assessment.NEEDS_VERIFICATION; }
        if (verifiedMinimum.compareTo(groupLimit) > 0) { return Assessment.EXCEEDS_LIMIT; }
        if (total == null || total.max().compareTo(groupLimit) > 0) { return Assessment.NEEDS_VERIFICATION; }
        if (estimated) { return limit.strict() ? Assessment.NEEDS_VERIFICATION : Assessment.ESTIMATED_WITHIN_LIMIT; }
        return Assessment.WITHIN_LIMIT;
    }

    static Assessment assessGroup(Summary summary, BigDecimal cap, boolean strict) {
        if (cap == null) { return Assessment.NO_LIMIT; }
        var limit = new Limit(Scope.GROUP, cap, strict);
        if (summary == null) { return Assessment.NEEDS_VERIFICATION; }
        BigDecimal verifiedMinimum = summary.knownSubtotal() != null && !summary.estimated()
            ? summary.knownSubtotal().min() : BigDecimal.ZERO;
        return assessment(limit, cap, verifiedMinimum, summary.total(), summary.estimated());
    }

    private static Range add(Range subtotal, Range line) {
        return subtotal == null ? line : new Range(subtotal.min().add(line.min()), subtotal.max().add(line.max()));
    }

    enum Category { TRANSPORT, LODGING, FOOD, TICKETS, LOCAL_TRANSPORT }
    enum Basis { PER_TRAVELER, PER_VEHICLE, PER_ROOM_NIGHT, PER_GROUP }
    enum Evidence { USER_CONFIRMED, VERIFIED_REFERENCE, ESTIMATED, UNVERIFIED }
    enum Scope { GROUP, PER_TRAVELER }
    enum Assessment { NO_LIMIT, WITHIN_LIMIT, ESTIMATED_WITHIN_LIMIT, EXCEEDS_LIMIT, NEEDS_VERIFICATION }

    record Range(BigDecimal min, BigDecimal max) {
        Range {
            if (min.signum() < 0 || max.compareTo(min) < 0) { throw new IllegalArgumentException("Invalid price range"); }
        }

        static Range zero() { return new Range(BigDecimal.ZERO, BigDecimal.ZERO); }

        Range multiply(long count) {
            return new Range(min.multiply(BigDecimal.valueOf(count)), max.multiply(BigDecimal.valueOf(count)));
        }
    }

    record Charge(Category category, Basis basis, Range unitPrice, Evidence evidence) {
        Charge {
            Objects.requireNonNull(category);
            Objects.requireNonNull(basis);
            Objects.requireNonNull(evidence);
            if ((unitPrice == null) != (evidence == Evidence.UNVERIFIED)) {
                throw new IllegalArgumentException("Unknown amounts must have unverified evidence");
            }
        }
    }

    record Quantities(Integer travelers, Integer vehicles, Integer rooms, Integer nights) {
        Quantities {
            if ((travelers != null && travelers < 1) || (vehicles != null && vehicles < 1)
                || (rooms != null && rooms < 1) || (nights != null && nights < 0)) {
                throw new IllegalArgumentException("Invalid budget quantity");
            }
        }

        Long forBasis(Basis basis) {
            return switch (basis) {
                case PER_TRAVELER -> travelers == null ? null : travelers.longValue();
                case PER_VEHICLE -> vehicles == null ? null : vehicles.longValue();
                case PER_GROUP -> 1L;
                case PER_ROOM_NIGHT -> {
                    if (Integer.valueOf(0).equals(nights)) { yield 0L; }
                    yield rooms == null || nights == null ? null : rooms.longValue() * nights;
                }
            };
        }
    }

    record Limit(Scope scope, BigDecimal amount, boolean strict) {
        Limit {
            Objects.requireNonNull(scope);
            if (amount.signum() < 0) { throw new IllegalArgumentException("Invalid budget limit"); }
        }

        BigDecimal groupLimit(Quantities quantities) {
            if (scope == Scope.GROUP) { return amount; }
            return quantities.travelers() == null ? null : amount.multiply(BigDecimal.valueOf(quantities.travelers()));
        }
    }

    record Gap(Category category, Basis basis, boolean priceMissing, boolean quantityMissing) {}

    record Summary(String currency, Range knownSubtotal, Range total, List<Gap> missing,
                   boolean estimated, BigDecimal groupLimit, Assessment assessment) {}
}
