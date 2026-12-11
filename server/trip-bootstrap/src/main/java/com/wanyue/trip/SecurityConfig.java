package com.wanyue.trip;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.web.SecurityFilterChain;

@Configuration
class SecurityConfig {
    @Bean
    SecurityFilterChain securityFilterChain(HttpSecurity http, Environment environment) throws Exception {
        boolean poc = environment.acceptsProfiles(Profiles.of("poc"));
        return http
            .authorizeHttpRequests(auth -> {
                auth.requestMatchers("/actuator/health", "/actuator/health/readiness", "/actuator/health/liveness").permitAll();
                if (poc) {
                    auth.requestMatchers("/api/v1/poc/status", "/api/v1/poc/events", "/v3/api-docs").permitAll();
                }
                auth.anyRequest().authenticated();
            })
            .exceptionHandling(errors -> errors.authenticationEntryPoint(
                (request, response, exception) -> response.setStatus(401)))
            .build();
    }
}
