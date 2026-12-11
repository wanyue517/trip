package com.wanyue.trip;

import java.io.IOException;
import java.util.List;
import java.util.UUID;
import org.springframework.context.annotation.Profile;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

@RestController
@Profile("poc")
@RequestMapping("/api/v1/poc")
class PocController {
    private static final List<Progress> EVENTS = List.of(
        new Progress(1, "queued", "已收到旅行需求"),
        new Progress(2, "progress", "正在核实交通"),
        new Progress(3, "completed", "验证完成")
    );
    private final ProbeService probes;

    PocController(ProbeService probes) {
        this.probes = probes;
    }

    @GetMapping("/status")
    ResponseEntity<Envelope> status() {
        probes.verifyDatabase();
        String requestId = UUID.randomUUID().toString();
        return ResponseEntity.ok().header("X-Request-Id", requestId)
            .body(new Envelope(0, "ok", requestId, new Status("UP")));
    }

    @GetMapping(value = "/events", produces = MediaType.TEXT_EVENT_STREAM_VALUE)
    SseEmitter events(@RequestHeader(name = "Last-Event-ID", defaultValue = "0") int cursor) {
        SseEmitter emitter = new SseEmitter(5_000L);
        try {
            for (Progress event : EVENTS) {
                if (event.seq() > cursor) {
                    emitter.send(SseEmitter.event().id(Integer.toString(event.seq())).name(event.type())
                        .data(event, MediaType.APPLICATION_JSON));
                }
            }
            emitter.complete();
        } catch (IOException exception) {
            emitter.completeWithError(exception);
        }
        return emitter;
    }

    @GetMapping("/protected")
    Status protectedProbe() {
        return new Status("UP");
    }

    record Envelope(int code, String message, String requestId, Status data) {}
    record Status(String database) {}
    record Progress(int seq, String type, String message) {}
}
