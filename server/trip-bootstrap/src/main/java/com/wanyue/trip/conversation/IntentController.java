package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.time.DateTimeException;
import java.time.ZoneId;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@Profile("auth & !poc")
class IntentController {
    private final IntentService service;

    IntentController(IntentService service) {
        this.service = service;
    }

    @GetMapping("/api/v1/ai/conversations/{id}/intent")
    R<CurrentIntent> current(@AuthenticationPrincipal Jwt principal, @PathVariable long id, HttpServletResponse response) {
        return ok(response, new CurrentIntent(service.current(Long.parseLong(principal.getSubject()), id)));
    }

    @PostMapping("/api/v1/ai/intents/parse")
    R<IntentSnapshots.Snapshot> parse(@AuthenticationPrincipal Jwt principal,
                                      @Valid @RequestBody Parse body, HttpServletResponse response) {
        long owner = Long.parseLong(principal.getSubject());
        long conversationId = id(body.conversationId());
        ZoneId zone = zone(body.timeZone());
        return ok(response, service.prepare(owner, conversationId, body.messageId(), body.baseIntentVersion(),
            zone, body.mode() == Mode.MODEL));
    }

    @PatchMapping("/api/v1/ai/intents/{id}")
    R<IntentSnapshots.Snapshot> confirm(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                                        @Valid @RequestBody IntentDetails body, HttpServletResponse response) {
        return ok(response, service.confirm(Long.parseLong(principal.getSubject()), id, body));
    }

    private long id(String value) {
        try {
            return Long.parseLong(value);
        } catch (NumberFormatException invalidId) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
    }

    private ZoneId zone(String value) {
        try {
            return ZoneId.of(value);
        } catch (DateTimeException invalidZone) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
    }

    private <T> R<T> ok(HttpServletResponse response, T data) {
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), data);
    }

    enum Mode { MODEL, MANUAL }
    record Parse(@NotBlank @Pattern(regexp = "[1-9][0-9]{0,18}") String conversationId,
                 @Pattern(regexp = "[1-9][0-9]{0,18}") String messageId, @Min(0) Integer baseIntentVersion,
                 @NotBlank @Size(max = 64) String timeZone, @NotNull Mode mode) {}
    record CurrentIntent(IntentSnapshots.Snapshot intent) {}
}
