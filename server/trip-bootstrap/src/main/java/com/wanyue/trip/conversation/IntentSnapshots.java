package com.wanyue.trip.conversation;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.json.JsonMapper;

@Service
@Profile("auth & !poc")
class IntentSnapshots {
    private final JdbcTemplate db;
    private final JsonMapper json;
    private final ConversationRepository conversations;

    IntentSnapshots(JdbcTemplate db, JsonMapper json, ConversationRepository conversations) {
        this.db = db;
        this.json = json;
        this.conversations = conversations;
    }

    Snapshot current(long ownerId, long conversationId) {
        if (conversations.find(ownerId, conversationId).isEmpty()) { throw missing(); }
        return latest(ownerId, conversationId).orElse(null);
    }

    IntentDetails priorConfirmed(long ownerId, long conversationId) {
        return read(ownerId, """
            s.conversation_id = ? AND JSON_UNQUOTE(JSON_EXTRACT(s.payload_json, '$.status')) = 'CONFIRMED'
             ORDER BY s.version_no DESC LIMIT 1
            """, conversationId).map(Snapshot::details).orElse(null);
    }

    IntentDetails requireCurrentConfirmed(long ownerId, long snapshotId) {
        Snapshot saved = byId(ownerId, snapshotId).orElseThrow(IntentSnapshots::missing);
        long conversationId = Long.parseLong(saved.conversationId());
        lock(ownerId, conversationId);
        Snapshot latest = latestLocked(ownerId, conversationId).orElseThrow(IntentSnapshots::missing);
        if (!latest.id().equals(saved.id()) || latest.status() != Status.CONFIRMED) { throw conflict(); }
        verifyMessage(conversationId, latest.sourceMessageId());
        return latest.details();
    }

    IntentDetails confirmedDetails(long ownerId, long snapshotId) {
        Snapshot saved = byId(ownerId, snapshotId).orElseThrow(IntentSnapshots::missing);
        if (saved.status() != Status.CONFIRMED) { throw conflict(); }
        return saved.details();
    }

    List<Source> recent(long ownerId, long conversationId, int limit) {
        return db.query("""
            SELECT m.id, m.content FROM ai_message m JOIN ai_conversation c ON c.id = m.conversation_id
             WHERE c.owner_id = ? AND c.id = ? AND c.archived_at IS NULL AND m.`role` = 'user'
             ORDER BY m.id DESC LIMIT ?
            """, (row, index) -> new Source(row.getString("id"), row.getString("content")),
            ownerId, conversationId, limit);
    }

    @Transactional
    public Snapshot saveDraft(long ownerId, long conversationId, int baseVersion, String messageId,
                              String timeZone, IntentDetails details) {
        lock(ownerId, conversationId);
        var current = latest(ownerId, conversationId);
        if (current.map(Snapshot::version).orElse(0) != baseVersion) { throw conflict(); }
        verifyMessage(conversationId, messageId);
        return insert(conversationId, baseVersion + 1, new Payload(Status.DRAFT, messageId, timeZone, details));
    }

    @Transactional
    public Snapshot confirm(long ownerId, long snapshotId, IntentDetails details) {
        Snapshot base = byId(ownerId, snapshotId).orElseThrow(IntentSnapshots::missing);
        long conversationId = Long.parseLong(base.conversationId());
        lock(ownerId, conversationId);
        Snapshot latest = latestLocked(ownerId, conversationId).orElseThrow(IntentSnapshots::missing);
        verifyMessage(conversationId, base.sourceMessageId());
        if (latest.status() == Status.CONFIRMED && latest.details().equals(details)
            && (latest.id().equals(base.id()) || latest.version() == base.version() + 1)) {
            return latest;
        }
        if (!latest.id().equals(base.id())) { throw conflict(); }
        return insert(conversationId, base.version() + 1,
            new Payload(Status.CONFIRMED, base.sourceMessageId(), base.timeZone(), details));
    }

    private void verifyMessage(long conversationId, String expected) {
        String newest = db.query("""
            SELECT id FROM ai_message WHERE conversation_id = ? AND `role` = 'user'
             ORDER BY id DESC LIMIT 1 FOR UPDATE
            """, (row, index) -> row.getString("id"), conversationId).stream().findFirst().orElse(null);
        if (!Objects.equals(newest, expected)) { throw conflict(); }
    }

    private Optional<Snapshot> latest(long ownerId, long conversationId) {
        return read(ownerId, "s.conversation_id = ? ORDER BY s.version_no DESC LIMIT 1", conversationId);
    }

    private Optional<Snapshot> latestLocked(long ownerId, long conversationId) {
        return read(ownerId, "s.conversation_id = ? ORDER BY s.version_no DESC LIMIT 1 FOR UPDATE", conversationId);
    }

    private Optional<Snapshot> byId(long ownerId, long id) {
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

    private Snapshot insert(long conversationId, int version, Payload payload) {
        long id = conversations.nextId("intent");
        db.update("""
            INSERT INTO intent_snapshot(id, conversation_id, version_no, payload_json, schema_version)
            VALUES (?, ?, ?, CAST(? AS JSON), 1)
            """, id, conversationId, version, json.writeValueAsString(payload));
        return new Snapshot(Long.toString(id), Long.toString(conversationId), version,
            payload.status(), payload.sourceMessageId(), payload.timeZone(), payload.details());
    }

    private void lock(long ownerId, long conversationId) {
        if (!conversations.lockConversation(ownerId, conversationId)) { throw missing(); }
    }

    private static ResponseStatusException missing() { return new ResponseStatusException(HttpStatus.NOT_FOUND); }
    private static ResponseStatusException conflict() { return new ResponseStatusException(HttpStatus.CONFLICT); }

    enum Status { DRAFT, CONFIRMED }
    record Source(String id, String content) {}
    private record Payload(Status status, String sourceMessageId, String timeZone, IntentDetails details) {}
    record Snapshot(String id, String conversationId, int version, Status status, String sourceMessageId,
                    String timeZone, IntentDetails details) {}
}
