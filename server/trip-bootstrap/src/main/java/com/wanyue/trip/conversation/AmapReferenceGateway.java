package com.wanyue.trip.conversation;

import java.io.IOException;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Map;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Component;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

@Component
@Profile("auth & !poc")
class AmapReferenceGateway implements AmapReferences.Source {
    private static final String BASE = "https://restapi.amap.com";
    private final HttpClient client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(2))
        .followRedirects(HttpClient.Redirect.NEVER).build();
    private final JsonMapper json;
    private final String key;

    AmapReferenceGateway(JsonMapper json, @Value("${AMAP_WEB_KEY:}") String key) {
        this.json = json;
        this.key = key.strip();
    }

    @Override
    public boolean configured() { return !key.isEmpty(); }

    @Override
    public JsonNode get(String path, Map<String, String> parameters) {
        if (!configured()) { throw new AmapReferences.Unavailable(); }
        String query = Stream.concat(parameters.entrySet().stream(), Stream.of(Map.entry("key", key)))
            .map(entry -> encode(entry.getKey()) + "=" + encode(entry.getValue())).collect(Collectors.joining("&"));
        HttpRequest request = HttpRequest.newBuilder(URI.create(BASE + path + "?" + query))
            .timeout(Duration.ofSeconds(2)).header("Accept", "application/json").GET().build();
        try {
            var response = client.send(request, HttpResponse.BodyHandlers.ofByteArray());
            if (response.statusCode() != 200 || response.body().length > 1_000_000) {
                throw new AmapReferences.Unavailable();
            }
            JsonNode body = json.readTree(response.body());
            if (body == null || !body.isObject() || !"1".equals(body.path("status").asString())) {
                throw new AmapReferences.Unavailable();
            }
            return body;
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new AmapReferences.Unavailable();
        } catch (IOException | JacksonException failure) {
            throw new AmapReferences.Unavailable();
        }
    }

    private String encode(String value) { return URLEncoder.encode(value, StandardCharsets.UTF_8); }
}
