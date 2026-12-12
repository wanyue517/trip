package com.wanyue.trip.conversation;

import java.time.ZoneId;
import java.util.ArrayList;
import java.util.Collections;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class IntentService {
    private final IntentSnapshots snapshots;
    private final IntentModel model;

    IntentService(IntentSnapshots snapshots, IntentModel model) {
        this.snapshots = snapshots;
        this.model = model;
    }

    IntentSnapshots.Snapshot current(long owner, long conversationId) {
        return snapshots.current(owner, conversationId);
    }

    IntentSnapshots.Snapshot prepare(long owner, long conversationId, String messageId, Integer baseIntentVersion,
                                     ZoneId zone, boolean useModel) {
        var current = snapshots.current(owner, conversationId);
        int version = current == null ? 0 : current.version();
        if (baseIntentVersion != null && baseIntentVersion != version) {
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
        var recent = snapshots.recent(owner, conversationId, useModel ? 4 : 1);
        String latestMessage = recent.isEmpty() ? null : recent.get(0).id();
        if (messageId != null && !messageId.equals(latestMessage)) {
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
        IntentDetails proposed;
        if (useModel) {
            if (recent.isEmpty()) { throw new ResponseStatusException(HttpStatus.BAD_REQUEST); }
            var history = new ArrayList<>(recent.stream().map(IntentSnapshots.Source::content).toList());
            Collections.reverse(history);
            proposed = model.extract(history, snapshots.priorConfirmed(owner, conversationId), zone);
        } else {
            proposed = current == null ? IntentDetails.empty() : current.details();
        }
        return snapshots.saveDraft(owner, conversationId, version, latestMessage, zone.getId(), proposed);
    }

    IntentSnapshots.Snapshot confirm(long owner, long snapshotId, IntentDetails details) {
        return snapshots.confirm(owner, snapshotId, details.normalize(true));
    }
}
