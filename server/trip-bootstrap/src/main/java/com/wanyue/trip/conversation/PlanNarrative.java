package com.wanyue.trip.conversation;

import com.wanyue.trip.HttpModelGateway;
import com.wanyue.trip.auth.AuthRateLimiter;
import java.io.IOException;
import java.time.Duration;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.concurrent.Semaphore;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Profile;
import org.springframework.core.io.ClassPathResource;
import org.springframework.stereotype.Component;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ObjectNode;

@Component
@Profile("auth & !poc")
class PlanNarrative {
    private static final String INSTRUCTIONS = """
        For each supplied route option return exactly one note with its optionId and a focus from allowedFocus.
        Pick UNVERIFIED for missing travel or costs when relevant. Prefer the best supported fact for each option.
        Do not add text, facts, prices, coordinates or route changes. Keep IDs exactly as supplied.
        """;
    private final JsonMapper json;
    private final HttpModelGateway gateway;
    private final AuthRateLimiter rate;
    private final ObjectNode schema;
    private final Semaphore slots = new Semaphore(2);

    PlanNarrative(JsonMapper json, AuthRateLimiter rate,
                  @Value("${TRIP_MODEL_ENDPOINT:}") String endpoint,
                  @Value("${TRIP_MODEL_NAME:}") String model,
                  @Value("${TRIP_MODEL_KEY:}") String key) throws IOException {
        this.json = json;
        this.rate = rate;
        gateway = HttpModelGateway.configured(endpoint, model, key, Duration.ofSeconds(4));
        try (var input = new ClassPathResource("contracts/route-explanation.schema.json").getInputStream()) {
            schema = (ObjectNode) json.readTree(input);
            schema.remove("$schema");
        }
    }

    Result explain(String owner, List<PlanComparison.Option> options) {
        if (gateway == null || options.isEmpty()) { return Result.of(Status.UNAVAILABLE); }
        if (rate.count("route-explain-owner", owner) > 3 || rate.count("route-explain-global", "model") > 12 || !slots.tryAcquire()) {
            return Result.of(Status.BUSY);
        }
        try {
            var facts = facts(options);
            String input = json.writeValueAsString(facts);
            return request(facts, repair -> gateway.complete(INSTRUCTIONS + (repair
                ? "\nThe previous output was invalid. Return all supplied IDs exactly once with an allowed focus for each." : ""),
                input, "route_explanation", schema));
        } finally {
            slots.release();
        }
    }

    static Result request(List<Fact> facts, ModelCall call) {
        for (int attempt = 0; attempt < 2; attempt++) {
            try {
                var notes = validated(call.complete(attempt > 0), facts);
                if (!notes.isEmpty()) { return new Result(Status.AVAILABLE, notes); }
            } catch (HttpModelGateway.ModelFailure failure) {
                if (failure.reason() != HttpModelGateway.Reason.INVALID_OUTPUT) { return Result.of(Status.UNAVAILABLE); }
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                return Result.of(Status.UNAVAILABLE);
            }
        }
        return Result.of(Status.INVALID_OUTPUT);
    }

    private static List<Note> validated(JsonNode output, List<Fact> facts) {
        if (output == null || !output.isObject() || output.size() != 1) { return List.of(); }
        var notes = output.path("notes");
        if (!notes.isArray() || notes.size() != facts.size() || notes.isEmpty() || notes.size() > 3) { return List.of(); }
        var allowed = new HashMap<String, List<Focus>>();
        for (var fact : facts) { allowed.put(fact.optionId(), fact.allowedFocus()); }
        var seen = new HashSet<String>();
        var result = new ArrayList<Note>();
        for (var note : notes) {
            if (!note.isObject() || note.size() != 2 || !note.path("optionId").isString() || !note.path("focus").isString()) {
                return List.of();
            }
            String id = note.path("optionId").asString();
            if (!allowed.containsKey(id) || !seen.add(id)) { return List.of(); }
            var focus = allowed.get(id).stream().filter(value -> value.name().equals(note.path("focus").asString())).findFirst();
            if (focus.isEmpty()) { return List.of(); }
            result.add(new Note(id, focus.get()));
        }
        return List.copyOf(result);
    }

    private static List<Fact> facts(List<PlanComparison.Option> options) {
        var facts = new ArrayList<Fact>();
        for (int index = 0; index < options.size(); index++) {
            var option = options.get(index);
            var budget = option.transportBudget();
            var verifiedBudget = budget != null && !budget.estimated() && budget.missing().isEmpty() ? budget.total() : null;
            var allowed = new ArrayList<Focus>();
            if (option.inTransitSeconds() != null) { allowed.add(Focus.TRAVEL_TIME); }
            if (verifiedBudget != null) { allowed.add(Focus.TRANSPORT_BUDGET); }
            if (option.inTransitSeconds() == null || verifiedBudget == null) { allowed.add(Focus.UNVERIFIED); }
            facts.add(new Fact("O" + (index + 1), option.strategy(), option.mode(), option.inTransitSeconds(),
                option.unknownLegs(), verifiedBudget, List.copyOf(allowed)));
        }
        return List.copyOf(facts);
    }

    @FunctionalInterface
    interface ModelCall { JsonNode complete(boolean repair) throws InterruptedException; }
    enum Focus { TRAVEL_TIME, TRANSPORT_BUDGET, UNVERIFIED }
    enum Status { NOT_REQUESTED, AVAILABLE, UNAVAILABLE, INVALID_OUTPUT, BUSY }
    record Fact(String optionId, PlanComparison.Strategy strategy, AmapReferences.Mode mode, Long inTransitSeconds,
                int unknownLegs, RouteBudget.Range verifiedBudgetCny, List<Focus> allowedFocus) {}
    record Note(String optionId, Focus focus) {}
    record Result(Status status, List<Note> notes) {
        static Result of(Status status) { return new Result(status, List.of()); }
        static Result notRequested() { return of(Status.NOT_REQUESTED); }
    }
}
