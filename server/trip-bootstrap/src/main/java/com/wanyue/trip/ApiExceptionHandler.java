package com.wanyue.trip;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.ErrorResponse;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

@RestControllerAdvice
class ApiExceptionHandler {
    private static final Logger LOG = LoggerFactory.getLogger(ApiExceptionHandler.class);

    @ExceptionHandler(Exception.class)
    ResponseEntity<R<Void>> handle(Exception exception, HttpServletRequest request) {
        String requestId = RequestIdFilter.requestId(request);
        if (exception instanceof ErrorResponse error && error.getStatusCode().is4xxClientError()) {
            int code = error.getStatusCode().value();
            HttpStatus status = HttpStatus.resolve(code);
            String message = status == null ? "Request failed" : status.getReasonPhrase();
            return ResponseEntity.status(code).headers(error.getHeaders()).body(R.error(code, message, requestId));
        }
        LOG.error("Request {} failed", requestId, exception);
        return ResponseEntity.internalServerError().body(R.error(500, "Internal Server Error", requestId));
    }
}
