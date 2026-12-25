package app.routivio;

import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import org.json.JSONArray;
import org.json.JSONObject;

public final class TransitExpansionTest {
    public static void main(String[] args) throws Exception {
        String xml = "<rss><channel><item><hafas-nr>900100003</hafas-nr><title>Lift &amp; platform</title></item>"
                + "<item><hafas-nr>900100004</hafas-nr><title>Other lift</title></item></channel></rss>";
        var parsed = LiftOutages.parse(new ByteArrayInputStream(xml.getBytes(StandardCharsets.UTF_8)));
        assert parsed.get("900100003").size() == 1;
        assert parsed.get("900100003").get(0).equals("Lift & platform");
        try {
            LiftOutages.parse(new ByteArrayInputStream("<html/>".getBytes(StandardCharsets.UTF_8)));
            throw new AssertionError("HTML was accepted as an empty lift feed");
        } catch (java.io.IOException expected) { }

        JSONArray rows = new JSONArray("""
            [{"line":{"name":"M4"},"direction":"Berlin","when":"2026-01-01T10:02:00Z"},
             {"line":{"name":"U2"},"cancelled":true,"plannedWhen":"2026-01-01T10:03:00Z"},
             {"line":{"name":"S5"},"when":"2026-01-01T09:59:00Z"}]
            """);
        String widget = DepartureWidget.renderRows(rows, true, Instant.parse("2026-01-01T10:00:00Z"));
        assert widget.contains("M4  2 min") && widget.contains("U2  Cancelled") && !widget.contains("S5");
        assert Boards.departureRows(rows, true, true).isEmpty();
        JSONObject trip = new JSONObject("""
            {"legs":[{"from":{"name":"A","departure":"2026-01-01T10:00:00Z"},
                      "intermediateStops":[{"name":"B","track":"2","cancelled":true}],
                      "to":{"name":"C","arrival":"2026-01-01T10:10:00Z"}}]}
            """);
        var stops = Boards.tripStops(trip, true);
        assert stops.size() == 3 && stops.get(1).contains("B · Platform 2 · Cancelled");
        JSONArray legs = new JSONArray("""
            [{"walking":true},{"line":{"name":"M4"},"origin":{"id":"900100003"},"destination":{"id":"900100004"}}]
            """);
        assert !Boards.avoidsLiftOutages(legs, parsed.keySet());
        assert Boards.avoidsLiftOutages(legs, java.util.Collections.emptySet());
        for (String file : args) {
            JSONObject route = new JSONObject(java.nio.file.Files.readString(java.nio.file.Path.of(file)));
            for (String mode : new String[]{"WALK", "CAR"}) {
                Boards.Journey directions = Boards.directJourney(route, mode);
                assert directions.path.points.length >= 2 && directions.description.contains(" min");
            }
        }
        System.out.println("PASS — lift RSS, offline departures, widget countdowns, trip stops and direct routes");
    }
}
