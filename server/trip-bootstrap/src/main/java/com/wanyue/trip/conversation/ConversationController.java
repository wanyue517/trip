package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.UUID;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/ai/conversations")
@Profile("auth & !poc")
class ConversationController {
    private final ConversationService service;

    ConversationController(ConversationService service) {
        this.service = service;
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    R<Conversation> create(
        @AuthenticationPrincipal Jwt principal, @RequestHeader("Idempotency-Key") UUID requestId,
        @Valid @RequestBody Create body, HttpServletResponse response
    ) {
        return ok(response, service.create(owner(principal), requestId, body.title(), body.firstMessage()));
    }

    @GetMapping
    R<ConversationService.CursorPage<Conversation>> list(
        @AuthenticationPrincipal Jwt principal, @RequestParam(required = false) Long cursor,
        @RequestParam(defaultValue = "20") int limit, HttpServletResponse response
    ) {
        return ok(response, service.list(owner(principal), cursor, limit));
    }

    @GetMapping("/{id}")
    R<Conversation> detail(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                                                  HttpServletResponse response) {
        return ok(response, service.detail(owner(principal), id));
    }

    @GetMapping("/{id}/messages")
    R<ConversationService.CursorPage<ConversationMessage>> history(
        @AuthenticationPrincipal Jwt principal, @PathVariable long id, @RequestParam(required = false) Long cursor,
        @RequestParam(defaultValue = "20") int limit, HttpServletResponse response
    ) {
        return ok(response, service.history(owner(principal), id, cursor, limit));
    }

    @PostMapping("/{id}/messages")
    @ResponseStatus(HttpStatus.CREATED)
    R<ConversationMessage> append(
        @AuthenticationPrincipal Jwt principal, @PathVariable long id,
        @Valid @RequestBody Send body, HttpServletResponse response
    ) {
        return ok(response, service.append(owner(principal), id, body.clientMessageId(), body.content()));
    }

    private long owner(Jwt principal) {
        return Long.parseLong(principal.getSubject());
    }

    private <T> R<T> ok(HttpServletResponse response, T data) {
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), data);
    }

    record Create(@NotBlank @Size(max = 120) String title, @Size(max = 4000) String firstMessage) {}
    record Send(@NotNull UUID clientMessageId, @NotBlank @Size(max = 4000) String content) {}
}
