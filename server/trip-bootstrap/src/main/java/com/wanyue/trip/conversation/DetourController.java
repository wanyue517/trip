package com.wanyue.trip.conversation;

import com.wanyue.trip.auth.AuthRateLimiter;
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
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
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
class DetourController {
    private final PlanningJobs jobs;
    private final IntentSnapshots intents;
    private final DetourEvaluator evaluator;
    private final AuthRateLimiter rate;
    private final Semaphore slots = new Semaphore(4);

    DetourController(PlanningJobs jobs, IntentSnapshots intents, DetourEvaluator evaluator, AuthRateLimiter rate) {
        this.jobs = jobs;
        this.intents = intents;
        this.evaluator = evaluator;
        this.rate = rate;
    }

    @PostMapping("/api/v1/planning/jobs/{id}/detours")
    R<DetourEvaluator.Report> evaluate(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                                       @Valid @RequestBody Evaluation body, HttpServletResponse response) {
        long owner = Long.parseLong(principal.getSubject());
        var job = jobs.read(owner, id);
        var plan = jobs.plans(owner, id).stream().findFirst()
            .orElseThrow(() -> new ResponseStatusException(HttpStatus.CONFLICT));
        var locked = body.lockedLegs() == null ? Set.<Integer>of() : body.lockedLegs();
        if (locked.stream().anyMatch(index -> index >= plan.route().legs().size())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
        long intentId = Long.parseLong(job.intentId());
        var intent = intents.confirmedDetails(owner, intentId).normalize(true);
        if (!PlanValidation.baseline(plan.route(), intent, PlanningJobs.Kind.valueOf(job.kind()).mode())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
        rate.requireAvailable(rate.count("detour-owner", principal.getSubject()), 4);
        rate.requireAvailable(rate.count("detour-global", "amap"), 20);
        if (!slots.tryAcquire()) { throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS); }
        try {
            long start = System.nanoTime();
            var proposals = evaluator.evaluate(plan.route(), intent, body.candidates(), body.stayMinutes(), locked,
                () -> !Thread.currentThread().isInterrupted() && System.nanoTime() - start < TimeUnit.SECONDS.toNanos(9));
            response.setHeader("Cache-Control", "no-store");
            var detours = new PlanComparison.Detours(new PlanComparison.Baseline(job.id(), plan.route()), proposals);
            var comparison = PlanComparison.compare(job.intentId(), jobs.comparisonBaselines(owner, intentId, intent), detours, null, false);
            return R.success(response.getHeader("X-Request-Id"), new DetourEvaluator.Report(proposals, comparison));
        } finally {
            slots.release();
        }
    }

    record Evaluation(@NotNull @Size(min = 1, max = 8) List<@NotBlank @Size(max = 120) String> candidates,
                      @NotNull @Min(15) @Max(720) Integer stayMinutes,
                      @Size(max = 11) Set<@NotNull @Min(0) Integer> lockedLegs) {}
}
