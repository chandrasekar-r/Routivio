package app.routivio;

import org.json.JSONObject;

public final class DepartureInformationTest {
    public static void main(String[] args) throws Exception {
        JSONObject berlin = new JSONObject("""
            {"line":{"name":"M4"},"direction":"Alexanderplatz","when":null,
             "plannedWhen":"2026-01-01T10:00:00Z","platform":"4","plannedPlatform":"2",
             "remarks":[{"type":"warning","summary":"Diversion"},
                        {"type":"hint","code":"text.occup.loc.max.12","text":"medium occupancy expected"},
                        {"type":"hint","code":"FB","text":"Bicycle conveyance"}]}
            """);
        String row = Boards.departureRow(berlin, true);
        assert row.contains("Medium occupancy expected");
        assert row.contains("Diversion") && row.contains("Bicycle conveyance");
        assert row.contains("Platform changed from 2 to 4");
        berlin.put("occupancy", "high");
        assert Boards.departureRow(berlin, true).contains("High occupancy expected");
        berlin.put("cancelled", true);
        row = Boards.departureRow(berlin, true);
        assert row.contains("Cancelled") && !row.contains("occupancy");
        assert !row.startsWith("—");

        JSONObject european = new JSONObject("""
            {"displayName":"13A","tripCancelled":true,"place":{"scheduledDeparture":"2026-01-01T10:00:00Z"}}
            """);
        String cancelled = Boards.departureRow(european, false);
        assert cancelled.contains("Cancelled") && !cancelled.startsWith("—");
        System.out.println("PASS — cancelled departures, platform changes, notices and both occupancy formats");
    }
}
