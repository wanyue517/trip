package com.wanyue.trip.conversation;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.json.JsonMapper;

@Service
@Profile("auth & !poc")
class PlanningJobs {
    private static final String KINDS = "('PREPARE', 'BASELINE_DRIVING', 'BASELINE_RAIL')";
    private static final int MAX_ATTEMPTS = 3;
    private final JdbcTemplate db;
    private final JsonMapper json;
    private final ConversationRepository conversations;
    private final IntentSnapshots intents;

    PlanningJobs(JdbcTemplate db, JsonMapper json, ConversationRepository conversations, IntentSnapshots intents) {
        this.db = db;
        this.json = json;
        this.conversations = conversations;
        this.intents = intents;
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public View submit(long ownerId, long intentId, Kind kind, String key) {
        conversations.lockOwner(ownerId);
        var existing = find("j.owner_id = ? AND j.kind = ? AND j.idempotency_key = ?", ownerId, kind.name(), key);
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
        int queued = db.queryForObject("""
            SELECT COUNT(*) FROM planning_job WHERE kind IN %s AND state IN ('QUEUED', 'RUNNING')
            """.formatted(KINDS), Integer.class);
        int personal = db.queryForObject("""
            SELECT COUNT(*) FROM planning_job WHERE owner_id = ? AND kind IN %s AND state IN ('QUEUED', 'RUNNING')
            """.formatted(KINDS), Integer.class, ownerId);
        if (queued >= 20 || personal >= 1) { throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS); }
        db.update("""
            INSERT INTO planning_job(id, owner_id, kind, intent_id, state, stage, idempotency_key)
            VALUES (?, ?, ?, ?, 'QUEUED', 'WAITING', ?)
            """, id, ownerId, kind.name(), intentId, key);
        return record(require(ownerId, id, false), "queued");
    }

    View read(long ownerId, long jobId) {
        return view(require(ownerId, jobId, false));
    }

    View latest(long ownerId, long intentId, Kind kind) {
        return find("j.owner_id = ? AND j.intent_id = ? AND j.kind = ? ORDER BY j.id DESC LIMIT 1",
            ownerId, intentId, kind.name()).map(this::view).orElse(null);
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public View cancel(long ownerId, long jobId) {
        Job job = require(ownerId, jobId, true);
        if (job.state().terminal()) { return view(job); }
        db.update("""
            UPDATE planning_job SET state = 'CANCELED', stage = 'STOPPED', cancel_requested = TRUE,
                   lease_token = NULL, lease_until = NULL WHERE id = ?
            """, jobId);
        return record(require(ownerId, jobId, false), "canceled");
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public Optional<Claim> claim() {
        var next = find("""
            j.kind IN %s AND j.cancel_requested = FALSE AND
            ((j.state = 'QUEUED' AND j.run_after <= UTC_TIMESTAMP(3))
              OR (j.state = 'RUNNING' AND j.lease_until <= UTC_TIMESTAMP(3)))
            ORDER BY j.run_after, j.id LIMIT 1 FOR UPDATE SKIP LOCKED
            """.formatted(KINDS));
        if (next.isEmpty()) { return Optional.empty(); }
        Job job = next.get();
        if (job.attempt() >= MAX_ATTEMPTS) {
            finishLocked(job, State.FAILED, "LEASE_EXHAUSTED", "error");
            return Optional.empty();
        }
        String token = UUID.randomUUID().toString();
        db.update("""
            UPDATE planning_job SET state = 'RUNNING', stage = ?, attempt = attempt + 1,
                   lease_token = ?, lease_until = UTC_TIMESTAMP(3) + INTERVAL ? SECOND WHERE id = ?
            """, job.kind() == Kind.PREPARE ? "CHECKING_INTENT" : "BUILDING_BASELINE", token,
            job.kind() == Kind.PREPARE ? 30 : 120, job.id());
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
            db.update("""
                INSERT INTO plan_candidate(id, job_id, strategy, validation_state, payload_json)
                VALUES (?, ?, 'BASELINE', ?, CAST(? AS JSON))
                """, conversations.nextId("candidate"), job.id(), complete ? "READY" : "PARTIAL",
                json.writeValueAsString(route));
            finishLocked(job, complete ? State.SUCCEEDED : State.PARTIAL,
                complete ? "BASELINE_READY" : "BASELINE_PARTIAL", "completed");
        });
    }

    private Optional<Job> leased(Claim claim, boolean lock) {
        return find("""
            j.id = ? AND j.state = 'RUNNING' AND j.cancel_requested = FALSE
            AND j.lease_token = ? AND j.lease_until > UTC_TIMESTAMP(3)
            """ + (lock ? " FOR UPDATE" : ""), claim.jobId(), claim.token());
    }

    List<BaselinePlan> plans(long ownerId, long jobId) {
        require(ownerId, jobId, false);
        return db.query("""
            SELECT id, payload_json FROM plan_candidate WHERE job_id = ? AND strategy = 'BASELINE' ORDER BY id
            """, (row, index) -> new BaselinePlan(row.getString("id"),
                json.readValue(row.getString("payload_json"), BaselineRoutes.Route.class)), jobId);
    }

    List<PlanComparison.Baseline> comparisonBaselines(long ownerId, long intentId, IntentDetails intent) {
        var baselines = new ArrayList<PlanComparison.Baseline>();
        for (Kind kind : List.of(Kind.BASELINE_DRIVING, Kind.BASELINE_RAIL)) {
            baselines.addAll(db.query("""
                SELECT j.id AS job_id, p.payload_json
                  FROM planning_job j JOIN plan_candidate p ON p.job_id = j.id
                 WHERE j.owner_id = ? AND j.intent_id = ? AND j.kind = ?
                   AND j.state IN ('SUCCEEDED', 'PARTIAL') AND p.strategy = 'BASELINE'
                 ORDER BY j.id DESC, p.id DESC LIMIT 1
                """, (row, index) -> new PlanComparison.Baseline(row.getString("job_id"),
                    comparisonRoute(row.getString("payload_json"), intent, kind.mode())),
                ownerId, intentId, kind.name()));
        }
        return baselines;
    }

    private BaselineRoutes.Route comparisonRoute(String payload, IntentDetails intent, AmapReferences.Mode mode) {
        try {
            var route = json.readValue(payload, BaselineRoutes.Route.class);
            return PlanValidation.baseline(route, intent, mode) ? route : null;
        } catch (JacksonException invalidPayload) {
            return null;
        }
    }

    List<Event> events(long ownerId, long jobId, long after) {
        return db.query("""
            SELECT e.seq, e.event_type, e.payload_json FROM planning_event e JOIN planning_job j ON j.id = e.job_id
             WHERE j.owner_id = ? AND j.id = ? AND j.kind IN %s AND e.seq > ?
             ORDER BY e.seq LIMIT 50
            """.formatted(KINDS), (row, index) -> new Event(row.getLong("seq"), row.getString("event_type"),
                json.readValue(row.getString("payload_json"), View.class)), ownerId, jobId, after);
    }

    private void finishLocked(Job job, State state, String stage, String event) {
        db.update("""
            UPDATE planning_job SET state = ?, stage = ?, lease_token = NULL, lease_until = NULL WHERE id = ?
            """, state.name(), stage, job.id());
        record(require(job.ownerId(), job.id(), false), event);
    }

    private View record(Job job, String event) {
        long seq = job.lastSeq() + 1;
        View state = view(job, seq);
        db.update("INSERT INTO planning_event(job_id, seq, event_type, payload_json) VALUES (?, ?, ?, CAST(? AS JSON))",
            job.id(), seq, event, json.writeValueAsString(state));
        return state;
    }

    private View view(Job job) {
        return view(job, job.lastSeq());
    }

    private View view(Job job, long seq) {
        List<String> ids = job.kind() == Kind.PREPARE || (job.state() != State.PARTIAL && job.state() != State.SUCCEEDED)
            ? List.of() : db.query("SELECT id FROM plan_candidate WHERE job_id = ? AND strategy = 'BASELINE' ORDER BY id",
                (row, index) -> row.getString("id"), job.id());
        return new View(Long.toString(job.id()), Long.toString(job.intentId()), job.kind().name(), job.state(), job.stage(), seq, ids);
    }

    private Job require(long ownerId, long jobId, boolean lock) {
        return find("j.owner_id = ? AND j.id = ? AND j.kind IN " + KINDS + (lock ? " FOR UPDATE" : ""), ownerId, jobId)
            .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND));
    }

    private Optional<Job> find(String condition, Object... args) {
        return db.query("""
            SELECT j.id, j.owner_id, j.intent_id, j.kind, j.state, j.stage, j.attempt,
                   COALESCE((SELECT MAX(e.seq) FROM planning_event e WHERE e.job_id = j.id), 0) AS last_seq
              FROM planning_job j WHERE
            """ + " " + condition, (row, index) -> job(row), args).stream().findFirst();
    }

    private Job job(ResultSet row) throws SQLException {
        return new Job(row.getLong("id"), row.getLong("owner_id"), row.getLong("intent_id"),
            Kind.valueOf(row.getString("kind")), State.valueOf(row.getString("state")), row.getString("stage"),
            row.getInt("attempt"), row.getLong("last_seq"));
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

    private record Job(long id, long ownerId, long intentId, Kind kind, State state, String stage, int attempt, long lastSeq) {}
    record Claim(long jobId, long ownerId, long intentId, Kind kind, String token) {}
    record View(String id, String intentId, String kind, State state, String stage, long lastSeq, List<String> candidateIds) {}
    record Event(long seq, String type, View payload) {}
    record BaselinePlan(String id, BaselineRoutes.Route route) {}
}
