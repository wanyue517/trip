package com.wanyue.trip.common;

public record R<T>(int code, String message, String requestId, T data) {
    public static <T> R<T> success(String requestId, T data) {
        return new R<>(0, "ok", requestId, data);
    }

    public static R<Void> error(int code, String message, String requestId) {
        return new R<>(code, message, requestId, null);
    }
}
