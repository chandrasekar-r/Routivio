package app.routivio;

import java.time.Instant;
import java.util.Arrays;
import java.util.List;
import org.json.JSONArray;

public final class NextRideTest {
    public static void main(String[] args) throws Exception {
        JSONArray legs = new JSONArray("""
            [{"walking":true,"departure":"2026-01-01T10:00:00Z"},
             {"tripId":"t1","line":{"name":"M4"},"origin":{"name":"Alexanderplatz"},
               "departure":"2026-01-01T10:02:00Z","arrival":"2026-01-01T10:10:00Z"},
             {"tripId":"t2","line":{"name":"S5"},"origin":{"name":"Ostbahnhof"},
               "departure":"2026-01-01T10:16:00Z","arrival":"2026-01-01T10:25:00Z"},
             {"tripId":"cancel","cancelled":true,"line":{"name":"U2"},"departure":"2026-01-01T10:30:00Z"},
             {"line":{"name":"U8"},"origin":{"name":"Berlin"},"departure":"2026-01-01T10:35:00Z"}]
            """);
        List<Boards.RideLeg> rides = Boards.rideLegs(legs, Transit.BVG);
        assert rides.size() == 3 : "Walking and cancellation should not become rides";
        assert rides.get(0).vehicleID.equals(Transit.BVG + "t1");
        assert !rides.get(0).vehicleID.equals(Transit.VBB + "t1");
        assert rides.get(0).station.equals("Alexanderplatz");
        Boards.Journey journey = new Boards.Journey("Test", Arrays.asList(Geo.at(52.52,13.41), Geo.at(52.53,13.42)), rides);
        Boards.RideLeg next = journey.nextRide(Instant.parse("2026-01-01T10:12:00Z"));
        assert next.vehicleID.equals(Transit.BVG + "t2") && next.transferMinutes == 6;
        assert journey.nextRide(Instant.parse("2026-01-01T10:34:00Z")).vehicleID == null;
        assert journey.nextRide(Instant.parse("2026-01-01T10:36:00Z")) == null;

        JSONArray european = new JSONArray("""
            [{"mode":"WALK","startTime":"2026-01-01T10:00:00Z"},
             {"mode":"BUS","tripId":"at:13A","displayName":"13A","from":{"name":"Vienna"},
              "startTime":"2026-01-01T10:02:00Z","endTime":"2026-01-01T10:15:00Z"}]
            """);
        assert Boards.rideLegs(european, null).get(0).vehicleID.equals("at:13A");
        System.out.println("PASS — next ride, transfer window, exact provider trip identity and missing IDs");
    }
}
