package com.wanyue.trip.conversation;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.time.DateTimeException;
import java.time.ZoneId;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@Profile("auth & !poc")
class ConversationGuideController {
    private final ConversationGuide guide;

    ConversationGuideController(ConversationGuide guide) { this.guide = guide; }

    @PostMapping("/api/v1/ai/conversations/{id}/guide")
    R<ConversationGuide.Turn> respond(@AuthenticationPrincipal Jwt principal, @PathVariable long id, @Valid @RequestBody Request request,
                                      HttpServletResponse response) {
        ZoneId zone;
        try {
            zone = ZoneId.of(request.timeZone());
        } catch (DateTimeException invalidZone) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
        var turn = guide.respond(Long.parseLong(principal.getSubject()), id, request.messageId(), zone);
        response.setHeader("Cache-Control", "no-store");
        return R.success(response.getHeader("X-Request-Id"), turn);
    }

    record Request(@Pattern(regexp = "[1-9][0-9]{0,18}") String messageId,
                   @NotBlank @Size(max = 64) String timeZone) {}
}
