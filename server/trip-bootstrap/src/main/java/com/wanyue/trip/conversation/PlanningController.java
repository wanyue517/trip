package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.annotation.PreDestroy;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import java.io.IOException;
import java.util.List;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

@RestController
@Profile("auth & !poc")
@RequestMapping("/api/v1/planning/jobs")
class PlanningController {
    private final PlanningJobs jobs;
    private final ThreadPoolExecutor streams = new ThreadPoolExecutor(0, 12, 30, TimeUnit.SECONDS,
        new SynchronousQueue<>());

    PlanningController(PlanningJobs jobs) {
        this.jobs = jobs;
    }

    @PostMapping
    @ResponseStatus(HttpStatus.ACCEPTED)
    R<PlanningJobs.View> submit(@AuthenticationPrincipal Jwt principal,
                               @RequestHeader("Idempotency-Key") String key,
                               @Valid @RequestBody Submit body, HttpServletResponse response) {
        if (!key.matches("[A-Za-z0-9._:-]{1,128}")) { throw invalid(); }
        return ok(response, jobs.submit(owner(principal), intentId(body.intentId()), body.kind(), key));
    }

    @GetMapping
    R<LatestJob> latest(@AuthenticationPrincipal Jwt principal, @RequestParam long intentId,
                        @RequestParam(defaultValue = "PREPARE") PlanningJobs.Kind kind,
                        HttpServletResponse response) {
        if (intentId < 1) { throw invalid(); }
        return ok(response, new LatestJob(jobs.latest(owner(principal), intentId, kind)));
    }

    @GetMapping("/{id}")
    R<PlanningJobs.View> read(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                             HttpServletResponse response) {
        return ok(response, jobs.read(owner(principal), id));
    }

    @GetMapping("/{id}/plans")
    R<Plans> plans(@AuthenticationPrincipal Jwt principal, @PathVariable long id, HttpServletResponse response) {
        return ok(response, new Plans(jobs.plans(owner(principal), id)));
    }

    @PostMapping("/{id}/cancel")
    R<PlanningJobs.View> cancel(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                               HttpServletResponse response) {
        return ok(response, jobs.cancel(owner(principal), id));
    }

    @GetMapping(value = "/{id}/events", produces = MediaType.TEXT_EVENT_STREAM_VALUE)
    SseEmitter events(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                      @RequestHeader(name = "Last-Event-ID", required = false) Long lastEvent,
                      @RequestParam(defaultValue = "0") long afterSeq, HttpServletResponse response) {
        long ownerId = owner(principal);
        long cursor = lastEvent == null ? afterSeq : lastEvent;
        if (cursor < 0 || cursor > jobs.read(ownerId, id).lastSeq()) { throw invalid(); }
        response.setHeader("Cache-Control", "no-store");
        response.setHeader("X-Accel-Buffering", "no");

        var emitter = new SseEmitter(20_000L);
        var stopped = new AtomicBoolean();
        emitter.onCompletion(() -> stopped.set(true));
        emitter.onTimeout(() -> { stopped.set(true); emitter.complete(); });
        emitter.onError(error -> stopped.set(true));
        try {
            streams.execute(() -> stream(emitter, stopped, ownerId, id, cursor));
        } catch (RejectedExecutionException full) {
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
        }
        return emitter;
    }

    private void stream(SseEmitter emitter, AtomicBoolean stopped, long owner, long id, long cursor) {
        long heartbeat = System.nanoTime();
        try {
            emitter.send(SseEmitter.event().comment("connected"));
            while (!stopped.get()) {
                for (var event : jobs.events(owner, id, cursor)) {
                    emitter.send(SseEmitter.event().id(Long.toString(event.seq())).name(event.type())
                        .data(event.payload(), MediaType.APPLICATION_JSON));
                    cursor = event.seq();
                }
                var latest = jobs.read(owner, id);
                if (latest.state().terminal() && cursor >= latest.lastSeq()) { break; }
                if (System.nanoTime() - heartbeat >= TimeUnit.SECONDS.toNanos(5)) {
                    emitter.send(SseEmitter.event().comment("heartbeat"));
                    heartbeat = System.nanoTime();
                }
                Thread.sleep(250);
            }
        } catch (IOException | IllegalStateException disconnected) {
            // The client can replay from its last complete event.
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
        } finally {
            emitter.complete();
        }
    }

    @PreDestroy
    void stopStreams() { streams.shutdownNow(); }

    private long owner(Jwt principal) { return Long.parseLong(principal.getSubject()); }

    private long intentId(String raw) {
        try {
            return Long.parseLong(raw);
        } catch (NumberFormatException invalidId) {
            throw invalid();
        }
    }

    private ResponseStatusException invalid() { return new ResponseStatusException(HttpStatus.BAD_REQUEST); }

    private <T> R<T> ok(HttpServletResponse response, T data) {
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), data);
    }

    record Submit(@NotBlank @Pattern(regexp = "[1-9][0-9]{0,18}") String intentId,
                  @NotNull PlanningJobs.Kind kind) {}
    record LatestJob(PlanningJobs.View job) {}
    record Plans(List<PlanningJobs.BaselinePlan> list) {}
}
