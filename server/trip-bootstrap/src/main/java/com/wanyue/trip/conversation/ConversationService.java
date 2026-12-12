package com.wanyue.trip.conversation;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.List;
import java.util.UUID;
import java.util.function.Function;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class ConversationService {
    private final ConversationRepository repository;

    ConversationService(ConversationRepository repository) {
        this.repository = repository;
    }

    @Transactional
    public Conversation create(long ownerId, UUID requestId, String title, String firstMessage) {
        String cleanTitle = title.strip();
        String content = firstMessage == null ? "" : firstMessage.strip();
        byte[] key = ByteBuffer.allocate(16).putLong(requestId.getMostSignificantBits())
            .putLong(requestId.getLeastSignificantBits()).array();
        byte[] fingerprint = fingerprint(cleanTitle, content);
        repository.lockOwner(ownerId);
        var existing = repository.findCreation(ownerId, key);
        if (existing.isPresent()) {
            if (!MessageDigest.isEqual(existing.get().fingerprint(), fingerprint)) {
                throw new ResponseStatusException(HttpStatus.CONFLICT);
            }
            if (existing.get().archived()) {
                throw new ResponseStatusException(HttpStatus.NOT_FOUND);
            }
            return existing.get().conversation();
        }

        long id = repository.insertConversation(ownerId, cleanTitle, key, fingerprint);
        if (!content.isEmpty()) {
            repository.insertMessage(id, requestId.toString(), content);
        }
        return repository.find(ownerId, id).orElseThrow();
    }

    @Transactional
    public ConversationMessage append(long ownerId, long conversationId, UUID requestId, String input) {
        String content = input.strip();
        if (!repository.lockConversation(ownerId, conversationId)) {
            throw new ResponseStatusException(HttpStatus.NOT_FOUND);
        }
        var existing = repository.findMessage(conversationId, requestId.toString());
        if (existing.isPresent()) {
            if (!existing.get().content().equals(content)) {
                throw new ResponseStatusException(HttpStatus.CONFLICT);
            }
            return existing.get();
        }
        return repository.insertMessage(conversationId, requestId.toString(), content);
    }

    CursorPage<Conversation> list(long owner, Long cursor, int limit) {
        validate(cursor, limit);
        return page(repository.list(owner, upperId(cursor), limit + 1), limit, Conversation::id);
    }

    Conversation detail(long owner, long id) {
        return repository.find(owner, id).orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND));
    }

    CursorPage<ConversationMessage> history(long owner, long id, Long cursor, int limit) {
        validate(cursor, limit);
        detail(owner, id);
        return page(repository.messages(owner, id, upperId(cursor), limit + 1), limit, ConversationMessage::id);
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

    record CursorPage<T>(List<T> list, String nextCursor) {}

    private byte[] fingerprint(String title, String content) {
        try {
            String input = title.length() + ":" + title + content;
            return MessageDigest.getInstance("SHA-256").digest(input.getBytes(StandardCharsets.UTF_8));
        } catch (NoSuchAlgorithmException exception) {
            throw new IllegalStateException("SHA-256 is unavailable", exception);
        }
    }
}
