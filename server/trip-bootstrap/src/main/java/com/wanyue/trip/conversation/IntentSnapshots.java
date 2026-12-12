package com.wanyue.trip.conversation;

import java.util.List;
import java.util.Objects;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class IntentSnapshots {
    private final IntentRepository repository;
    private final ConversationRepository conversations;

    IntentSnapshots(IntentRepository repository, ConversationRepository conversations) {
        this.repository = repository;
        this.conversations = conversations;
    }

    Snapshot current(long ownerId, long conversationId) {
        if (conversations.find(ownerId, conversationId).isEmpty()) { throw missing(); }
        return repository.latest(ownerId, conversationId).orElse(null);
    }

    IntentDetails priorConfirmed(long ownerId, long conversationId) {
        return repository.priorConfirmed(ownerId, conversationId).map(Snapshot::details).orElse(null);
    }

    IntentDetails requireCurrentConfirmed(long ownerId, long snapshotId) {
        Snapshot saved = repository.byId(ownerId, snapshotId).orElseThrow(IntentSnapshots::missing);
        long conversationId = Long.parseLong(saved.conversationId());
        lock(ownerId, conversationId);
        Snapshot latest = repository.latestLocked(ownerId, conversationId).orElseThrow(IntentSnapshots::missing);
        if (!latest.id().equals(saved.id()) || latest.status() != Status.CONFIRMED) { throw conflict(); }
        verifyMessage(conversationId, latest.sourceMessageId());
        return latest.details();
    }

    IntentDetails confirmedDetails(long ownerId, long snapshotId) {
        Snapshot saved = repository.byId(ownerId, snapshotId).orElseThrow(IntentSnapshots::missing);
        if (saved.status() != Status.CONFIRMED) { throw conflict(); }
        return saved.details();
    }

    List<Source> recent(long ownerId, long conversationId, int limit) {
        return repository.recent(ownerId, conversationId, limit);
    }

    @Transactional
    public Snapshot saveDraft(long ownerId, long conversationId, int baseVersion, String messageId,
                              String timeZone, IntentDetails details) {
        lock(ownerId, conversationId);
        var current = repository.latest(ownerId, conversationId);
        if (current.map(Snapshot::version).orElse(0) != baseVersion) { throw conflict(); }
        verifyMessage(conversationId, messageId);
        return repository.insert(conversationId, baseVersion + 1, Status.DRAFT, messageId, timeZone, details);
    }

    @Transactional
    public Snapshot confirm(long ownerId, long snapshotId, IntentDetails details) {
        Snapshot base = repository.byId(ownerId, snapshotId).orElseThrow(IntentSnapshots::missing);
        long conversationId = Long.parseLong(base.conversationId());
        lock(ownerId, conversationId);
        Snapshot latest = repository.latestLocked(ownerId, conversationId).orElseThrow(IntentSnapshots::missing);
        verifyMessage(conversationId, base.sourceMessageId());
        if (latest.status() == Status.CONFIRMED && latest.details().equals(details)
            && (latest.id().equals(base.id()) || latest.version() == base.version() + 1)) {
            return latest;
        }
        if (!latest.id().equals(base.id())) { throw conflict(); }
        return repository.insert(conversationId, base.version() + 1, Status.CONFIRMED,
            base.sourceMessageId(), base.timeZone(), details);
    }

    GuidedTurn guided(long ownerId, long conversationId, String sourceMessageId) {
        var current = repository.latest(ownerId, conversationId).orElse(null);
        if (current == null || !Objects.equals(current.sourceMessageId(), sourceMessageId)) { return null; }
        return conversations.findMessage(conversationId, guideKey(sourceMessageId))
            .filter(message -> message.role().equals("assistant"))
            .map(message -> new GuidedTurn(current, message)).orElse(null);
    }

    List<PlanningJobs.Kind> guideModes(long ownerId, Snapshot snapshot) {
        return snapshot == null ? null : repository.guideModes(ownerId, Long.parseLong(snapshot.id()));
    }

    @Transactional
    public GuidedTurn saveGuided(long ownerId, long conversationId, int baseVersion, String sourceMessageId,
                                 String timeZone, IntentDetails details, List<PlanningJobs.Kind> modes,
                                 boolean ready, String reply) {
        lock(ownerId, conversationId);
        verifyMessage(conversationId, sourceMessageId);
        var existing = guided(ownerId, conversationId, sourceMessageId);
        if (existing != null) { return existing; }
        var current = repository.latestLocked(ownerId, conversationId).orElse(null);
        int version = current == null ? 0 : current.version();
        if (version != baseVersion) { throw conflict(); }
        var snapshot = repository.insert(conversationId, version + 1, ready ? Status.CONFIRMED : Status.DRAFT,
            sourceMessageId, timeZone, details, modes);
        var message = conversations.insertAssistantMessage(conversationId, guideKey(sourceMessageId), reply);
        return new GuidedTurn(snapshot, message);
    }

    private static String guideKey(String sourceMessageId) { return "assistant:guide:" + sourceMessageId; }

    private void verifyMessage(long conversationId, String expected) {
        if (!Objects.equals(repository.latestMessageLocked(conversationId), expected)) { throw conflict(); }
    }

    private void lock(long ownerId, long conversationId) {
        if (!conversations.lockConversation(ownerId, conversationId)) { throw missing(); }
    }

    private static ResponseStatusException missing() { return new ResponseStatusException(HttpStatus.NOT_FOUND); }
    private static ResponseStatusException conflict() { return new ResponseStatusException(HttpStatus.CONFLICT); }

    enum Status { DRAFT, CONFIRMED }
    record Source(String id, String content) {}
    record GuidedTurn(Snapshot snapshot, ConversationMessage message) {}
    record Snapshot(String id, String conversationId, int version, Status status, String sourceMessageId,
                    String timeZone, IntentDetails details) {}
}
