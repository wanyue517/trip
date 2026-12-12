package com.wanyue.trip.conversation;

import static com.wanyue.trip.conversation.RouteBudget.Assessment.*;
import static com.wanyue.trip.conversation.RouteBudget.Basis.*;
import static com.wanyue.trip.conversation.RouteBudget.Category.*;
import static com.wanyue.trip.conversation.RouteBudget.Evidence.*;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;

class RouteBudgetTest {
    private static final RouteBudget.Quantities PARTY = new RouteBudget.Quantities(3, 2, 2, 3);

    @Test
    void combinesPerTravelerPerVehicleAndRoomNightWithGroupCosts() {
        var result = RouteBudget.calculate(List.of(
            charge(TRANSPORT, PER_TRAVELER, 40, 60, VERIFIED_REFERENCE),
            charge(TRANSPORT, PER_VEHICLE, 100, 100, USER_CONFIRMED),
            charge(LODGING, PER_ROOM_NIGHT, 200, 250, VERIFIED_REFERENCE),
            charge(FOOD, PER_GROUP, 0, 0, USER_CONFIRMED)
        ), PARTY, new RouteBudget.Limit(RouteBudget.Scope.PER_TRAVELER, amount(627), true));
        assertEquals(range(1520, 1880), result.total());
        assertEquals(amount(1881), result.groupLimit());
        assertEquals(WITHIN_LIMIT, result.assessment());
    }

    @Test
    void unknownFarePreservesKnownSubtotalAndCannotPassStrictBudget() {
        var charges = List.of(charge(FOOD, PER_GROUP, 300, 350, USER_CONFIRMED),
            new RouteBudget.Charge(TRANSPORT, PER_TRAVELER, null, UNVERIFIED));
        var result = RouteBudget.calculate(charges, PARTY, groupLimit(1000, true));
        assertEquals(range(300, 350), result.knownSubtotal());
        assertNull(result.total());
        assertEquals(List.of(new RouteBudget.Gap(TRANSPORT, PER_TRAVELER, true, false)), result.missing());
        assertEquals(NEEDS_VERIFICATION, result.assessment());
        assertEquals(EXCEEDS_LIMIT, RouteBudget.calculate(charges, PARTY, groupLimit(299, true)).assessment());
    }

    @Test
    void preservesMissingQuantityAndTreatsConfirmedZeroNightsAsNotApplicable() {
        var result = RouteBudget.calculate(List.of(
            charge(TRANSPORT, PER_VEHICLE, 80, 80, VERIFIED_REFERENCE),
            new RouteBudget.Charge(LODGING, PER_ROOM_NIGHT, null, UNVERIFIED)
        ), new RouteBudget.Quantities(2, null, null, 0), null);
        assertEquals(range(0, 0), result.knownSubtotal());
        assertNull(result.total());
        assertEquals(List.of(new RouteBudget.Gap(TRANSPORT, PER_VEHICLE, false, true)), result.missing());
    }

    @Test
    void estimatesAndRangesCrossingCapRequireVerificationForStrictBudget() {
        var estimated = List.of(charge(TICKETS, PER_GROUP, 50, 60, ESTIMATED));
        assertEquals(NEEDS_VERIFICATION, RouteBudget.calculate(estimated, PARTY, groupLimit(80, true)).assessment());
        assertEquals(ESTIMATED_WITHIN_LIMIT, RouteBudget.calculate(estimated, PARTY, groupLimit(80, false)).assessment());
        var range = List.of(charge(TICKETS, PER_GROUP, 50, 90, VERIFIED_REFERENCE));
        assertEquals(NEEDS_VERIFICATION, RouteBudget.calculate(range, PARTY, groupLimit(80, true)).assessment());
    }

    private RouteBudget.Charge charge(RouteBudget.Category category, RouteBudget.Basis basis, int min, int max,
                                     RouteBudget.Evidence evidence) {
        return new RouteBudget.Charge(category, basis, range(min, max), evidence);
    }

    private RouteBudget.Range range(int min, int max) { return new RouteBudget.Range(amount(min), amount(max)); }
    private BigDecimal amount(int value) { return BigDecimal.valueOf(value); }

    private RouteBudget.Limit groupLimit(int amount, boolean strict) {
        return new RouteBudget.Limit(RouteBudget.Scope.GROUP, amount(amount), strict);
    }
}
