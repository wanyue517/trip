package com.wanyue.trip.conversation;

import jakarta.annotation.PreDestroy;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.atomic.AtomicBoolean;
import org.springframework.context.annotation.Profile;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ResponseStatusException;

@Component
@Profile("auth & !poc")
class PlanningWorker {
    private final PlanningJobs jobs;
    private final IntentSnapshots intents;
    private final BaselineRoutes baselines;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final AtomicBoolean busy = new AtomicBoolean();

    PlanningWorker(PlanningJobs jobs, IntentSnapshots intents, BaselineRoutes baselines) {
        this.jobs = jobs;
        this.intents = intents;
        this.baselines = baselines;
    }

    @Scheduled(fixedDelay = 500)
    public void work() {
        if (!busy.compareAndSet(false, true)) { return; }
        try {
            worker.execute(() -> {
                try {
                    jobs.claim().ifPresent(this::run);
                } finally {
                    busy.set(false);
                }
            });
        } catch (RejectedExecutionException shuttingDown) {
            busy.set(false);
        }
    }

    private void run(PlanningJobs.Claim claim) {
        try {
            var intent = intents.confirmedDetails(claim.ownerId(), claim.intentId()).normalize(true);
            if (claim.kind() == PlanningJobs.Kind.PREPARE) {
                jobs.finish(claim, true);
                return;
            }
            var route = baselines.generate(intent, claim.kind().mode(),
                () -> !Thread.currentThread().isInterrupted() && jobs.active(claim));
            if (route != null) {
                jobs.finishBaseline(claim, route, PlanValidation.baseline(route, intent, claim.kind().mode()));
            }
        } catch (ResponseStatusException invalidIntent) {
            jobs.finish(claim, false);
        }
    }

    @PreDestroy
    void shutdown() { worker.shutdownNow(); }
}
