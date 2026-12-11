package com.wanyue.trip;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.web.SecurityFilterChain;
import tools.jackson.databind.json.JsonMapper;

import java.io.IOException;
import java.nio.charset.StandardCharsets;

@Configuration
class SecurityConfig {
    @Bean
    SecurityFilterChain securityFilterChain(HttpSecurity http, Environment environment, JsonMapper json) throws Exception {
        boolean poc = environment.acceptsProfiles(Profiles.of("poc"));
        return http
            .authorizeHttpRequests(auth -> {
                auth.requestMatchers("/actuator/health", "/actuator/health/readiness", "/actuator/health/liveness").permitAll();
                if (poc) {
                    auth.requestMatchers("/api/v1/poc/status", "/api/v1/poc/events", "/v3/api-docs").permitAll();
                } else {
                    auth.requestMatchers("/api/v1/status").permitAll();
                }
                auth.anyRequest().authenticated();
            })
            .exceptionHandling(errors -> errors
                .authenticationEntryPoint((request, response, exception) ->
                    writeError(json, response, 401, "Unauthorized", RequestIdFilter.requestId(request)))
                .accessDeniedHandler((request, response, exception) ->
                    writeError(json, response, 403, "Forbidden", RequestIdFilter.requestId(request))))
            .build();
    }

    private static void writeError(JsonMapper json, HttpServletResponse response, int code, String message,
                                   String requestId) throws IOException {
        response.setStatus(code);
        response.setCharacterEncoding(StandardCharsets.UTF_8.name());
        response.setContentType("application/json");
        json.writeValue(response.getOutputStream(), R.error(code, message, requestId));
    }
}
