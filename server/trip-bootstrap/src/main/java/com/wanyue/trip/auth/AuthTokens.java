package com.wanyue.trip.auth;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.time.Instant;
import java.util.Base64;
import java.util.List;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.oauth2.core.DelegatingOAuth2TokenValidator;
import org.springframework.security.oauth2.core.OAuth2Error;
import org.springframework.security.oauth2.core.OAuth2TokenValidatorResult;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.JwtDecoder;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.security.oauth2.jwt.JwtValidators;
import org.springframework.security.oauth2.jwt.JwsHeader;
import org.springframework.security.oauth2.jwt.NimbusJwtDecoder;
import org.springframework.security.oauth2.jwt.NimbusJwtEncoder;
import com.nimbusds.jose.jwk.source.ImmutableSecret;

@Configuration(proxyBeanMethods = false)
@Profile("auth & !poc")
@EnableScheduling
class AuthTokens {
    private static final SecureRandom RANDOM = new SecureRandom();
    private static final String ISSUER = "trip-auth";
    private static final String AUDIENCE = "trip-ios";
    private final SecretKeySpec key;

    AuthTokens(@Value("${TRIP_AUTH_JWT_KEY:}") String encodedKey) {
        byte[] secret;
        try {
            secret = Base64.getDecoder().decode(encodedKey);
        } catch (IllegalArgumentException invalidKey) {
            throw new IllegalStateException("TRIP_AUTH_JWT_KEY must be base64");
        }
        if (secret.length < 32) {
            throw new IllegalStateException("TRIP_AUTH_JWT_KEY must contain at least 32 random bytes");
        }
        this.key = new SecretKeySpec(secret, "HmacSHA256");
    }

    @Bean
    PasswordEncoder tripPasswordEncoder() {
        return new BCryptPasswordEncoder();
    }

    @Bean
    JwtEncoder tripJwtEncoder() {
        return new NimbusJwtEncoder(new ImmutableSecret<>(key));
    }

    @Bean
    JwtDecoder tripJwtDecoder(AuthRepository repository) {
        var decoder = NimbusJwtDecoder.withSecretKey(key).macAlgorithm(MacAlgorithm.HS256).build();
        decoder.setJwtValidator(new DelegatingOAuth2TokenValidator<>(
            JwtValidators.createDefaultWithIssuer(ISSUER),
            jwt -> {
                if (jwt.getExpiresAt() != null && jwt.getAudience() != null && jwt.getAudience().contains(AUDIENCE)) {
                    try {
                        long userId = Long.parseLong(jwt.getSubject());
                        long familyId = Long.parseLong(jwt.getClaimAsString("fid"));
                        if (repository.isActiveFamily(userId, familyId, Instant.now())) {
                            return OAuth2TokenValidatorResult.success();
                        }
                    } catch (NumberFormatException invalidClaims) {
                        // Invalid identifiers are rejected by the resource server.
                    }
                }
                return OAuth2TokenValidatorResult.failure(new OAuth2Error("invalid_token"));
            }
        ));
        return decoder;
    }

    static String accessToken(JwtEncoder encoder, long userId, long familyId, Instant now) {
        var claims = JwtClaimsSet.builder()
            .issuer(ISSUER)
            .audience(List.of(AUDIENCE))
            .subject(Long.toString(userId))
            .claim("fid", Long.toString(familyId))
            .issuedAt(now)
            .expiresAt(now.plusSeconds(900))
            .build();
        return encoder.encode(JwtEncoderParameters.from(JwsHeader.with(MacAlgorithm.HS256).build(), claims))
            .getTokenValue();
    }

    static String refreshToken() {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
    }

    static byte[] hash(String value) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.UTF_8));
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException("SHA-256 is unavailable", impossible);
        }
    }
}
