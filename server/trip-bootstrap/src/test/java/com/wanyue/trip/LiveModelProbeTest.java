package com.wanyue.trip;

import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import tools.jackson.databind.json.JsonMapper;

import static org.junit.jupiter.api.Assertions.assertEquals;

@EnabledIfEnvironmentVariable(named = "TRIP_RUN_LIVE_MODEL_POC", matches = "true")
class LiveModelProbeTest {
    @Test
    void extractsAChineseTravelIntentUsingThePublishedSchema() throws Exception {
        URI endpoint = URI.create(requiredSetting("TRIP_MODEL_ENDPOINT"));
        if (!"https".equalsIgnoreCase(endpoint.getScheme()) || endpoint.getHost() == null) {
            throw new IllegalArgumentException("TRIP_MODEL_ENDPOINT must use HTTPS");
        }
        var json = JsonMapper.builder().build();
        var schemaPath = Path.of("..", "..", "contracts", "schemas", "poc-intent.schema.json");
        var schema = json.readTree(Files.readString(schemaPath));
        var gateway = new HttpModelGateway(endpoint, requiredSetting("TRIP_MODEL_NAME"),
            requiredSetting("TRIP_MODEL_KEY"), Duration.ofSeconds(20));
        assertEquals(new HttpModelGateway.Intent("成都", 5), gateway.generate("去成都玩五天", schema));
    }

    private String requiredSetting(String name) {
        String value = System.getenv(name);
        if (value == null || value.isBlank()) {
            throw new IllegalArgumentException("Missing " + name);
        }
        return value;
    }
}
