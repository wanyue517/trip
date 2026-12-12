package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.List;
import java.util.Set;
import org.springframework.context.annotation.Profile;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

@RestController
@Profile("auth & !poc")
class DetourController {
    private final RoutePlanningService service;

    DetourController(RoutePlanningService service) {
        this.service = service;
    }

    @PostMapping("/api/v1/planning/jobs/{id}/detours")
    R<DetourEvaluator.Report> evaluate(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                                       @Valid @RequestBody Evaluation body, HttpServletResponse response) {
        var report = service.detours(Long.parseLong(principal.getSubject()), id,
            body.candidates(), body.stayMinutes(), body.lockedLegs());
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), report);
    }

    record Evaluation(@NotNull @Size(min = 1, max = 8) List<@NotBlank @Size(max = 120) String> candidates,
                      @NotNull @Min(15) @Max(720) Integer stayMinutes,
                      @Size(max = 11) Set<@NotNull @Min(0) Integer> lockedLegs) {}
}
