package com.wanyue.trip.conversation;

import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("auth & !poc")
class TripService {
    private static final int PAGE_SIZE = 20;
    private static final String DEFAULT_TRIP_ZONE = "Asia/Shanghai";
    private final TripRepository trips;
    private final ConversationRepository conversations;
    private final PlanningJobs jobs;
    private final IntentSnapshots intents;

    TripService(TripRepository trips, ConversationRepository conversations, PlanningJobs jobs, IntentSnapshots intents) {
        this.trips = trips;
        this.conversations = conversations;
        this.jobs = jobs;
        this.intents = intents;
    }

    @Transactional
    public SavedTrip save(long owner, long sourceJob) {
        conversations.lockOwner(owner);
        var existing = trips.findBySource(owner, sourceJob);
        if (existing.isPresent()) { return detail(owner, existing.get()); }

        var job = jobs.read(owner, sourceJob);
        var kind = PlanningJobs.Kind.valueOf(job.kind());
        if (kind == PlanningJobs.Kind.PREPARE ||
            (job.state() != PlanningJobs.State.SUCCEEDED && job.state() != PlanningJobs.State.PARTIAL)) {
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
        var intent = intents.confirmedDetails(owner, Long.parseLong(job.intentId())).normalize(true);
        var plans = jobs.plans(owner, sourceJob);
        var route = plans.size() == 1 ? plans.get(0).route() : null;
        if (!PlanValidation.baseline(route, intent, kind.mode()) || route.stops().stream().anyMatch(BaselineRoutes.Stop::excluded)) {
            throw new ResponseStatusException(HttpStatus.UNPROCESSABLE_CONTENT);
        }

        long trip = nextId();
        long version = nextId();
        String title = intent.destination() + "之旅";
        if (title.codePointCount(0, title.length()) > 120) { title = intent.destination(); }
        trips.insert(trip, version, owner, sourceJob, title, DEFAULT_TRIP_ZONE, new SavedTrip.Snapshot(intent, route));
        for (var stop : route.stops()) {
            trips.insertStop(nextId(), version, stop);
        }
        for (var leg : route.legs()) {
            trips.insertLeg(nextId(), version, route.mode(), leg);
        }
        return detail(owner, trip);
    }

    SavedTrip detail(long owner, long id) {
        return trips.detail(owner, id).orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND));
    }

    SavedTrip.Page list(long owner, Long before) {
        var rows = trips.list(owner, before, PAGE_SIZE + 1);
        if (rows.size() <= PAGE_SIZE) { return new SavedTrip.Page(rows, null); }
        return new SavedTrip.Page(rows.subList(0, PAGE_SIZE), rows.get(PAGE_SIZE - 1).id());
    }

    private long nextId() { return conversations.nextId("trip_entity"); }
}
