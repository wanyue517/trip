package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import java.util.UUID;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
@Profile("auth & !poc")
@RequestMapping("/api/v1/planning/intents/{id}/baselines")
class BaselineBatchController {
    private final PlanningJobs jobs;

    BaselineBatchController(PlanningJobs jobs) {
        this.jobs = jobs;
    }

    @GetMapping
    R<PlanningJobs.BaselineBatch> read(@AuthenticationPrincipal Jwt account, @PathVariable long id, HttpServletResponse response) {
        return ok(response, jobs.baselines(Long.parseLong(account.getSubject()), id));
    }

    @PostMapping
    @ResponseStatus(HttpStatus.ACCEPTED)
    R<PlanningJobs.BaselineBatch> submit(@AuthenticationPrincipal Jwt account, @PathVariable long id,
                                         @RequestHeader("Idempotency-Key") UUID key, HttpServletResponse response) {
        return ok(response, jobs.submitBaselines(Long.parseLong(account.getSubject()), id, "baselines:" + key));
    }

    private R<PlanningJobs.BaselineBatch> ok(HttpServletResponse response, PlanningJobs.BaselineBatch batch) {
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), batch);
    }
}
