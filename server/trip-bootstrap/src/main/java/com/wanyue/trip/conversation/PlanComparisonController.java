package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.DecimalMax;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import java.math.BigDecimal;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@Profile("auth & !poc")
class PlanComparisonController {
    private final IntentSnapshots intents;
    private final PlanningJobs jobs;
    private final PlanNarrative narrative;

    PlanComparisonController(IntentSnapshots intents, PlanningJobs jobs, PlanNarrative narrative) {
        this.intents = intents;
        this.jobs = jobs;
        this.narrative = narrative;
    }

    @PostMapping("/api/v1/planning/intents/{id}/options")
    R<PlanComparison.Report> compare(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                                     @Valid @RequestBody Query query, HttpServletResponse response) {
        long owner = Long.parseLong(principal.getSubject());
        var intent = intents.confirmedDetails(owner, id).normalize(true);
        if (query.hasStrictBudget() && query.groupBudgetCny() == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
        var report = PlanComparison.compare(Long.toString(id), jobs.comparisonBaselines(owner, id, intent), null,
            query.groupBudgetCny(), query.hasStrictBudget());
        if (Boolean.TRUE.equals(query.includeExplanation())) {
            report = report.withExplanation(narrative.explain(principal.getSubject(), report.options()));
        }
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), report);
    }

    record Query(@DecimalMin("0") @DecimalMax("10000000") @Digits(integer = 8, fraction = 2) BigDecimal groupBudgetCny,
                 Boolean strictBudget, Boolean includeExplanation) {
        boolean hasStrictBudget() { return Boolean.TRUE.equals(strictBudget); }
    }
}
