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

@RestController
@Profile("auth & !poc")
class AuthController {
    private final AuthService service;
    private final AuthAccessService access;

    AuthController(AuthService service, AuthAccessService access) {
        this.service = service;
        this.access = access;
    }

    @PostMapping("/api/v1/auth/register")
    @ResponseStatus(HttpStatus.CREATED)
    R<AuthService.TokenResponse> register(@Valid @RequestBody Registration body, HttpServletRequest request,
                                          HttpServletResponse response) {
        return ok(response, access.register(request.getRemoteAddr(), body.username(), body.password(), body.inviteCode()));
    }

    @PostMapping("/api/v1/auth/login")
    R<AuthService.TokenResponse> login(@Valid @RequestBody Login body, HttpServletRequest request,
                                       HttpServletResponse response) {
        return ok(response, access.login(request.getRemoteAddr(), body.username(), body.password()));
    }

    @PostMapping("/api/v1/auth/token/refresh")
    R<AuthService.TokenResponse> refresh(@Valid @RequestBody Refresh body, HttpServletRequest request,
                                         HttpServletResponse response) {
        return ok(response, access.refresh(request.getRemoteAddr(), body.refreshToken()));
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
