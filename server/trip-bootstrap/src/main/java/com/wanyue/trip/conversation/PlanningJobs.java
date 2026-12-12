package com.wanyue.trip.conversation;

import java.util.ArrayList;
import java.util.EnumMap;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class PlanningJobs {
    private static final int MAX_ATTEMPTS = 3;
    private static final List<Kind> BASELINE_KINDS = List.of(Kind.BASELINE_DRIVING, Kind.BASELINE_RAIL);
    private final PlanningRepository repository;
    private final ConversationRepository conversations;
    private final IntentSnapshots intents;

    PlanningJobs(PlanningRepository repository, ConversationRepository conversations, IntentSnapshots intents) {
        this.repository = repository;
        this.conversations = conversations;
        this.intents = intents;
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public View submit(long ownerId, long intentId, Kind kind, String key) {
        conversations.lockOwner(ownerId);
        var existing = repository.byKey(ownerId, kind, key);
        if (existing.isPresent()) {
            Job job = existing.get();
            if (job.intentId() != intentId) { throw new ResponseStatusException(HttpStatus.CONFLICT); }
            return view(job);
        }
        var intent = intents.requireCurrentConfirmed(ownerId, intentId);
        if (kind != Kind.PREPARE && intent.mustVisit().size() > BaselineRoutes.MAX_REQUIRED_STOPS) {
            throw new ResponseStatusException(HttpStatusCode.valueOf(422));
        }
        // Lock the job sequence before reading queue counts. Concurrent submissions share this lock.
        long id = conversations.nextId("job");
        int queued = repository.queued();
        int personal = repository.queued(ownerId);
        if (queued >= 20 || personal >= 1) { throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS); }
        repository.insert(id, ownerId, kind, intentId, key);
        return record(require(ownerId, id, false), "queued");
    }

    View read(long ownerId, long jobId) {
        return view(require(ownerId, jobId, false));
    }

    View latest(long ownerId, long intentId, Kind kind) {
        return repository.latest(ownerId, intentId, kind).map(this::view).orElse(null);
    }

    BaselineBatch baselines(long owner, long intent) {
        intents.confirmedDetails(owner, intent);
        return new BaselineBatch(latest(owner, intent, Kind.BASELINE_DRIVING), latest(owner, intent, Kind.BASELINE_RAIL));
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public BaselineBatch submitBaselines(long owner, long intentId, String key) {
        return submitBaselines(owner, intentId, key, BASELINE_KINDS);
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public BaselineBatch submitBaselines(long owner, long intentId, String key, List<Kind> requested) {
        conversations.lockOwner(owner);
        intents.confirmedDetails(owner, intentId);
        var selected = new EnumMap<Kind, View>(Kind.class);
        for (Kind kind : requested) {
            var replay = repository.byKey(owner, kind, key);
            if (replay.isPresent()) {
                if (replay.get().intentId() != intentId) { throw new ResponseStatusException(HttpStatus.CONFLICT); }
                selected.put(kind, view(replay.get()));
                continue;
            }
            repository.latest(owner, intentId, kind)
                .filter(job -> job.state() != State.FAILED && job.state() != State.CANCELED)
                .ifPresent(job -> selected.put(kind, view(job)));
        }
        var missing = requested.stream().filter(kind -> !selected.containsKey(kind)).toList();
        if (!missing.isEmpty()) {
            var intent = intents.requireCurrentConfirmed(owner, intentId);
            if (intent.mustVisit().size() > BaselineRoutes.MAX_REQUIRED_STOPS) {
                throw new ResponseStatusException(HttpStatusCode.valueOf(422));
            }
            // Acquire the same sequence lock as single submissions before checking global capacity.
            long firstId = conversations.nextId("job");
            long activeForIntent = selected.values().stream().filter(job -> !job.state().terminal()).count();
            if (repository.queued() + missing.size() > 20 || repository.queued(owner) > activeForIntent) {
                throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
            }
            for (int index = 0; index < missing.size(); index++) {
                Kind kind = missing.get(index);
                long id = index == 0 ? firstId : conversations.nextId("job");
                repository.insert(id, owner, kind, intentId, key);
                selected.put(kind, record(require(owner, id, false), "queued"));
            }
        }
        return new BaselineBatch(selected.get(Kind.BASELINE_DRIVING), selected.get(Kind.BASELINE_RAIL));
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public View cancel(long ownerId, long jobId) {
        Job job = require(ownerId, jobId, true);
        if (job.state().terminal()) { return view(job); }
        repository.cancel(jobId);
        return record(require(ownerId, jobId, false), "canceled");
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public Optional<Claim> claim() {
        var next = repository.nextRunnable();
        if (next.isEmpty()) { return Optional.empty(); }
        Job job = next.get();
        if (job.attempt() >= MAX_ATTEMPTS) {
            finishLocked(job, State.FAILED, "LEASE_EXHAUSTED", "error");
            return Optional.empty();
        }
        String token = UUID.randomUUID().toString();
        repository.claim(job.id(), job.kind() == Kind.PREPARE ? "CHECKING_INTENT" : "BUILDING_BASELINE",
            token, job.kind() == Kind.PREPARE ? 30 : 120);
        record(require(job.ownerId(), job.id(), false), "progress");
        return Optional.of(new Claim(job.id(), job.ownerId(), job.intentId(), job.kind(), token));
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public void finish(Claim claim, boolean valid) {
        leased(claim, true).ifPresent(job -> finishLocked(job, valid ? State.SUCCEEDED : State.FAILED,
            valid ? "INPUT_READY" : "VALIDATION_FAILED", valid ? "completed" : "error"));
    }

    boolean active(Claim claim) { return leased(claim, false).isPresent(); }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public void finishBaseline(Claim claim, BaselineRoutes.Route route, boolean valid) {
        leased(claim, true).ifPresent(job -> {
            if (!valid) {
                finishLocked(job, State.FAILED, "VALIDATION_FAILED", "error");
                return;
            }
            boolean complete = route.unknownLegCount() == 0;
            repository.insertBaseline(conversations.nextId("candidate"), job.id(), complete ? "READY" : "PARTIAL", route);
            finishLocked(job, complete ? State.SUCCEEDED : State.PARTIAL,
                complete ? "BASELINE_READY" : "BASELINE_PARTIAL", "completed");
        });
    }

    private Optional<Job> leased(Claim claim, boolean lock) {
        return repository.leased(claim.jobId(), claim.token(), lock);
    }

    List<BaselinePlan> plans(long ownerId, long jobId) {
        require(ownerId, jobId, false);
        return repository.plans(jobId);
    }

    List<PlanComparison.Baseline> comparisonBaselines(long ownerId, long intentId, IntentDetails intent) {
        var baselines = new ArrayList<PlanComparison.Baseline>();
        for (Kind kind : BASELINE_KINDS) {
            repository.comparisonBaseline(ownerId, intentId, kind).ifPresent(saved -> {
                var valid = PlanValidation.baseline(saved.route(), intent, kind.mode());
                baselines.add(valid ? saved : new PlanComparison.Baseline(saved.jobId(), null));
            });
        }
        return baselines;
    }

    List<Event> events(long ownerId, long jobId, long after) {
        return repository.events(ownerId, jobId, after);
    }

    private void finishLocked(Job job, State state, String stage, String event) {
        repository.finish(job.id(), state, stage);
        record(require(job.ownerId(), job.id(), false), event);
    }

    private View record(Job job, String event) {
        long seq = job.lastSeq() + 1;
        View state = view(job, seq);
        repository.insertEvent(job.id(), seq, event, state);
        return state;
    }

    private View view(Job job) {
        return view(job, job.lastSeq());
    }

    private View view(Job job, long seq) {
        List<String> ids = job.kind() == Kind.PREPARE || (job.state() != State.PARTIAL && job.state() != State.SUCCEEDED)
            ? List.of() : repository.baselineIds(job.id());
        return new View(Long.toString(job.id()), Long.toString(job.intentId()), job.kind().name(), job.state(), job.stage(), seq, ids);
    }

    private Job require(long ownerId, long jobId, boolean lock) {
        return repository.byId(ownerId, jobId, lock)
            .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND));
    }

    enum State {
        QUEUED, RUNNING, SUCCEEDED, PARTIAL, FAILED, CANCELED;

        boolean terminal() { return this != QUEUED && this != RUNNING; }
    }

    enum Kind {
        PREPARE, BASELINE_DRIVING, BASELINE_RAIL;

        AmapReferences.Mode mode() {
            return switch (this) {
                case BASELINE_DRIVING -> AmapReferences.Mode.DRIVING;
                case BASELINE_RAIL -> AmapReferences.Mode.RAIL;
                case PREPARE -> throw new IllegalStateException("Preparation has no transport mode");
            };
        }
    }

    record Job(long id, long ownerId, long intentId, Kind kind, State state, String stage, int attempt, long lastSeq) {}
    record Claim(long jobId, long ownerId, long intentId, Kind kind, String token) {}
    record View(String id, String intentId, String kind, State state, String stage, long lastSeq, List<String> candidateIds) {}
    record Event(long seq, String type, View payload) {}
    record BaselinePlan(String id, BaselineRoutes.Route route) {}
    record BaselineBatch(View driving, View rail) {}
}
