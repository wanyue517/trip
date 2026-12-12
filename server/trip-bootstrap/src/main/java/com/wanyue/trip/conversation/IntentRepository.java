package com.wanyue.trip.conversation;

import com.wanyue.trip.conversation.IntentSnapshots.Snapshot;
import com.wanyue.trip.conversation.IntentSnapshots.Source;
import com.wanyue.trip.conversation.IntentSnapshots.Status;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.List;
import java.util.Optional;
import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
import tools.jackson.databind.json.JsonMapper;

@Repository
@Profile("auth & !poc")
class IntentRepository {
    private final JdbcTemplate db;
    private final JsonMapper json;
    private final ConversationRepository conversations;

    IntentRepository(JdbcTemplate db, JsonMapper json, ConversationRepository conversations) {
        this.db = db;
        this.json = json;
        this.conversations = conversations;
    }

    Optional<Snapshot> priorConfirmed(long ownerId, long conversationId) {
        return read(ownerId, """
            s.conversation_id = ? AND JSON_UNQUOTE(JSON_EXTRACT(s.payload_json, '$.status')) = 'CONFIRMED'
             ORDER BY s.version_no DESC LIMIT 1
            """, conversationId);
    }

    List<Source> recent(long ownerId, long conversationId, int limit) {
        return db.query("""
            SELECT m.id, m.content FROM ai_message m JOIN ai_conversation c ON c.id = m.conversation_id
             WHERE c.owner_id = ? AND c.id = ? AND c.archived_at IS NULL AND m.`role` = 'user'
             ORDER BY m.id DESC LIMIT ?
            """, (row, index) -> new Source(row.getString("id"), row.getString("content")),
            ownerId, conversationId, limit);
    }

    String latestMessageLocked(long conversationId) {
        return db.query("""
            SELECT id FROM ai_message WHERE conversation_id = ? AND `role` = 'user'
             ORDER BY id DESC LIMIT 1 FOR UPDATE
            """, (row, index) -> row.getString("id"), conversationId).stream().findFirst().orElse(null);
    }

    Optional<Snapshot> latest(long ownerId, long conversationId) {
        return read(ownerId, "s.conversation_id = ? ORDER BY s.version_no DESC LIMIT 1", conversationId);
    }

    Optional<Snapshot> latestLocked(long ownerId, long conversationId) {
        return read(ownerId, "s.conversation_id = ? ORDER BY s.version_no DESC LIMIT 1 FOR UPDATE", conversationId);
    }

    Optional<Snapshot> byId(long ownerId, long id) {
        return read(ownerId, "s.id = ?", id);
    }

    private Optional<Snapshot> read(long ownerId, String clause, long id) {
        return db.query("""
            SELECT s.id, s.conversation_id, s.version_no, s.payload_json
              FROM intent_snapshot s JOIN ai_conversation c ON c.id = s.conversation_id
             WHERE c.owner_id = ? AND c.archived_at IS NULL AND
            """ + " " + clause, (row, index) -> snapshot(row), ownerId, id).stream().findFirst();
    }

    private Snapshot snapshot(ResultSet row) throws SQLException {
        Payload payload = json.readValue(row.getString("payload_json"), Payload.class);
        return new Snapshot(row.getString("id"), row.getString("conversation_id"), row.getInt("version_no"),
            payload.status(), payload.sourceMessageId(), payload.timeZone(), payload.details());
    }

    Snapshot insert(long conversationId, int version, Status status, String sourceMessageId, String timeZone,
                    IntentDetails details) {
        return insert(conversationId, version, status, sourceMessageId, timeZone, details, null);
    }

    Snapshot insert(long conversationId, int version, Status status, String sourceMessageId, String timeZone,
                    IntentDetails details, List<PlanningJobs.Kind> guideModes) {
        var payload = new Payload(status, sourceMessageId, timeZone, details, guideModes);
        long id = conversations.nextId("intent");
        db.update("""
            INSERT INTO intent_snapshot(id, conversation_id, version_no, payload_json, schema_version)
            VALUES (?, ?, ?, CAST(? AS JSON), 1)
            """, id, conversationId, version, json.writeValueAsString(payload));
        return new Snapshot(Long.toString(id), Long.toString(conversationId), version,
            payload.status(), payload.sourceMessageId(), payload.timeZone(), payload.details());
    }

    List<PlanningJobs.Kind> guideModes(long owner, long snapshotId) {
        return db.query("""
            SELECT s.payload_json FROM intent_snapshot s JOIN ai_conversation c ON c.id = s.conversation_id
             WHERE s.id = ? AND c.owner_id = ? AND c.archived_at IS NULL
            """, (row, index) -> json.readValue(row.getString("payload_json"), Payload.class), snapshotId, owner)
            .stream().findFirst().map(Payload::guideModes).orElse(null);
    }

    private record Payload(Status status, String sourceMessageId, String timeZone, IntentDetails details,
                           List<PlanningJobs.Kind> guideModes) {}
}
