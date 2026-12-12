package com.wanyue.trip.conversation;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Optional;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
import org.springframework.web.server.ResponseStatusException;

@Repository
@Profile("auth & !poc")
class ConversationRepository {
    private final JdbcTemplate db;

    ConversationRepository(JdbcTemplate db) {
        this.db = db;
    }

    List<Conversation> list(long ownerId, long upperId, int limit) {
        return db.query("""
            SELECT id, title, updated_at FROM ai_conversation
             WHERE owner_id = ? AND archived_at IS NULL AND id <= ?
             ORDER BY id DESC LIMIT ?
            """, (row, index) -> conversation(row), ownerId, upperId, limit);
    }

    Optional<Conversation> find(long ownerId, long conversationId) {
        return db.query("""
            SELECT id, title, updated_at FROM ai_conversation
             WHERE owner_id = ? AND id = ? AND archived_at IS NULL
            """, (row, index) -> conversation(row), ownerId, conversationId).stream().findFirst();
    }

    List<ConversationMessage> messages(long ownerId, long conversationId, long upperId, int limit) {
        return db.query("""
            SELECT m.id, m.`role`, m.content, m.created_at
              FROM ai_message m JOIN ai_conversation c ON m.conversation_id = c.id
             WHERE c.owner_id = ? AND c.id = ? AND c.archived_at IS NULL AND m.id <= ?
             ORDER BY m.id DESC LIMIT ?
            """, (row, index) -> message(row), ownerId, conversationId, upperId, limit);
    }

    void lockOwner(long ownerId) {
        boolean active = db.query("SELECT id FROM sys_user WHERE id = ? AND status = 'ACTIVE' FOR UPDATE",
            (row, index) -> row.getLong(1), ownerId).size() == 1;
        if (!active) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
        }
    }

    Optional<Creation> findCreation(long ownerId, byte[] key) {
        return db.query("""
            SELECT id, title, updated_at, archived_at, create_fingerprint FROM ai_conversation
             WHERE owner_id = ? AND client_create_key = ?
            """, (row, index) -> new Creation(conversation(row), row.getBytes("create_fingerprint"),
                row.getObject("archived_at") != null), ownerId, key).stream().findFirst();
    }

    long insertConversation(long ownerId, String title, byte[] key, byte[] fingerprint) {
        long id = nextId("conversation");
        db.update("""
            INSERT INTO ai_conversation(id, owner_id, title, client_create_key, create_fingerprint)
            VALUES (?, ?, ?, ?, ?)
            """, id, ownerId, title, key, fingerprint);
        return id;
    }

    boolean lockConversation(long ownerId, long conversationId) {
        return !db.query("""
            SELECT id FROM ai_conversation WHERE id = ? AND owner_id = ? AND archived_at IS NULL FOR UPDATE
            """, (row, index) -> row.getLong(1), conversationId, ownerId).isEmpty();
    }

    Optional<ConversationMessage> findMessage(long conversationId, String clientId) {
        return db.query("""
            SELECT id, `role`, content, created_at FROM ai_message WHERE conversation_id = ? AND client_message_id = ?
            """, (row, index) -> message(row), conversationId, clientId).stream().findFirst();
    }

    ConversationMessage insertMessage(long conversationId, String clientId, String content) {
        return insertMessage(conversationId, clientId, content, "user");
    }

    ConversationMessage insertAssistantMessage(long conversationId, String clientId, String content) {
        return insertMessage(conversationId, clientId, content, "assistant");
    }

    private ConversationMessage insertMessage(long conversationId, String clientId, String content, String role) {
        db.update("""
            INSERT INTO ai_message(id, conversation_id, `role`, content, client_message_id)
            VALUES (?, ?, ?, ?, ?)
            """, nextId("message"), conversationId, role, content, clientId);
        db.update("UPDATE ai_conversation SET updated_at = UTC_TIMESTAMP(3) WHERE id = ?", conversationId);
        return findMessage(conversationId, clientId).orElseThrow();
    }

    long nextId(String sequence) {
        db.update("UPDATE ai_id_sequence SET last_id = last_id + 1 WHERE sequence_name = ?", sequence);
        return db.queryForObject("SELECT last_id FROM ai_id_sequence WHERE sequence_name = ?", Long.class, sequence);
    }

    private Conversation conversation(ResultSet row) throws SQLException {
        return new Conversation(row.getString("id"), row.getString("title"), instant(row, "updated_at"));
    }

    private ConversationMessage message(ResultSet row) throws SQLException {
        return new ConversationMessage(row.getString("id"), row.getString("role"), row.getString("content"),
            instant(row, "created_at"));
    }

    private String instant(ResultSet row, String column) throws SQLException {
        return row.getObject(column, LocalDateTime.class).toInstant(ZoneOffset.UTC).toString();
    }

    record Creation(Conversation conversation, byte[] fingerprint, boolean archived) {}
}
