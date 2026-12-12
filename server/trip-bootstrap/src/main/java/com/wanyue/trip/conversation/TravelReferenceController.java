package com.wanyue.trip.conversation;

import com.wanyue.trip.auth.AuthRateLimiter;
import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.context.annotation.Profile;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RestController;

@RestController
@Profile("auth & !poc")
class TravelReferenceController {
    private final IntentSnapshots intents;
    private final AmapReferences references;
    private final AuthRateLimiter limiter;

    TravelReferenceController(IntentSnapshots intents, AmapReferences references, AuthRateLimiter limiter) {
        this.intents = intents;
        this.references = references;
        this.limiter = limiter;
    }

    @GetMapping("/api/v1/planning/intents/{id}/references")
    R<AmapReferences.Report> references(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                                        HttpServletResponse response) {
        String owner = principal.getSubject();
        IntentDetails intent = intents.confirmedDetails(Long.parseLong(owner), id);
        limiter.requireAvailable(limiter.count("travel-reference-user", owner), 8);
        limiter.requireAvailable(limiter.count("travel-reference-global", "amap"), 40);
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), references.query(intent.origin(), intent.destination()));
    }
}
