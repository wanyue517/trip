package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import org.springframework.context.annotation.Profile;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/trips")
@Profile("auth & !poc")
class TripController {
    private final TripService trips;

    TripController(TripService trips) { this.trips = trips; }

    @PostMapping
    R<SavedTrip> save(@AuthenticationPrincipal Jwt principal, @Valid @RequestBody SaveRequest body, HttpServletResponse response) {
        return result(response, trips.save(Long.parseLong(principal.getSubject()), body.sourceJobId()));
    }

    @GetMapping
    R<SavedTrip.Page> list(@AuthenticationPrincipal Jwt principal, @RequestParam(required = false) @Positive Long cursor,
                           HttpServletResponse response) {
        return result(response, trips.list(Long.parseLong(principal.getSubject()), cursor));
    }

    @GetMapping("/{id}")
    R<SavedTrip> detail(@AuthenticationPrincipal Jwt principal, @PathVariable @Positive long id, HttpServletResponse response) {
        return result(response, trips.detail(Long.parseLong(principal.getSubject()), id));
    }

    private static <T> R<T> result(HttpServletResponse response, T data) {
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), data);
    }

    record SaveRequest(@NotNull @Positive Long sourceJobId) {}
}
