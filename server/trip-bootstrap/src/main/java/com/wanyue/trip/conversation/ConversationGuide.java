package com.wanyue.trip.conversation;

import com.wanyue.trip.auth.AuthRateLimiter;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.Semaphore;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class ConversationGuide {
    private final IntentSnapshots intents;
    private final IntentModel model;
    private final PlanningJobs jobs;
    private final AuthRateLimiter limiter;
    private final Semaphore modelSlots = new Semaphore(3);

    ConversationGuide(IntentSnapshots intents, IntentModel model, PlanningJobs jobs, AuthRateLimiter limiter) {
        this.intents = intents;
        this.model = model;
        this.jobs = jobs;
        this.limiter = limiter;
    }

    Turn respond(long owner, long conversation, String expectedMessage, ZoneId zone) {
        var previous = intents.current(owner, conversation);
        var sources = intents.recent(owner, conversation, 12);
        if (sources.isEmpty()) { return new Turn(State.WAITING_FOR_MESSAGE, null, null); }
        var latest = sources.get(0);
        if (expectedMessage != null && !expectedMessage.equals(latest.id())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
        var messages = sources.stream().map(IntentSnapshots.Source::content).toList();
        var previousModes = intents.guideModes(owner, previous);
        if (previousModes == null) {
            previousModes = GuideIntent.modes(messages.subList(1, messages.size()));
        }
        var modes = GuideIntent.modes(latest.content(), previousModes);
        var saved = intents.guided(owner, conversation, latest.id());
        if (saved == null) {
            var prior = previous == null ? IntentDetails.empty() : previous.details();
            var local = GuideIntent.local(latest.content(), prior);
            var details = extract(owner, messages, prior, zone, local.details());
            boolean understood = local.understood() || !details.equals(prior)
                || !modes.equals(previousModes)
                || latest.content().matches(".*(?:可以自驾|可以开车|可以坐铁路|可以坐高铁|铁路或驾车都行|重新生成|再查一下|再查一次).*");
            var question = GuideIntent.question(details, modes, understood);
            String reply = question == null ? planReply(details, modes) : question.text();
            // Confirmed here authorizes generation of reversible reference routes from sufficient inputs.
            // It does not save a formal trip or make a booking.
            saved = intents.saveGuided(owner, conversation, previous == null ? 0 : previous.version(),
                latest.id(), zone.getId(), question == null ? details.normalize(true) : details, modes, question == null, reply);
        }
        if (saved.snapshot().status() != IntentSnapshots.Status.CONFIRMED) {
            return new Turn(State.ASKING, saved.message(), saved.snapshot());
        }
        try {
            jobs.submitBaselines(owner, Long.parseLong(saved.snapshot().id()), "guide:" + latest.id(), modes);
            return new Turn(State.PLANNING, saved.message(), saved.snapshot());
        } catch (ResponseStatusException blocked) {
            if (blocked.getStatusCode().value() == 429) {
                return new Turn(State.QUEUED_LATER, saved.message(), saved.snapshot());
            }
            if (blocked.getStatusCode().value() == 422) {
                return new Turn(State.TOO_MANY_STOPS, saved.message(), saved.snapshot());
            }
            throw blocked;
        }
    }

    private IntentDetails extract(long owner, List<String> newestFirst, IntentDetails prior, ZoneId zone,
                                  IntentDetails fallback) {
        if (!model.available() || limiter.count("guide-model-owner", Long.toString(owner)) > 6
            || limiter.count("guide-model-global", "intent") > 24 || !modelSlots.tryAcquire()) { return fallback; }
        try {
            var chronological = new ArrayList<>(newestFirst.subList(0, Math.min(6, newestFirst.size())));
            Collections.reverse(chronological);
            return model.extract(chronological, prior, zone);
        } catch (ResponseStatusException unavailable) {
            return fallback;
        } finally {
            modelSlots.release();
        }
    }

    private String planReply(IntentDetails details, List<PlanningJobs.Kind> modes) {
        var dates = details.startDate() == null ? details.days() + "天" : details.startDate() + " 至 " + details.endDate();
        String transport = modes.size() == 2 ? "驾车和铁路" : modes.contains(PlanningJobs.Kind.BASELINE_RAIL) ? "铁路" : "驾车";
        String stops = details.mustVisit().isEmpty() ? "" : "，会经过" + String.join("、", details.mustVisit());
        return "我按" + details.origin() + "去" + details.destination() + "、" + dates + stops
            + "来查" + transport + "路线。需要调整的话，直接告诉我。";
    }

    enum State { WAITING_FOR_MESSAGE, ASKING, PLANNING, QUEUED_LATER, TOO_MANY_STOPS }
    record Turn(State state, ConversationMessage reply, IntentSnapshots.Snapshot intent) {}
}
