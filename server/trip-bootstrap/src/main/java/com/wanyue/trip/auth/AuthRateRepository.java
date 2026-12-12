package com.wanyue.trip.auth;

import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

@Repository
@Profile("auth & !poc")
class AuthRateRepository {
    private final JdbcTemplate db;

    AuthRateRepository(JdbcTemplate db) {
        this.db = db;
    }

    int increment(byte[] key, long minute) {
        db.update("""
            INSERT INTO auth_rate_window(subject_hash, window_start, attempts) VALUES (?, ?, 1)
            ON DUPLICATE KEY UPDATE attempts = IF(window_start = ?, attempts + 1, 1), window_start = ?
            """, key, minute, minute, minute);
        return db.queryForObject("SELECT attempts FROM auth_rate_window WHERE subject_hash = ?", Integer.class, key);
    }

    void removeBefore(long previousHour) {
        db.update("DELETE FROM auth_rate_window WHERE window_start < ?", previousHour);
    }
}
