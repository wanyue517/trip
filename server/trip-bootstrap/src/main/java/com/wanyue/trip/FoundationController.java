package com.wanyue.trip;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.context.annotation.Profile;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@Profile("!poc")
class FoundationController {
    private final FoundationService service;

    FoundationController(FoundationService service) {
        this.service = service;
    }

    @GetMapping("/api/v1/status")
    R<FoundationService.Status> status(HttpServletRequest request) {
        return R.success(RequestIdFilter.requestId(request), service.status());
    }
}
