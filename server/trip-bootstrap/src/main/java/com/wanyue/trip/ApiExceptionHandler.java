package com.wanyue.trip;

import com.wanyue.trip.common.R;
import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.context.request.RequestAttributes;
import org.springframework.web.context.request.WebRequest;
import org.springframework.web.servlet.mvc.method.annotation.ResponseEntityExceptionHandler;

@RestControllerAdvice
class ApiExceptionHandler extends ResponseEntityExceptionHandler {
    private static final Logger LOG = LoggerFactory.getLogger(ApiExceptionHandler.class);

    @Override
    protected ResponseEntity<Object> createResponseEntity(Object body, HttpHeaders headers,
                                                          HttpStatusCode statusCode, WebRequest request) {
        int code = statusCode.value();
        HttpStatus status = HttpStatus.resolve(code);
        String message = status == null ? "Request failed" : status.getReasonPhrase();
        String requestId = (String) request.getAttribute(RequestIdFilter.ATTRIBUTE, RequestAttributes.SCOPE_REQUEST);
        HttpHeaders responseHeaders = new HttpHeaders();
        responseHeaders.putAll(headers);
        responseHeaders.setContentType(MediaType.APPLICATION_JSON);
        return super.createResponseEntity(R.error(code, message, requestId), responseHeaders, statusCode, request);
    }

    @ExceptionHandler(Exception.class)
    ResponseEntity<R<Void>> handle(Exception exception, HttpServletRequest request) {
        String requestId = RequestIdFilter.requestId(request);
        LOG.error("Request {} failed", requestId, exception);
        return ResponseEntity.internalServerError().contentType(MediaType.APPLICATION_JSON)
            .body(R.error(500, "Internal Server Error", requestId));
    }
}
