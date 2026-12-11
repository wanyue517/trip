package com.wanyue.trip.auth;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.Map;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@Profile("auth & !poc")
class AuthController {
    private final AuthService service;
    private final AuthRateLimiter limiter;

    AuthController(AuthService service, AuthRateLimiter limiter) {
        this.service = service;
        this.limiter = limiter;
    }

    @PostMapping("/api/v1/auth/register")
    @ResponseStatus(HttpStatus.CREATED)
    R<AuthService.TokenResponse> register(@Valid @RequestBody Registration body, HttpServletRequest request,
                                          HttpServletResponse response) {
        String username = AuthService.normalizeUsername(body.username());
        limit("register", request, username);
        return ok(response, service.register(username, body.password(), body.inviteCode().strip()));
    }

    @PostMapping("/api/v1/auth/login")
    R<AuthService.TokenResponse> login(@Valid @RequestBody Login body, HttpServletRequest request,
                                       HttpServletResponse response) {
        String username = AuthService.normalizeUsername(body.username());
        limit("login", request, username);
        return ok(response, service.login(username, body.password()));
    }

    @PostMapping("/api/v1/auth/token/refresh")
    R<AuthService.TokenResponse> refresh(@Valid @RequestBody Refresh body, HttpServletRequest request,
                                         HttpServletResponse response) {
        limiter.requireAvailable(limiter.count("refresh-ip", request.getRemoteAddr()), 60);
        var result = service.refresh(body.refreshToken())
            .orElseThrow(() -> new ResponseStatusException(HttpStatus.UNAUTHORIZED));
        return ok(response, result);
    }

    @PostMapping("/api/v1/auth/logout")
    R<Map<String, Boolean>> logout(@AuthenticationPrincipal Jwt jwt, HttpServletResponse response) {
        service.logout(Long.parseLong(jwt.getSubject()), Long.parseLong(jwt.getClaimAsString("fid")));
        return ok(response, Map.of("revoked", true));
    }

    @GetMapping("/api/v1/users/me")
    R<AuthService.ProfileView> me(@AuthenticationPrincipal Jwt jwt, HttpServletResponse response) {
        return ok(response, service.profile(Long.parseLong(jwt.getSubject())));
    }

    @GetMapping("/api/v1/users/me/preferences")
    R<TravelPreferences> preferences(@AuthenticationPrincipal Jwt jwt, HttpServletResponse response) {
        return ok(response, service.preferences(Long.parseLong(jwt.getSubject())));
    }

    @PatchMapping("/api/v1/users/me/preferences")
    R<TravelPreferences> updatePreferences(@AuthenticationPrincipal Jwt jwt, @Valid @RequestBody TravelPreferences body,
                                          HttpServletResponse response) {
        return ok(response, service.updatePreferences(Long.parseLong(jwt.getSubject()), body));
    }

    private void limit(String scope, HttpServletRequest request, String username) {
        limiter.requireAvailable(limiter.count(scope + "-ip", request.getRemoteAddr()), 30);
        limiter.requireAvailable(limiter.count(scope + "-account", username), 10);
    }

    private <T> R<T> ok(HttpServletResponse response, T data) {
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), data);
    }

    record Registration(
        @NotBlank @Size(max = 80) String username,
        @NotNull @Size(min = 1, max = 72) String password,
        @NotBlank @Size(max = 128) String inviteCode
    ) {}

    record Login(@NotBlank @Size(max = 80) String username, @NotNull @Size(min = 1, max = 72) String password) {}
    record Refresh(@NotBlank @Size(max = 128) String refreshToken) {}
}
