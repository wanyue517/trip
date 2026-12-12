package com.wanyue.trip.auth;

import java.time.Instant;
import java.util.concurrent.TimeUnit;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
public class AuthRateLimiter {
    private final AuthRateRepository repository;

    AuthRateLimiter(AuthRateRepository repository) {
        this.repository = repository;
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
        return repository.increment(key, minute);
    }

    @Scheduled(fixedDelay = 1, timeUnit = TimeUnit.HOURS)
    void removeExpiredWindows() {
        long previousHour = Instant.now().getEpochSecond() / 60 - 60;
        repository.removeBefore(previousHour);
    }
}
