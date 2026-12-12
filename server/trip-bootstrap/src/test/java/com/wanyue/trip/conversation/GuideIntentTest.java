package com.wanyue.trip.conversation;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.List;
import org.junit.jupiter.api.Test;

class GuideIntentTest {
    @Test
    void asksOneMissingConditionAndAcceptsShortFollowUps() {
        var first = GuideIntent.local("我想去乐山", IntentDetails.empty());
        assertEquals("乐山", first.details().destination());
        assertEquals(GuideIntent.Question.ORIGIN, GuideIntent.question(first.details(), allModes(), first.understood()));

        var second = GuideIntent.local("成都", first.details());
        assertEquals("成都", second.details().origin());
        assertEquals(GuideIntent.Question.DURATION, GuideIntent.question(second.details(), allModes(), second.understood()));

        var third = GuideIntent.local("玩两天，只坐高铁", second.details());
        assertEquals(2, third.details().days());
        assertNull(GuideIntent.question(third.details(), GuideIntent.modes(List.of("只坐高铁")), third.understood()));
    }

    @Test
    void preservesOriginAndAcceptsExplicitDateCorrections() {
        var first = GuideIntent.local("从成都去乐山玩2天", IntentDetails.empty());
        assertEquals("成都", first.details().origin());
        assertEquals("乐山", first.details().destination());

        var changed = GuideIntent.local("我想去峨眉山", first.details());
        assertEquals("成都", changed.details().origin());
        assertEquals("峨眉山", changed.details().destination());
        var dates = GuideIntent.local("2027-02-01至2027-02-03", changed.details());
        assertEquals("2027-02-01", dates.details().startDate());
        assertEquals("2027-02-03", dates.details().endDate());
        assertNull(dates.details().days());
    }

    @Test
    void honorsTransportConstraintsAndLatestExplicitCorrections() {
        assertEquals(List.of(PlanningJobs.Kind.BASELINE_RAIL), GuideIntent.modes(List.of("只坐高铁")));
        assertTrue(GuideIntent.modes(List.of("只坐飞机")).isEmpty());
        assertEquals(List.of(PlanningJobs.Kind.BASELINE_DRIVING), GuideIntent.modes(List.of("可以自驾", "只坐飞机")));
    }

    private List<PlanningJobs.Kind> allModes() {
        return List.of(PlanningJobs.Kind.BASELINE_DRIVING, PlanningJobs.Kind.BASELINE_RAIL);
    }
}
