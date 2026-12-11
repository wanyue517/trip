package com.wanyue.trip.auth;

import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.Optional;
import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.PreparedStatementCreator;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.stereotype.Repository;

@Repository
@Profile("auth & !poc")
class AuthRepository {
    private final JdbcTemplate db;

    AuthRepository(JdbcTemplate db) {
        this.db = db;
    }

    Optional<User> userByName(String username) {
        return db.query("SELECT * FROM sys_user WHERE username = ?", this::user, username).stream().findFirst();
    }

    Optional<User> userById(long id) {
        return db.query("SELECT * FROM sys_user WHERE id = ?", this::user, id).stream().findFirst();
    }

    boolean consumeInvite(byte[] hash, Instant now) {
        return db.update("""
            UPDATE auth_invite SET used_count = used_count + 1
             WHERE code_hash = ? AND expires_at > ? AND revoked_at IS NULL AND used_count < max_uses
            """, hash, utc(now)) == 1;
    }

    long insertUser(String username, String passwordHash) {
        db.update("UPDATE auth_user_sequence SET last_id = last_id + 1 WHERE singleton_id = 1");
        Long id = db.queryForObject("SELECT last_id FROM auth_user_sequence WHERE singleton_id = 1", Long.class);
        db.update("INSERT INTO sys_user(id, username, password_hash, status, display_name) VALUES (?, ?, ?, 'ACTIVE', ?)",
            id, username, passwordHash, username);
        return id;
    }

    long insertFamily(long userId, byte[] hash, Instant expiry) {
        long id = insertSession(userId, 0, hash, expiry);
        db.update("UPDATE auth_session SET family_id = ? WHERE id = ?", id, id);
        return id;
    }

    long insertSession(long userId, long familyId, byte[] hash, Instant expiry) {
        return insert(connection -> {
            PreparedStatement statement = connection.prepareStatement("""
                INSERT INTO auth_session(user_id, family_id, refresh_hash, expires_at) VALUES (?, ?, ?, ?)
                """, Statement.RETURN_GENERATED_KEYS);
            statement.setLong(1, userId);
            statement.setLong(2, familyId);
            statement.setBytes(3, hash);
            statement.setObject(4, utc(expiry));
            return statement;
        });
    }

    Optional<Session> sessionByHash(byte[] hash) {
        return db.query("SELECT * FROM auth_session WHERE refresh_hash = ?", this::session, hash)
            .stream().findFirst();
    }

    Optional<Session> lockFamily(long userId, long familyId) {
        return db.query("""
            SELECT * FROM auth_session WHERE id = ? AND family_id = id AND user_id = ? FOR UPDATE
            """, this::session, familyId, userId).stream().findFirst();
    }

    void rotate(long sessionId, Instant now) {
        db.update("UPDATE auth_session SET rotated_at = ? WHERE id = ?", utc(now), sessionId);
    }

    void revokeFamily(long userId, long familyId, Instant now) {
        db.update("""
            UPDATE auth_session SET revoked_at = ?
             WHERE id = ? AND family_id = id AND user_id = ? AND revoked_at IS NULL
            """, utc(now), familyId, userId);
    }

    boolean isActiveFamily(long userId, long familyId, Instant now) {
        return Boolean.TRUE.equals(db.queryForObject("""
            SELECT EXISTS (
                SELECT 1 FROM auth_session s JOIN sys_user u ON u.id = s.user_id
                 WHERE s.id = ? AND s.family_id = s.id AND s.user_id = ? AND s.revoked_at IS NULL
                   AND s.expires_at > ? AND u.status = 'ACTIVE'
            )
            """, Boolean.class, familyId, userId, utc(now)));
    }

    private long insert(PreparedStatementCreator statement) {
        var key = new GeneratedKeyHolder();
        db.update(statement, key);
        return key.getKey().longValue();
    }

    private User user(ResultSet row, int ignored) throws SQLException {
        return new User(row.getLong("id"), row.getString("username"), row.getString("display_name"),
            row.getString("password_hash"), "ACTIVE".equals(row.getString("status")));
    }

    private Session session(ResultSet row, int ignored) throws SQLException {
        return new Session(row.getLong("id"), row.getLong("user_id"), row.getLong("family_id"),
            row.getObject("expires_at", LocalDateTime.class).toInstant(ZoneOffset.UTC),
            row.getObject("revoked_at") != null, row.getObject("rotated_at") != null);
    }

    static LocalDateTime utc(Instant instant) {
        return LocalDateTime.ofInstant(instant, ZoneOffset.UTC);
    }

    record User(long id, String username, String displayName, String passwordHash, boolean active) {}
    record Session(long id, long userId, long familyId, Instant expiry, boolean revoked, boolean rotated) {}
}
