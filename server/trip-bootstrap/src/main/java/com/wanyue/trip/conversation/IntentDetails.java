package com.wanyue.trip.conversation;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.time.LocalDate;
import java.time.format.DateTimeParseException;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Locale;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;

record IntentDetails(
    @Size(max = 120) String origin,
    @Size(max = 120) String destination,
    @Size(max = 10) String startDate,
    @Size(max = 10) String endDate,
    @Min(1) @Max(365) Integer days,
    @NotNull @Size(max = 20) List<@NotBlank @Size(max = 120) String> mustVisit,
    @NotNull @Size(max = 20) List<@NotBlank @Size(max = 120) String> excluded
) {
    static IntentDetails empty() {
        return new IntentDetails(null, null, null, null, null, List.of(), List.of());
    }

    IntentDetails normalize(boolean confirm) {
        String from = clean(origin);
        String to = clean(destination);
        String start = clean(startDate);
        String end = clean(endDate);
        LocalDate departure = date(start);
        LocalDate arrival = date(end);
        List<String> blocked = excluded.stream().map(String::strip).distinct().toList();
        List<String> folded = blocked.stream().map(value -> value.toLowerCase(Locale.ROOT)).toList();
        List<String> required = mustVisit.stream().map(String::strip).distinct().toList();
        if (confirm && required.stream().anyMatch(value -> folded.contains(value.toLowerCase(Locale.ROOT)))) {
            throw invalid();
        }
        required = required.stream().filter(value -> !folded.contains(value.toLowerCase(Locale.ROOT))).toList();
        if (to != null && folded.contains(to.toLowerCase(Locale.ROOT))) {
            if (confirm) { throw invalid(); }
            to = null;
        }
        if (departure != null && arrival != null &&
            (arrival.isBefore(departure) || (days != null && ChronoUnit.DAYS.between(departure, arrival) + 1 != days))) {
            throw invalid();
        }
        if (confirm && (from == null || to == null || ((departure == null) != (arrival == null))
            || (departure == null && days == null))) {
            throw invalid();
        }
        return new IntentDetails(from, to, start, end, days, required, blocked);
    }

    private static String clean(String value) {
        return value == null || value.isBlank() ? null : value.strip();
    }

    private static LocalDate date(String value) {
        if (value == null) { return null; }
        try {
            LocalDate date = LocalDate.parse(value);
            if (date.getYear() < 1) { throw invalid(); }
            return date;
        } catch (DateTimeParseException exception) {
            throw invalid();
        }
    }

    private static ResponseStatusException invalid() {
        return new ResponseStatusException(HttpStatus.BAD_REQUEST);
    }
}
