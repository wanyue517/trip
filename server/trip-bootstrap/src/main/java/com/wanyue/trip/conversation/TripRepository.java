package com.wanyue.trip.conversation;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.HexFormat;
import java.util.List;
import java.util.Optional;
import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
import tools.jackson.databind.ObjectMapper;

@Repository
@Profile("auth & !poc")
class TripRepository {
    private final JdbcTemplate db;
    private final ObjectMapper json;

    TripRepository(JdbcTemplate db, ObjectMapper json) {
        this.db = db;
        this.json = json;
    }

    Optional<Long> findBySource(long owner, long job) {
        return db.query("""
            SELECT t.id FROM trip_plan_source s
            JOIN trip_version v ON v.id = s.trip_version_id JOIN trip t ON t.id = v.trip_id
            WHERE t.owner_id = ? AND s.source_job_id = ?
            """, (row, index) -> row.getLong("id"), owner, job).stream().findFirst();
    }

    Optional<SavedTrip> detail(long owner, long id) {
        return db.query("""
            SELECT t.*, s.snapshot_json FROM trip t
            LEFT JOIN trip_version v ON v.trip_id = t.id AND v.version_no = t.current_version
            LEFT JOIN trip_plan_source s ON s.trip_version_id = v.id
            WHERE t.owner_id = ? AND t.id = ?
            """, (row, index) -> {
            String snapshot = row.getString("snapshot_json");
            return new SavedTrip(summary(row), snapshot == null ? null : json.readValue(snapshot, SavedTrip.Snapshot.class));
        }, owner, id).stream().findFirst();
    }

    List<SavedTrip.Summary> list(long owner, Long before, int limit) {
        String sql = "SELECT * FROM trip WHERE owner_id = ?";
        if (before != null) {
            return db.query(sql + " AND id < ? ORDER BY id DESC LIMIT ?", (row, index) -> summary(row), owner, before, limit);
        }
        return db.query(sql + " ORDER BY id DESC LIMIT ?", (row, index) -> summary(row), owner, limit);
    }

    void insert(long trip, long version, long owner, long job, String title, String timezone, SavedTrip.Snapshot snapshot) {
        var intent = snapshot.intent();
        var payload = json.writeValueAsString(snapshot);
        db.update("""
            INSERT INTO trip(id, owner_id, title, state, timezone, current_version, start_date, end_date)
            VALUES (?, ?, ?, 'DRAFT', ?, 1, ?, ?)
            """, trip, owner, title, timezone, intent.startDate(), intent.endDate());
        db.update("""
            INSERT INTO trip_version(id, trip_id, version_no, reason, actor_id, snapshot_hash)
            VALUES (?, ?, 1, 'SELECTED_PLAN', ?, ?)
            """, version, trip, owner, hash(payload));
        db.update("INSERT INTO trip_plan_source(trip_version_id, source_job_id, snapshot_json) VALUES (?, ?, ?)",
            version, job, payload);
    }

    void insertStop(long id, long version, BaselineRoutes.Stop stop) {
        var place = stop.place();
        String role = stop.order() == 0 ? "ORIGIN" : "VISIT";
        db.update("""
            INSERT INTO city_stop(id, trip_version_id, node_key, seq, display_name, `role`, source, required, coord_ref)
            VALUES (?, ?, ?, ?, ?, ?, 'USER_INTENT', TRUE, ?)
            """, id, version, nodeKey(stop.order()), stop.order(), stop.name(), role,
            place == null ? null : json.writeValueAsString(place.coordinate()));
    }

    void insertLeg(long id, long version, AmapReferences.Mode mode, BaselineRoutes.Leg leg) {
        Long duration = leg.doorToDoorSeconds();
        String verification = switch (leg.status()) {
            case SAME_LOCATION -> "VERIFIED_REFERENCE";
            case ESTIMATED -> "ESTIMATED";
            default -> "UNVERIFIED";
        };
        db.update("""
            INSERT INTO transport_leg(id, trip_version_id, leg_key, from_node_key, to_node_key, mode,
                                      duration_min, verification, geometry_type)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, id, version, "leg-" + leg.from(), nodeKey(leg.from()), nodeKey(leg.to()), mode.name(),
            duration == null ? null : (duration + 59) / 60, verification,
            leg.reference() != null && !leg.reference().shape().isEmpty() ? "POLYLINE" : "SCHEMATIC");
    }

    private static SavedTrip.Summary summary(ResultSet row) throws SQLException {
        return new SavedTrip.Summary(row.getString("id"), row.getString("title"), row.getString("state"),
            row.getString("timezone"), row.getString("start_date"), row.getString("end_date"), row.getInt("current_version"));
    }

    private static String nodeKey(int order) { return "stop-" + order; }

    private static String hash(String payload) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(payload.getBytes(StandardCharsets.UTF_8)));
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }
}
