package com.wanyue.trip.auth;

import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class AuthAccessService {
    private final AuthService accounts;
    private final AuthRateLimiter limiter;

    AuthAccessService(AuthService accounts, AuthRateLimiter limiter) {
        this.accounts = accounts;
        this.limiter = limiter;
    }

    AuthService.TokenResponse register(String ip, String username, String password, String inviteCode) {
        String normalized = AuthService.normalizeUsername(username);
        limit("register", ip, normalized);
        return accounts.register(normalized, password, inviteCode.strip());
    }

    AuthService.TokenResponse login(String ip, String username, String password) {
        String normalized = AuthService.normalizeUsername(username);
        limit("login", ip, normalized);
        return accounts.login(normalized, password);
    }

    AuthService.TokenResponse refresh(String ip, String refreshToken) {
        limiter.requireAvailable(limiter.count("refresh-ip", ip), 60);
        return accounts.refresh(refreshToken).orElseThrow(() -> new ResponseStatusException(HttpStatus.UNAUTHORIZED));
    }

    private void limit(String scope, String ip, String username) {
        limiter.requireAvailable(limiter.count(scope + "-ip", ip), 30);
        limiter.requireAvailable(limiter.count(scope + "-account", username), 10);
    }
}
