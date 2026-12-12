package com.wanyue.trip.auth;

import java.time.Instant;
import java.util.concurrent.TimeUnit;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
public class AuthRateLimiter {
    private final JdbcTemplate db;

    AuthRateLimiter(JdbcTemplate db) {
        this.db = db;
    }

    public void requireAvailable(int attempts, int limit) {
        if (attempts > limit) {
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
        }
    }

    @Transactional
    public int count(String scope, String subject) {
        byte[] key = AuthTokens.hash(scope + "\n" + subject);
        long minute = Instant.now().getEpochSecond() / 60;
        db.update("""
            INSERT INTO auth_rate_window(subject_hash, window_start, attempts) VALUES (?, ?, 1)
            ON DUPLICATE KEY UPDATE attempts = IF(window_start = ?, attempts + 1, 1), window_start = ?
            """, key, minute, minute, minute);
        return db.queryForObject("SELECT attempts FROM auth_rate_window WHERE subject_hash = ?", Integer.class, key);
    }

    @Scheduled(fixedDelay = 1, timeUnit = TimeUnit.HOURS)
    void removeExpiredWindows() {
        long previousHour = Instant.now().getEpochSecond() / 60 - 60;
        db.update("DELETE FROM auth_rate_window WHERE window_start < ?", previousHour);
    }
}
