package com.wanyue.trip.conversation;

import java.util.List;
import java.util.Set;
import java.util.EnumSet;
import java.time.LocalDate;
import java.time.DateTimeException;
import java.util.regex.Pattern;
import org.springframework.web.server.ResponseStatusException;

final class GuideIntent {
    private static final String PLACE = "[\\p{IsHan}A-Za-z][\\p{IsHan}A-Za-z ·'-]{0,39}";
    private static final Pattern JOURNEY = Pattern.compile(
        "(?:从|由)?(" + PLACE + "?)(?:出发\\s*)?(?:到|去|前往)(" + PLACE + "?)(?=玩|待|旅行|旅游|逛|[，。！!；;,\\s\\d]|$)");
    private static final Pattern ORIGIN = Pattern.compile("(?:从|出发地(?:改成|是|为)?)(" + PLACE
        + "?)(?=出发|启程|去|到|[，。！!；;,]|$)");
    private static final Pattern DESTINATION = Pattern.compile("(?:想去|打算去|前往|目的地(?:改成|是|为)?|^去)("
        + PLACE + "?)(?=玩|待|旅行|旅游|逛|[，。！!；;,\\s\\d]|$)");
    private static final Pattern DAYS = Pattern.compile("([0-9]{1,3}|[一二两三四五六七八九十])\\s*天");
    private static final Pattern DATES = Pattern.compile("(\\d{4}-\\d{2}-\\d{2})\\s*(?:到|至|~|～|—)\\s*(\\d{4}-\\d{2}-\\d{2})");
    private static final Pattern SHORT_PLACE = Pattern.compile("[\\p{IsHan}]{2,10}");
    private static final Set<String> NO_PLACE = Set.of("不知道", "还没想好", "随便", "都可以", "不确定", "都行", "还没定");

    private GuideIntent() {}

    static Result local(String message, IntentDetails previous) {
        String text = message.strip().replaceFirst("[。！!？?]+$", "");
        String origin = previous.origin();
        String destination = previous.destination();
        Integer days = previous.days();
        String start = previous.startDate();
        String end = previous.endDate();
        boolean understood = false;
        var trip = JOURNEY.matcher(text);
        if (trip.find()) {
            String statedOrigin = trip.group(1).strip()
                .replaceFirst("^(?:(?:我|我们|这次|周末)(?:想|要|打算|计划)?|想要|想)?(?:从|由)?", "").strip();
            if (!statedOrigin.isEmpty()) { origin = statedOrigin; }
            destination = trip.group(2).strip();
            understood = !destination.isEmpty();
        } else {
            var from = ORIGIN.matcher(text);
            var to = DESTINATION.matcher(text);
            if (from.find()) { origin = from.group(1).strip(); understood = true; }
            if (to.find()) { destination = to.group(1).strip(); understood = true; }
            if (!understood && SHORT_PLACE.matcher(text).matches() && !NO_PLACE.contains(text)
                && !DAYS.matcher(text).find() && !text.matches(".*(?:高铁|火车|飞机|自驾|周末|预算|出发|目的地|路线|改|想|不).*")) {
                if (destination == null && origin != null) { destination = text; understood = true; }
                else if (origin == null && destination != null) { origin = text; understood = true; }
                else if (origin == null) { destination = text; understood = true; }
            }
        }
        var duration = DAYS.matcher(text);
        if (duration.find()) {
            var count = duration.group(1);
            int index = "一二两三四五六七八九十".indexOf(count);
            int parsed = index < 0 ? Integer.parseInt(count) : index < 2 ? index + 1 : index;
            if (parsed >= 1 && parsed <= 365) {
                days = parsed;
                start = null;
                end = null;
                understood = true;
            }
        }
        var dates = DATES.matcher(text);
        if (dates.find()) {
            try {
                var departure = LocalDate.parse(dates.group(1));
                var arrival = LocalDate.parse(dates.group(2));
                if (departure.getYear() > 0 && !arrival.isBefore(departure)) {
                    start = departure.toString();
                    end = arrival.toString();
                    days = null;
                    understood = true;
                }
            } catch (DateTimeException invalidDates) {
                // Keep earlier dates until the user supplies a valid correction.
            }
        }
        var details = new IntentDetails(origin, destination, start, end, days, previous.mustVisit(), previous.excluded());
        return new Result(details.normalize(false), understood);
    }

    static List<PlanningJobs.Kind> modes(List<String> messages) {
        var allowed = List.of(PlanningJobs.Kind.BASELINE_DRIVING, PlanningJobs.Kind.BASELINE_RAIL);
        for (int index = messages.size() - 1; index >= 0; index--) {
            allowed = modes(messages.get(index), allowed);
        }
        return allowed;
    }

    static List<PlanningJobs.Kind> modes(String message, List<PlanningJobs.Kind> previous) {
        var allowed = EnumSet.noneOf(PlanningJobs.Kind.class);
        allowed.addAll(previous);
        var driving = PlanningJobs.Kind.BASELINE_DRIVING;
        var rail = PlanningJobs.Kind.BASELINE_RAIL;
        String normalized = message.replace('\n', ' ').replace('\r', ' ');
        if (normalized.matches(".*(?:只坐飞机|只考虑飞机|只坐大巴|只坐轮渡).*")) {
            allowed.clear();
        } else if (normalized.matches(".*(?:铁路或驾车都行|两种都可以).*")) {
            allowed.addAll(List.of(driving, rail));
        } else if (normalized.matches(".*(?:只坐高铁|只坐火车|只坐铁路|只考虑高铁|改坐高铁|改乘高铁|可以坐铁路|可以坐高铁).*")) {
            allowed.clear();
            allowed.add(rail);
        } else if (normalized.matches(".*(?:只自驾|只开车|改为自驾|可以自驾|可以开车).*")) {
            allowed.clear();
            allowed.add(driving);
        }
        if (normalized.matches(".*(?:不自驾|不开车|不想开车|不要自驾|不坐汽车).*")) { allowed.remove(driving); }
        if (normalized.matches(".*(?:不坐高铁|不坐火车|不坐铁路|不乘高铁|不要高铁).*")) { allowed.remove(rail); }
        return List.copyOf(allowed);
    }

    static Question question(IntentDetails details, List<PlanningJobs.Kind> modes, boolean understood) {
        if (details.destination() == null) { return Question.DESTINATION; }
        if (details.origin() == null) { return Question.ORIGIN; }
        if ((details.startDate() == null) != (details.endDate() == null)
            || (details.startDate() == null && details.days() == null)) { return Question.DURATION; }
        if (modes.isEmpty()) { return Question.TRANSPORT; }
        if (!understood) { return Question.CLARIFY; }
        try {
            details.normalize(true);
            return null;
        } catch (ResponseStatusException invalid) {
            return Question.CLARIFY;
        }
    }

    enum Question {
        DESTINATION("你想去哪里？"),
        ORIGIN("你打算从哪里出发？"),
        DURATION("这次想玩几天？有确定的日期也可以告诉我。"),
        TRANSPORT("这条路线目前可以查铁路或驾车。你愿意考虑哪一种？"),
        CLARIFY("你想调整哪一项？可以直接告诉我新的出发地、目的地、日期或交通方式。");

        private final String text;
        Question(String text) { this.text = text; }
        String text() { return text; }
    }

    record Result(IntentDetails details, boolean understood) {}
}
