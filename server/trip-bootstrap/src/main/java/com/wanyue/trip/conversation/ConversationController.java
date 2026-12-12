package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.List;
import java.util.UUID;
import java.util.function.Function;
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
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/api/v1/ai/conversations")
@Profile("auth & !poc")
class ConversationController {
    private final ConversationRepository repository;
    private final ConversationWriter writer;

    ConversationController(ConversationRepository repository, ConversationWriter writer) {
        this.repository = repository;
        this.writer = writer;
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    R<ConversationRepository.Conversation> create(
        @AuthenticationPrincipal Jwt principal, @RequestHeader("Idempotency-Key") UUID requestId,
        @Valid @RequestBody Create body, HttpServletResponse response
    ) {
        return ok(response, writer.create(owner(principal), requestId, body.title(), body.firstMessage()));
    }

    @GetMapping
    R<CursorPage<ConversationRepository.Conversation>> list(
        @AuthenticationPrincipal Jwt principal, @RequestParam(required = false) Long cursor,
        @RequestParam(defaultValue = "20") int limit, HttpServletResponse response
    ) {
        validate(cursor, limit);
        var rows = repository.list(owner(principal), upperId(cursor), limit + 1);
        return ok(response, page(rows, limit, ConversationRepository.Conversation::id));
    }

    @GetMapping("/{id}")
    R<ConversationRepository.Conversation> detail(@AuthenticationPrincipal Jwt principal, @PathVariable long id,
                                                  HttpServletResponse response) {
        return ok(response, requireConversation(owner(principal), id));
    }

    @GetMapping("/{id}/messages")
    R<CursorPage<ConversationRepository.Message>> history(
        @AuthenticationPrincipal Jwt principal, @PathVariable long id, @RequestParam(required = false) Long cursor,
        @RequestParam(defaultValue = "20") int limit, HttpServletResponse response
    ) {
        validate(cursor, limit);
        long ownerId = owner(principal);
        requireConversation(ownerId, id);
        var rows = repository.messages(ownerId, id, upperId(cursor), limit + 1);
        return ok(response, page(rows, limit, ConversationRepository.Message::id));
    }

    @PostMapping("/{id}/messages")
    @ResponseStatus(HttpStatus.CREATED)
    R<ConversationRepository.Message> append(
        @AuthenticationPrincipal Jwt principal, @PathVariable long id,
        @Valid @RequestBody Send body, HttpServletResponse response
    ) {
        return ok(response, writer.append(owner(principal), id, body.clientMessageId(), body.content()));
    }

    private ConversationRepository.Conversation requireConversation(long ownerId, long id) {
        return repository.find(ownerId, id).orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND));
    }

    private long owner(Jwt principal) {
        return Long.parseLong(principal.getSubject());
    }

    private void validate(Long cursor, int limit) {
        if (limit < 1 || limit > 50 || (cursor != null && cursor < 1)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
    }

    private long upperId(Long cursor) {
        return cursor == null ? Long.MAX_VALUE : cursor;
    }

    private <T> CursorPage<T> page(List<T> rows, int limit, Function<T, String> id) {
        if (rows.size() <= limit) {
            return new CursorPage<>(rows, null);
        }
        return new CursorPage<>(List.copyOf(rows.subList(0, limit)), id.apply(rows.get(limit)));
    }

    private <T> R<T> ok(HttpServletResponse response, T data) {
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), data);
    }

    record CursorPage<T>(List<T> list, String nextCursor) {}
    record Create(@NotBlank @Size(max = 120) String title, @Size(max = 4000) String firstMessage) {}
    record Send(@NotNull UUID clientMessageId, @NotBlank @Size(max = 4000) String content) {}
}
