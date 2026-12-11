package com.wanyue.trip.auth;

import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.Locale;
import java.util.Optional;
import java.util.regex.Pattern;
import org.springframework.context.annotation.Profile;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class AuthService {
    private static final Pattern USERNAME = Pattern.compile("[a-z0-9][a-z0-9_.-]{2,39}");
    private static final Pattern REFRESH = Pattern.compile("[A-Za-z0-9_-]{43}");
    private static final Duration FAMILY_LIFETIME = Duration.ofDays(30);
    private final AuthRepository repository;
    private final PasswordEncoder passwords;
    private final JwtEncoder jwtEncoder;
    private final String dummyPasswordHash;

    AuthService(AuthRepository repository, PasswordEncoder passwords, JwtEncoder jwtEncoder) {
        this.repository = repository;
        this.passwords = passwords;
        this.jwtEncoder = jwtEncoder;
        this.dummyPasswordHash = passwords.encode(AuthTokens.refreshToken());
    }

    @Transactional
    public TokenResponse register(String username, String password, String inviteCode) {
        validateCredentials(username, password, true);
        String passwordHash = passwords.encode(password);
        Instant now = Instant.now();
        if (!repository.consumeInvite(AuthTokens.hash(inviteCode), now)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN);
        }

        try {
            long userId = repository.insertUser(username, passwordHash);
            return openSession(new ProfileView(Long.toString(userId), username, username), now);
        } catch (DuplicateKeyException existingUsername) {
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
    }

    @Transactional
    public TokenResponse login(String username, String password) {
        validateCredentials(username, password, false);
        var user = repository.userByName(username).orElse(null);
        boolean matched = passwords.matches(password, user == null ? dummyPasswordHash : user.passwordHash());
        if (user == null || !user.active() || !matched) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
        }
        return openSession(profileView(user), Instant.now());
    }

    @Transactional(isolation = Isolation.READ_COMMITTED)
    public Optional<TokenResponse> refresh(String token) {
        if (!REFRESH.matcher(token).matches()) { return Optional.empty(); }

        byte[] hash = AuthTokens.hash(token);
        var original = repository.sessionByHash(hash).orElse(null);
        if (original == null) { return Optional.empty(); }
        var family = repository.lockFamily(original.userId(), original.familyId()).orElse(null);
        Instant now = Instant.now();
        if (family == null || family.revoked() || !family.expiry().isAfter(now)) { return Optional.empty(); }

        var current = repository.sessionByHash(hash).orElseThrow();
        if (current.rotated()) {
            repository.revokeFamily(family.userId(), family.id(), now);
            return Optional.empty();
        }
        var user = repository.userById(family.userId()).orElse(null);
        if (user == null || !user.active()) { return Optional.empty(); }

        String next = AuthTokens.refreshToken();
        repository.rotate(current.id(), now);
        repository.insertSession(user.id(), family.id(), AuthTokens.hash(next), family.expiry());
        return Optional.of(tokens(profileView(user), family.id(), next, now));
    }

    public void logout(long userId, long familyId) {
        repository.revokeFamily(userId, familyId, Instant.now());
    }

    public ProfileView profile(long userId) {
        return repository.userById(userId).filter(AuthRepository.User::active).map(AuthService::profileView)
            .orElseThrow(() -> new ResponseStatusException(HttpStatus.UNAUTHORIZED));
    }

    public TravelPreferences preferences(long userId) {
        profile(userId);
        return repository.preferences(userId);
    }

    @Transactional
    public TravelPreferences updatePreferences(long userId, TravelPreferences patch) {
        profile(userId);
        repository.updatePreferences(userId, patch);
        return repository.preferences(userId);
    }

    private TokenResponse openSession(ProfileView profile, Instant now) {
        String refresh = AuthTokens.refreshToken();
        long family = repository.insertFamily(Long.parseLong(profile.id()), AuthTokens.hash(refresh),
            now.plus(FAMILY_LIFETIME));
        return tokens(profile, family, refresh, now);
    }

    private TokenResponse tokens(ProfileView user, long family, String refresh, Instant now) {
        return new TokenResponse(AuthTokens.accessToken(jwtEncoder, Long.parseLong(user.id()), family, now),
            refresh, user);
    }

    private static ProfileView profileView(AuthRepository.User user) {
        return new ProfileView(Long.toString(user.id()), user.username(), user.displayName());
    }

    static String normalizeUsername(String username) {
        return username.strip().toLowerCase(Locale.ROOT);
    }

    private static void validateCredentials(String username, String password, boolean newAccount) {
        if (!USERNAME.matcher(username).matches() || password.getBytes(StandardCharsets.UTF_8).length > 72
            || (newAccount && password.length() < 10)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
    }

    record TokenResponse(String accessToken, String refreshToken, ProfileView user) {}
    record ProfileView(String id, String username, String displayName) {}
}
