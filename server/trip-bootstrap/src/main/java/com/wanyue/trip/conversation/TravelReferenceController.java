package com.wanyue.trip.conversation;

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
    private final RoutePlanningService service;

    TravelReferenceController(RoutePlanningService service) {
        this.service = service;
    }

    @GetMapping("/api/v1/planning/intents/{id}/references")
    R<AmapReferences.Report> references(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                                        HttpServletResponse response) {
        var report = service.references(Long.parseLong(principal.getSubject()), id);
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), report);
    }
}
