package com.wanyue.trip.conversation;

import com.wanyue.trip.conversation.PlanningJobs.BaselinePlan;
import com.wanyue.trip.conversation.PlanningJobs.Event;
import com.wanyue.trip.conversation.PlanningJobs.Job;
import com.wanyue.trip.conversation.PlanningJobs.Kind;
import com.wanyue.trip.conversation.PlanningJobs.State;
import com.wanyue.trip.conversation.PlanningJobs.View;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.List;
import java.util.Optional;
import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.json.JsonMapper;

@Repository
@Profile("auth & !poc")
class PlanningRepository {
    private static final String KINDS = "('PREPARE', 'BASELINE_DRIVING', 'BASELINE_RAIL')";
    private final JdbcTemplate db;
    private final JsonMapper json;

    PlanningRepository(JdbcTemplate db, JsonMapper json) {
        this.db = db;
        this.json = json;
    }

    Optional<Job> byKey(long ownerId, Kind kind, String key) {
        return find("j.owner_id = ? AND j.kind = ? AND j.idempotency_key = ?", ownerId, kind.name(), key);
    }

    Optional<Job> byId(long ownerId, long id, boolean lock) {
        return find("j.owner_id = ? AND j.id = ? AND j.kind IN " + KINDS + (lock ? " FOR UPDATE" : ""), ownerId, id);
    }

    Optional<Job> latest(long ownerId, long intentId, Kind kind) {
        return find("j.owner_id = ? AND j.intent_id = ? AND j.kind = ? ORDER BY j.id DESC LIMIT 1",
            ownerId, intentId, kind.name());
    }

    int queued() {
        return db.queryForObject("""
            SELECT COUNT(*) FROM planning_job WHERE kind IN %s AND state IN ('QUEUED', 'RUNNING')
            """.formatted(KINDS), Integer.class);
    }

    int queued(long ownerId) {
        return db.queryForObject("""
            SELECT COUNT(*) FROM planning_job WHERE owner_id = ? AND kind IN %s AND state IN ('QUEUED', 'RUNNING')
            """.formatted(KINDS), Integer.class, ownerId);
    }

    void insert(long id, long owner, Kind kind, long intent, String key) {
        db.update("""
            INSERT INTO planning_job(id, owner_id, kind, intent_id, state, stage, idempotency_key)
            VALUES (?, ?, ?, ?, 'QUEUED', 'WAITING', ?)
            """, id, owner, kind.name(), intent, key);
    }

    void cancel(long id) {
        db.update("""
            UPDATE planning_job SET state = 'CANCELED', stage = 'STOPPED', cancel_requested = TRUE,
                   lease_token = NULL, lease_until = NULL WHERE id = ?
            """, id);
    }

    Optional<Job> nextRunnable() {
        return find("""
            j.kind IN %s AND j.cancel_requested = FALSE AND
            ((j.state = 'QUEUED' AND j.run_after <= UTC_TIMESTAMP(3))
              OR (j.state = 'RUNNING' AND j.lease_until <= UTC_TIMESTAMP(3)))
            ORDER BY j.run_after, j.id LIMIT 1 FOR UPDATE SKIP LOCKED
            """.formatted(KINDS));
    }

    void claim(long id, String stage, String token, int leaseSeconds) {
        db.update("""
            UPDATE planning_job SET state = 'RUNNING', stage = ?, attempt = attempt + 1,
                   lease_token = ?, lease_until = UTC_TIMESTAMP(3) + INTERVAL ? SECOND WHERE id = ?
            """, stage, token, leaseSeconds, id);
    }

    Optional<Job> leased(long id, String token, boolean lock) {
        return find("""
            j.id = ? AND j.state = 'RUNNING' AND j.cancel_requested = FALSE
            AND j.lease_token = ? AND j.lease_until > UTC_TIMESTAMP(3)
            """ + (lock ? " FOR UPDATE" : ""), id, token);
    }

    void insertBaseline(long id, long jobId, String validationState, BaselineRoutes.Route route) {
        db.update("""
            INSERT INTO plan_candidate(id, job_id, strategy, validation_state, payload_json)
            VALUES (?, ?, 'BASELINE', ?, CAST(? AS JSON))
            """, id, jobId, validationState, json.writeValueAsString(route));
    }

    List<BaselinePlan> plans(long jobId) {
        return db.query("""
            SELECT id, payload_json FROM plan_candidate WHERE job_id = ? AND strategy = 'BASELINE' ORDER BY id
            """, (row, index) -> new BaselinePlan(row.getString("id"),
                json.readValue(row.getString("payload_json"), BaselineRoutes.Route.class)), jobId);
    }

    Optional<PlanComparison.Baseline> comparisonBaseline(long ownerId, long intentId, Kind kind) {
        return db.query("""
            SELECT j.id AS job_id, p.payload_json
              FROM planning_job j JOIN plan_candidate p ON p.job_id = j.id
             WHERE j.owner_id = ? AND j.intent_id = ? AND j.kind = ?
               AND j.state IN ('SUCCEEDED', 'PARTIAL') AND p.strategy = 'BASELINE'
             ORDER BY j.id DESC, p.id DESC LIMIT 1
            """, (row, index) -> new PlanComparison.Baseline(row.getString("job_id"),
                decodeRoute(row.getString("payload_json"))), ownerId, intentId, kind.name()).stream().findFirst();
    }

    private BaselineRoutes.Route decodeRoute(String payload) {
        try {
            return json.readValue(payload, BaselineRoutes.Route.class);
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

    void finish(long id, State state, String stage) {
        db.update("""
            UPDATE planning_job SET state = ?, stage = ?, lease_token = NULL, lease_until = NULL WHERE id = ?
            """, state.name(), stage, id);
    }

    void insertEvent(long jobId, long seq, String event, View state) {
        db.update("INSERT INTO planning_event(job_id, seq, event_type, payload_json) VALUES (?, ?, ?, CAST(? AS JSON))",
            jobId, seq, event, json.writeValueAsString(state));
    }

    List<String> baselineIds(long jobId) {
        return db.query("SELECT id FROM plan_candidate WHERE job_id = ? AND strategy = 'BASELINE' ORDER BY id",
            (row, index) -> row.getString("id"), jobId);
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
}
