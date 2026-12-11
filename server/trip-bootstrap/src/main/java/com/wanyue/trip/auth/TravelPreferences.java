package com.wanyue.trip.auth;

import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.List;

record TravelPreferences(
    @Size(max = 80) String homeCity,
    Budget budget,
    @Size(max = 5) List<@NotNull Transport> excludedTransport,
    Pace pace
) {
    static TravelPreferences defaults() {
        return new TravelPreferences("", Budget.UNSPECIFIED, List.of(), Pace.UNSPECIFIED);
    }

    enum Budget { UNSPECIFIED, ECONOMY, BALANCED, COMFORT }
    enum Transport { DRIVING, RAIL, FLIGHT, COACH, FERRY }
    enum Pace { UNSPECIFIED, RELAXED, BALANCED, PACKED }
}
