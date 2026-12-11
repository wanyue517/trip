package com.wanyue.trip;

import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import java.util.Map;

import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

class HttpModelGatewayTest {
    private final JsonMapper json = JsonMapper.builder().build();
    private HttpServer stub;

    @BeforeEach
    void startStub() throws IOException {
        stub = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        stub.start();
    }

    @AfterEach
    void stopStub() {
        stub.stop(0);
    }

    @Test
    void readsStructuredChineseResponse() throws InterruptedException {
        respond(200, modelResponse("{\"destination\":\"成都\",\"days\":5}"), 0);
        assertEquals(new HttpModelGateway.Intent("成都", 5), generate(Duration.ofSeconds(3)));
    }

    @Test
    void rejectsUnexpectedOrInvalidContent() {
        respond(200, modelResponse("{\"destination\":\"成都\",\"days\":0,\"extra\":true}"), 0);
        assertEquals(HttpModelGateway.Reason.INVALID_OUTPUT,
            assertThrows(HttpModelGateway.ModelFailure.class, () -> generate(Duration.ofSeconds(3))).reason());
    }

    @Test
    void exposesRateLimit() {
        respond(429, "{}", 0);
        assertEquals(HttpModelGateway.Reason.RATE_LIMITED,
            assertThrows(HttpModelGateway.ModelFailure.class, () -> generate(Duration.ofSeconds(3))).reason());
    }

    @Test
    void boundsWaitTime() {
        respond(200, "{}", 500);
        assertEquals(HttpModelGateway.Reason.TIMEOUT,
            assertThrows(HttpModelGateway.ModelFailure.class, () -> generate(Duration.ofMillis(100))).reason());
    }

    private HttpModelGateway.Intent generate(Duration timeout) throws InterruptedException {
        URI endpoint = URI.create("http://127.0.0.1:" + stub.getAddress().getPort() + "/model");
        var schema = json.readTree("{\"type\":\"object\"}");
        return new HttpModelGateway(endpoint, "test-model", "test-key", timeout).generate("去成都玩五天", schema);
    }

    private String modelResponse(String content) {
        return json.writeValueAsString(Map.of("choices", List.of(Map.of("message", Map.of("content", content)))));
    }

    private void respond(int status, String body, int delayMs) {
        stub.createContext("/model", exchange -> {
            try (exchange) {
                exchange.getRequestBody().readAllBytes();
                if (delayMs > 0) {
                    try {
                        Thread.sleep(delayMs);
                    } catch (InterruptedException exception) {
                        Thread.currentThread().interrupt();
                        return;
                    }
                }
                byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json; charset=UTF-8");
                exchange.sendResponseHeaders(status, bytes.length);
                exchange.getResponseBody().write(bytes);
            }
        });
    }
}
