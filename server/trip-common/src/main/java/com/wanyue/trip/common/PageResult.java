package com.wanyue.trip.common;

import java.util.List;

public record PageResult<T>(List<T> list, long total) {
    public PageResult {
        list = List.copyOf(list);
        if (total < list.size()) {
            throw new IllegalArgumentException("total must cover the returned items");
        }
    }
}
