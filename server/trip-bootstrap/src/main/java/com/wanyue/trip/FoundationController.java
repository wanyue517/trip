package com.wanyue.trip;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletRequest;
import org.flywaydb.core.Flyway;
import org.springframework.context.annotation.Profile;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@Profile("!poc")
class FoundationController {
    private final Flyway flyway;

    FoundationController(Flyway flyway) {
        this.flyway = flyway;
    }

    @GetMapping("/api/v1/status")
    R<FoundationStatus> status(HttpServletRequest request) {
        String version = flyway.info().current().getVersion().getVersion();
        return R.success(RequestIdFilter.requestId(request), new FoundationStatus("UP", version));
    }

    record FoundationStatus(String database, String schemaVersion) {}
}
