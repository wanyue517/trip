package com.wanyue.trip.conversation;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;
import tools.jackson.databind.JsonNode;

@Service
@Profile("auth & !poc")
class AmapReferences {
    static final String GEOCODE = "/v3/geocode/geo";
    static final String POI = "/v5/place/text";
    static final String DRIVING = "/v5/direction/driving";
    static final String RAIL = "/v3/direction/transit/integrated";
    private static final String DOCS = "https://lbs.amap.com/api/webservice/guide/api/";

    private final Source source;

    AmapReferences(Source source) { this.source = source; }

    Report query(String origin, String destination) {
        if (!source.configured()) {
            return unavailable(origin, destination);
        }
        Resolution from = resolve(origin);
        Resolution to = resolve(destination);
        if (from.place() == null || to.place() == null) {
            return new Report(from, to, unknown(Mode.DRIVING, Reason.PLACE_UNRESOLVED, null),
                unknown(Mode.RAIL, Reason.PLACE_UNRESOLVED, null));
        }
        if (from.place().coordinate().equals(to.place().coordinate())) {
            return new Report(from, to, unknown(Mode.DRIVING, Reason.SAME_LOCATION, null),
                unknown(Mode.RAIL, Reason.SAME_LOCATION, null));
        }
        return new Report(from, to, driving(from.place(), to.place()), rail(from.place(), to.place()));
    }

    private Report unavailable(String origin, String destination) {
        return new Report(new Resolution(origin, PlaceStatus.PROVIDER_NOT_CONFIGURED, null, List.of()),
            new Resolution(destination, PlaceStatus.PROVIDER_NOT_CONFIGURED, null, List.of()),
            unknown(Mode.DRIVING, Reason.PROVIDER_NOT_CONFIGURED, null),
            unknown(Mode.RAIL, Reason.PROVIDER_NOT_CONFIGURED, null));
    }

    Resolution resolve(String input) {
        if (!source.configured()) {
            return new Resolution(input, PlaceStatus.PROVIDER_NOT_CONFIGURED, null, List.of());
        }
        Map<Coordinate, Place> candidates = new LinkedHashMap<>();
        boolean available = false;
        try {
            JsonNode rows = source.get(GEOCODE, Map.of("address", input)).path("geocodes");
            addPlaces(rows, false, input, candidates);
            available = rows.isArray();
        } catch (Unavailable ignored) {
            // POI search is a separate endpoint and may still be available.
        }
        var exactGeocodes = exactPlaces(input, candidates);
        if (exactGeocodes.size() == 1 && canResolve(input, exactGeocodes.get(0))) {
            return new Resolution(input, PlaceStatus.RESOLVED, exactGeocodes.get(0), List.of());
        }
        try {
            JsonNode rows = source.get(POI, Map.of("keywords", input, "page_size", "5")).path("pois");
            addPlaces(rows, true, input, candidates);
            available |= rows.isArray();
        } catch (Unavailable ignored) {
            // Keep any geocoding candidates and show their unresolved status.
        }
        var exact = exactPlaces(input, candidates);
        if (exact.size() == 1 && canResolve(input, exact.get(0))) {
            return new Resolution(input, PlaceStatus.RESOLVED, exact.get(0), List.of());
        }
        if (!candidates.isEmpty()) {
            return new Resolution(input, PlaceStatus.NEEDS_CONFIRMATION, null, candidates.values().stream().limit(5).toList());
        }
        return new Resolution(input, available ? PlaceStatus.NOT_FOUND : PlaceStatus.PROVIDER_UNAVAILABLE, null, List.of());
    }

    private void addPlaces(JsonNode rows, boolean poi, String input, Map<Coordinate, Place> candidates) {
        if (!rows.isArray()) { return; }
        for (JsonNode row : rows) {
            Coordinate coordinate = coordinate(text(row.path("location")));
            String label = text(row.path(poi ? "name" : "formatted_address"));
            if (coordinate == null || label == null) { continue; }
            String city = text(row.path(poi ? "cityname" : "city"));
            String province = text(row.path(poi ? "pname" : "province"));
            String district = text(row.path(poi ? "adname" : "district"));
            String level = poi ? "POI" : text(row.path("level"));
            if (city == null && municipality(province)) {
                city = province;
            }
            var place = new Place(label, city, province, district, level, coordinate,
                DOCS + (poi ? "newpoisearch" : "georegeo/"));
            candidates.merge(coordinate, place, (existing, added) -> {
                boolean better = matches(input, added) && (!matches(input, existing)
                    || (!canResolve(input, existing) && canResolve(input, added)));
                return better ? added : existing;
            });
        }
    }

    private List<Place> exactPlaces(String input, Map<Coordinate, Place> candidates) {
        return candidates.values().stream().filter(place -> matches(input, place)).toList();
    }

    static boolean matches(String input, Place place) {
        String expected = fold(input);
        String name = fold(place.name());
        if (expected.equals(name)) { return true; }
        if ("POI".equals(place.level())) {
            String city = fold(place.city());
            return !city.isEmpty() && (expected.equals(city + name) || expected.equals(admin(city) + name)
                || expected.equals(city + fold(place.district()) + name)
                || expected.equals(fold(place.province()) + city + name));
        }
        String component = switch (place.level() == null ? "" : place.level()) {
            case "市", "城市" -> place.city();
            case "区县", "区", "县" -> place.district();
            case "省" -> place.province();
            default -> null;
        };
        return component != null && (admin(expected).equals(admin(fold(component)))
            || admin(expected).equals(fold(place.province()) + admin(fold(component)))
            || admin(expected).equals(fold(place.city()) + admin(fold(component)))
            || admin(expected).equals(admin(fold(place.city())) + admin(fold(component))));
    }

    Transport leg(Mode mode, Place from, Place to) {
        if (from == null || to == null) { return unknown(mode, Reason.PLACE_UNRESOLVED, null); }
        if (from.coordinate().equals(to.coordinate())) { return unknown(mode, Reason.SAME_LOCATION, null); }
        return mode == Mode.DRIVING ? driving(from, to) : rail(from, to);
    }

    private boolean canResolve(String input, Place place) {
        String level = place.level() == null ? "" : place.level();
        return switch (level) {
            case "市", "城市" -> municipality(place.province()) || !admin(fold(place.province())).equals(fold(input));
            case "省" -> place.city() != null && place.city().equals(place.province());
            case "POI", "区县", "区", "县" -> {
                String city = admin(fold(place.city()));
                String inputName = fold(input);
                yield !city.isEmpty() && (inputName.startsWith(city) || inputName.startsWith(fold(place.province()) + city));
            }
            default -> false;
        };
    }

    private Transport driving(Place from, Place to) {
        String time = Instant.now().toString();
        try {
            var paths = source.get(DRIVING, Map.of("origin", from.coordinate().parameter(),
                "destination", to.coordinate().parameter(), "show_fields", "cost,polyline"))
                .path("route").path("paths");
            if (paths.isArray()) {
                for (JsonNode path : paths) {
                    Integer meters = positive(path.path("distance"));
                    var cost = path.path("cost");
                    Integer seconds = positive(cost.path("duration"));
                    if (meters != null || seconds != null) {
                        return reference(Mode.DRIVING, "DRIVING_ROUTE", seconds, meters, List.of(), time,
                            amount(cost.path("tolls"), true), List.of(), drivingShape(path.path("steps")));
                    }
                }
            }
            return unknown(Mode.DRIVING, Reason.NO_PROVIDER_REFERENCE, time);
        } catch (Unavailable ignored) {
            return unknown(Mode.DRIVING, Reason.PROVIDER_UNAVAILABLE, time);
        }
    }

    private Transport rail(Place from, Place to) {
        if (from.city() == null || to.city() == null) {
            return unknown(Mode.RAIL, Reason.CITY_REQUIRED, null);
        }
        String time = Instant.now().toString();
        try {
            var transits = source.get(RAIL, Map.of("origin", from.coordinate().parameter(),
                "destination", to.coordinate().parameter(), "city", from.city(), "cityd", to.city(), "extensions", "all"))
                .path("route").path("transits");
            if (transits.isArray()) {
                for (JsonNode option : transits) {
                    var trains = new ArrayList<String>();
                    var fares = new ArrayList<RailFare>();
                    var segments = option.path("segments");
                    if (!segments.isArray()) { continue; }
                    for (JsonNode segment : segments) {
                        var railway = segment.path("railway");
                        String train = text(railway.path("trip"));
                        if (train != null && train.matches("[A-Z]?[0-9]{1,6}([/／][A-Z]?[0-9]{1,6})*")) {
                            trains.add(train);
                            if (railway.path("spaces").isArray()) {
                                for (JsonNode seat : railway.path("spaces")) {
                                    String code = seat.path("code").asString();
                                    BigDecimal price = amount(seat.path("cost"), false);
                                    if (code != null && code.matches("[0-9]{1,3}") && price != null) {
                                        fares.add(new RailFare(train, code, price));
                                    }
                                }
                            }
                        }
                    }
                    if (!trains.isEmpty()) {
                        return reference(Mode.RAIL, "TRANSIT_ITINERARY", positive(option.path("duration")),
                            null, trains.stream().distinct().limit(8).toList(), time, null,
                            fares.stream().distinct().limit(48).toList(), List.of());
                    }
                }
            }
            return unknown(Mode.RAIL, Reason.NO_PROVIDER_REFERENCE, time);
        } catch (Unavailable ignored) {
            return unknown(Mode.RAIL, Reason.PROVIDER_UNAVAILABLE, time);
        }
    }

    private Transport reference(Mode mode, String scope, Integer seconds, Integer meters, List<String> trains, String time,
                                BigDecimal tollCny, List<RailFare> railFares, List<Coordinate> shape) {
        return new Transport(mode, Evidence.VERIFIED_REFERENCE, null, sourceUrl(mode), time, scope,
            seconds, meters, null, trains, tollCny, railFares, shape);
    }

    private Transport unknown(Mode mode, Reason reason, String time) {
        return new Transport(mode, Evidence.UNVERIFIED, reason, sourceUrl(mode), time, null,
            null, null, null, List.of(), null, List.of(), List.of());
    }

    private List<Coordinate> drivingShape(JsonNode steps) {
        if (!steps.isArray()) { return List.of(); }
        var points = new ArrayList<Coordinate>();
        for (JsonNode step : steps) {
            String line = text(step.path("polyline"));
            if (line == null || line.length() > 500_000) { return List.of(); }
            for (String raw : line.split(";", -1)) {
                Coordinate point = coordinate(raw);
                if (point == null || points.size() >= 20_000) { return List.of(); }
                if (points.isEmpty() || !point.equals(points.get(points.size() - 1))) { points.add(point); }
            }
        }
        if (points.size() < 2) { return List.of(); }
        int size = Math.min(points.size(), 1200);
        return java.util.stream.IntStream.range(0, size)
            .mapToObj(index -> points.get(index * (points.size() - 1) / (size - 1))).toList();
    }

    private BigDecimal amount(JsonNode node, boolean allowsZero) {
        if (!node.isString() && !node.isNumber()) { return null; }
        String raw = node.asString();
        if (raw == null || !raw.matches("[0-9]{1,7}(\\.[0-9]{1,2})?")) { return null; }
        BigDecimal value = new BigDecimal(raw);
        return allowsZero || value.signum() > 0 ? value : null;
    }

    private String sourceUrl(Mode mode) { return DOCS + (mode == Mode.DRIVING ? "newroute" : "direction"); }

    private Coordinate coordinate(String raw) {
        if (raw == null || !raw.matches("-?[0-9]{1,3}(\\.[0-9]{1,12})?,-?[0-9]{1,3}(\\.[0-9]{1,12})?")) { return null; }
        String[] parts = raw.split(",");
        BigDecimal longitude = new BigDecimal(parts[0]);
        BigDecimal latitude = new BigDecimal(parts[1]);
        if (longitude.abs().compareTo(BigDecimal.valueOf(180)) > 0 ||
            latitude.abs().compareTo(BigDecimal.valueOf(90)) > 0 ||
            (longitude.signum() == 0 && latitude.signum() == 0)) { return null; }
        return new Coordinate(longitude.setScale(6, RoundingMode.HALF_UP), latitude.setScale(6, RoundingMode.HALF_UP), "GCJ-02");
    }

    private Integer positive(JsonNode node) {
        String raw = node.asString();
        if (raw == null || !raw.matches("[1-9][0-9]{0,8}")) { return null; }
        return Integer.valueOf(raw);
    }

    private String text(JsonNode node) {
        if (!node.isString() || node.asString().isBlank()) { return null; }
        return node.asString().strip();
    }

    private static String fold(String value) {
        return value == null ? "" : value.strip().replaceAll("\\s+", "").toLowerCase(Locale.ROOT);
    }

    private static String admin(String value) { return value.replaceFirst("[省市区县]$", ""); }

    private boolean municipality(String value) {
        return "北京市".equals(value) || "上海市".equals(value) || "天津市".equals(value) || "重庆市".equals(value);
    }

    interface Source {
        boolean configured();
        JsonNode get(String path, Map<String, String> parameters);
    }

    static final class Unavailable extends RuntimeException {}
    enum PlaceStatus { RESOLVED, NEEDS_CONFIRMATION, NOT_FOUND, PROVIDER_UNAVAILABLE, PROVIDER_NOT_CONFIGURED }
    enum Evidence { VERIFIED_REFERENCE, UNVERIFIED }
    enum Mode { DRIVING, RAIL }
    enum Reason { PROVIDER_NOT_CONFIGURED, PROVIDER_UNAVAILABLE, PLACE_UNRESOLVED, NO_PROVIDER_REFERENCE, CITY_REQUIRED, SAME_LOCATION }
    record Coordinate(BigDecimal longitude, BigDecimal latitude, String crs) {
        String parameter() { return longitude.toPlainString() + "," + latitude.toPlainString(); }
    }
    record Place(String name, String city, String province, String district, String level, Coordinate coordinate, String sourceUrl) {}
    record Resolution(String query, PlaceStatus status, Place place, List<Place> candidates) {}
    record RailFare(String trainNumber, String seatCode, BigDecimal priceCny) {}
    record Transport(Mode mode, Evidence evidence, Reason reason, String sourceUrl, String checkedAt,
                     String durationScope, Integer durationSeconds, Integer distanceMeters,
                     BigDecimal totalPriceCny, List<String> trainNumbers, BigDecimal tollCny,
                     List<RailFare> railFares, List<Coordinate> shape) {
        Transport {
            railFares = railFares == null ? List.of() : List.copyOf(railFares);
            shape = shape == null ? List.of() : List.copyOf(shape);
        }
    }
    record Report(Resolution origin, Resolution destination, Transport driving, Transport rail) {}
}
