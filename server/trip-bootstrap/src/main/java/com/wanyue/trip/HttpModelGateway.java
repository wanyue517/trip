package com.wanyue.trip;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;
import java.time.Duration;
import java.util.List;
import java.util.Map;

import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

public final class HttpModelGateway {
    private final HttpClient client;
    private final JsonMapper json = JsonMapper.builder().build();
    private final URI endpoint;
    private final String model;
    private final String token;
    private final Duration timeout;

    public HttpModelGateway(URI endpoint, String model, String token, Duration timeout) {
        this.endpoint = endpoint;
        this.model = model;
        this.token = token;
        this.timeout = timeout;
        this.client = HttpClient.newBuilder().connectTimeout(timeout).build();
    }

    public static HttpModelGateway configured(String endpoint, String model, String key, Duration timeout) {
        if (endpoint.isBlank() || model.isBlank() || key.isBlank()) { return null; }
        try {
            URI uri = URI.create(endpoint.strip());
            if (!"https".equalsIgnoreCase(uri.getScheme()) || uri.getHost() == null
                || uri.getUserInfo() != null || uri.getFragment() != null) { return null; }
            return new HttpModelGateway(uri, model.strip(), key.strip(), timeout);
        } catch (IllegalArgumentException invalidEndpoint) {
            return null;
        }
    }

    Intent generate(String travelRequest, JsonNode schema) throws InterruptedException {
        JsonNode intent = complete("Extract the destination and number of days.", travelRequest, "poc_intent", schema);
        JsonNode destination = intent.path("destination");
        JsonNode days = intent.path("days");
        if (!intent.isObject() || intent.size() != 2 || !destination.isString()
            || destination.asString().isBlank() || !days.isIntegralNumber()
            || !days.canConvertToInt() || days.asInt() < 1) {
            throw new ModelFailure(Reason.INVALID_OUTPUT);
        }
        return new Intent(destination.asString(), days.asInt());
    }

    public JsonNode complete(String instructions, String input, String schemaName, JsonNode schema) throws InterruptedException {
        var body = Map.of(
            "model", model,
            "messages", List.of(
                Map.of("role", "system", "content", instructions),
                Map.of("role", "user", "content", input)
            ),
            "response_format", Map.of(
                "type", "json_schema",
                "json_schema", Map.of("name", schemaName, "strict", true, "schema", schema)
            )
        );
        var request = HttpRequest.newBuilder(endpoint)
            .timeout(timeout)
            .header("Authorization", "Bearer " + token)
            .header("Content-Type", "application/json")
            .POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body)))
            .build();

        HttpResponse<String> response;
        try {
            response = client.send(request, HttpResponse.BodyHandlers.ofString());
        } catch (HttpTimeoutException exception) {
            throw new ModelFailure(Reason.TIMEOUT);
        } catch (IOException exception) {
            throw new ModelFailure(Reason.UNAVAILABLE);
        }
        if (response.statusCode() == 429) {
            throw new ModelFailure(Reason.RATE_LIMITED);
        }
        if (response.statusCode() != 200) {
            throw new ModelFailure(Reason.UNAVAILABLE);
        }

        try {
            JsonNode content = json.readTree(response.body()).path("choices").path(0)
                .path("message").path("content");
            if (!content.isString()) {
                throw new ModelFailure(Reason.INVALID_OUTPUT);
            }
            return json.readTree(content.asString());
        } catch (JacksonException exception) {
            throw new ModelFailure(Reason.INVALID_OUTPUT);
        }
    }

    record Intent(String destination, int days) {}

    public enum Reason { INVALID_OUTPUT, RATE_LIMITED, TIMEOUT, UNAVAILABLE }

    public static final class ModelFailure extends RuntimeException {
        private final Reason reason;

        ModelFailure(Reason reason) {
            super(reason.name());
            this.reason = reason;
        }

        public Reason reason() {
            return reason;
        }
    }
}
