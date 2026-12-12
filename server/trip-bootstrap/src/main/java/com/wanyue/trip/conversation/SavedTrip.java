package com.wanyue.trip.conversation;

import java.util.List;

record SavedTrip(Summary summary, Snapshot snapshot) {
    record Summary(String id, String title, String state, String timezone, String startDate, String endDate, int version) {}
    record Snapshot(IntentDetails intent, BaselineRoutes.Route route) {}
    record Page(List<Summary> list, String nextCursor) {}
}
