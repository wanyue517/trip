package com.wanyue.trip.conversation;

import com.wanyue.trip.auth.AuthRateLimiter;
import java.math.BigDecimal;
import java.util.List;
import java.util.Set;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class RoutePlanningService {
    private final PlanningJobs jobs;
    private final IntentSnapshots intents;
    private final DetourEvaluator evaluator;
    private final PlanNarrative narrative;
    private final AmapReferences references;
    private final AuthRateLimiter rate;
    private final Semaphore slots = new Semaphore(4);

    RoutePlanningService(PlanningJobs jobs, IntentSnapshots intents, DetourEvaluator evaluator,
                         PlanNarrative narrative, AmapReferences references, AuthRateLimiter rate) {
        this.jobs = jobs;
        this.intents = intents;
        this.evaluator = evaluator;
        this.narrative = narrative;
        this.references = references;
        this.rate = rate;
    }

    AmapReferences.Report references(long owner, long id) {
        var intent = intents.confirmedDetails(owner, id);
        rate.requireAvailable(rate.count("travel-reference-user", Long.toString(owner)), 8);
        rate.requireAvailable(rate.count("travel-reference-global", "amap"), 40);
        return references.query(intent.origin(), intent.destination());
    }

    PlanComparison.Report compare(long owner, long id, BigDecimal cap, boolean strictBudget, boolean includeExplanation) {
        var intent = intents.confirmedDetails(owner, id).normalize(true);
        if (strictBudget && cap == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
        var report = PlanComparison.compare(Long.toString(id), jobs.comparisonBaselines(owner, id, intent), null,
            cap, strictBudget);
        if (includeExplanation) {
            report = report.withExplanation(narrative.explain(Long.toString(owner), report.options()));
        }
        return report;
    }

    DetourEvaluator.Report detours(long owner, long id, List<String> candidates, int stayMinutes, Set<Integer> lockedLegs) {
        var job = jobs.read(owner, id);
        var plan = jobs.plans(owner, id).stream().findFirst()
            .orElseThrow(() -> new ResponseStatusException(HttpStatus.CONFLICT));
        var locked = lockedLegs == null ? Set.<Integer>of() : lockedLegs;
        if (locked.stream().anyMatch(index -> index >= plan.route().legs().size())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
        long intentId = Long.parseLong(job.intentId());
        var intent = intents.confirmedDetails(owner, intentId).normalize(true);
        if (!PlanValidation.baseline(plan.route(), intent, PlanningJobs.Kind.valueOf(job.kind()).mode())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
        rate.requireAvailable(rate.count("detour-owner", Long.toString(owner)), 4);
        rate.requireAvailable(rate.count("detour-global", "amap"), 20);
        if (!slots.tryAcquire()) { throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS); }
        try {
            long start = System.nanoTime();
            var proposals = evaluator.evaluate(plan.route(), intent, candidates, stayMinutes, locked,
                () -> !Thread.currentThread().isInterrupted() && System.nanoTime() - start < TimeUnit.SECONDS.toNanos(9));
            var detours = new PlanComparison.Detours(new PlanComparison.Baseline(job.id(), plan.route()), proposals);
            var comparison = PlanComparison.compare(job.intentId(), jobs.comparisonBaselines(owner, intentId, intent), detours, null, false);
            return new DetourEvaluator.Report(proposals, comparison);
        } finally {
            slots.release();
        }
    }
}
