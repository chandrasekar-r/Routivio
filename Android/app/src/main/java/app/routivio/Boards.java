package app.routivio;

import android.net.Uri;
import org.json.*;
import java.util.*;
import java.time.*;
import java.time.format.DateTimeFormatter;

final class Boards {
    static final class Stop {
        final String name,id;
        final Geo place;
        final long distance;
        final boolean berlin;
        final String mapped;
        final boolean servesBus;


        Stop(String name,String id,Geo place,long distance,boolean berlin){
            this(name,id,place,distance,berlin,null);
        }
        Stop(String name,String id,Geo place,long distance,boolean berlin,String mapped){
            this(name, id, place, distance, berlin, mapped, false);
        }
        Stop(String name,String id,Geo place,long distance,boolean berlin,String mapped,boolean servesBus){
            this.mapped=mapped;
            this.servesBus = servesBus;
            this.name=name;this.id=id;this.place=place;this.distance=distance;this.berlin=berlin;
        }
    }
    static final class RideLeg {
        final String vehicleID, line, station;
        final Instant departure, arrival;
        final Long transferMinutes;

        RideLeg(String vehicleID, String line, String station, Instant departure, Instant arrival, Long transferMinutes) {
            this.vehicleID = vehicleID;
            this.line = line;
            this.station = station;
            this.departure = departure;
            this.arrival = arrival;
            this.transferMinutes = transferMinutes;
        }
    }

    static final class Journey {
        final String description;
        final Geo.Path path;
        final List<RideLeg> rides;

        Journey(String description, List<Geo> points) {
            this(description, points, Collections.emptyList());
        }

        Journey(String description, List<Geo> points, List<RideLeg> rides) {
            this.description = description;
            this.path = new Geo.Path(points.toArray(new Geo[0]));
            this.rides = Collections.unmodifiableList(new ArrayList<>(rides));
        }

        RideLeg nextRide(Instant now) {
            return rides.stream().filter(ride -> !ride.departure.isBefore(now)).findFirst().orElse(null);
        }
    }

    static List<RideLeg> rideLegs(JSONArray legs, String berlinProvider) {
        List<RideLeg> rides = new ArrayList<>();
        boolean vbb = berlinProvider != null;
        Instant previousArrival = null;
        for (int i = 0; i < legs.length(); i++) {
            JSONObject leg = legs.optJSONObject(i);
            if (leg == null) continue;
            JSONObject line = leg.optJSONObject("line");
            if (vbb ? line == null || leg.optBoolean("walking") : Transit.mode(leg.optString("mode")) < 0) continue;
            Instant departure = instant(leg, vbb ? "departure" : "startTime");
            Instant arrival = instant(leg, vbb ? "arrival" : "endTime");
            JSONObject from = leg.optJSONObject(vbb ? "origin" : "from");
            String id = Transit.value(leg, "tripId");
            if (departure != null && !leg.optBoolean("cancelled")) {
                Long transfer = previousArrival == null ? null :
                        Math.max(0, Duration.between(previousArrival, departure).toMinutes());
                rides.add(new RideLeg(id.isEmpty() ? null : (vbb ? berlinProvider + id : id),
                        vbb ? Transit.value(line, "name") : Transit.value(leg, "displayName"),
                        from == null ? "" : Transit.value(from, "name"), departure, arrival, transfer));
            }
            previousArrival = arrival;
        }
        return rides;
    }

    private static Instant instant(JSONObject data, String field) {
        try { return Instant.parse(Transit.value(data, field)); }
        catch (DateTimeException error) { return null; }
    }

    static List<Stop> stops(Geo center,MappedStops.Source source) throws Exception {
        try {
            List<Stop> scheduled=scheduledStops(center);
            if(!scheduled.isEmpty() || center.berlin())return scheduled;
        }catch(Exception e){
            if(center.berlin() || Thread.currentThread().isInterrupted())throw e;
            List<Stop> fallback=MappedStops.nearby(center,source);
            if(fallback.isEmpty())throw e;
            return fallback;
        }
        return MappedStops.nearby(center,source);
    }
    static List<Stop> scheduledStops(Geo center) throws Exception {
        boolean berlin=center.berlin();
        double lat=center.lat(),lon=center.lon(),dx=.018/Math.cos(Math.toRadians(lat));
        String url=berlin?Transit.VBB+"locations/nearby?latitude="+lat+"&longitude="+lon+"&results=25&distance=2000&stops=true&poi=false&language=en":
                Transit.EU+"map/stops?min="+(lat-.018)+","+(lon-dx)+"&max="+(lat+.018)+","+(lon+dx)+"&grouped=true";
        JSONArray data=(JSONArray)Transit.fetch(url);
        List<Stop> result=new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for(int i=0;i<data.length();i++){
            JSONObject item=data.getJSONObject(i);
            String key=berlin?"id":"stopId";
            if(item.isNull(key) || (berlin && item.isNull("location")))continue;
            JSONObject l=item.optJSONObject("location");
            Geo g=berlin?Geo.at(l.getDouble("latitude"),l.getDouble("longitude")):Transit.place(item);
            long d=Math.round(g.meters(center));
            JSONObject station = item.optJSONObject("station");
            String id = item.getString(key);
            if (berlin && station != null) id = station.optString("id", id);
            JSONObject products = item.optJSONObject("products");
            if (d <= 2000 && seen.add(id)) {
                result.add(new Stop(item.getString("name"), id, g, d, berlin, null,
                        products != null && products.optBoolean("bus")));
            }
        }
        result.sort(Comparator.comparingLong(a->a.distance));
        return result.subList(0,Math.min(result.size(),30));
    }
    static List<Geo> busBoardingPoints(String stationID) throws Exception {
        if (!stationID.matches("900[0-9]{6}")) return Collections.emptyList();
        JSONObject station = (JSONObject) Transit.fetch(Transit.VBB + "stops/" + stationID
                + "?subStops=true&entrances=false", 3000, 4000);
        return parseBusBoardingPoints(station);
    }

    static List<Geo> parseBusBoardingPoints(JSONObject station) {
        JSONArray children = station.optJSONArray("stops");
        List<Geo> points = new ArrayList<>();
        for (int i = 0; children != null && i < children.length(); i++) {
            JSONObject child = children.optJSONObject(i);
            if (child == null) continue;
            JSONObject location = child.optJSONObject("location");
            JSONObject products = child.optJSONObject("products");
            if (location == null || products != null && !products.optBoolean("bus", true)) continue;
            double lat = location.optDouble("latitude"), lon = location.optDouble("longitude");
            if (!Double.isFinite(lat) || Math.abs(lat) > 85 || !Double.isFinite(lon) || Math.abs(lon) > 180) continue;
            Geo point = Geo.at(lat, lon);
            if (points.stream().noneMatch(existing -> existing.meters(point) < 3)) points.add(point);
        }
        return points;
    }

    private static String time(String text) {
        try{return DateTimeFormatter.ofPattern("HH:mm").format(Instant.parse(text).atZone(ZoneId.systemDefault()));}
        catch(DateTimeException e){return "—";}
    }
    static List<String> departures(Stop stop) throws Exception {
        if(stop.mapped!=null)return Collections.emptyList();
        return departureRows(departureData(stop), stop.berlin, false);
    }

    static JSONArray departureData(Stop stop) throws Exception {
        return departureData(stop, 0);
    }

    static JSONArray departureData(Stop stop, int timeout) throws Exception {
        String id=Uri.encode(stop.id);
        String url=stop.berlin?Transit.VBB+"stops/"+id+"/departures?duration=60&results=25&remarks=true&language=en":
                Transit.EU+"stoptimes?n=25&stopId="+id;
        Object response = timeout > 0 ? Transit.fetch(url, timeout, timeout) : Transit.fetch(url);
        return ((JSONObject) response).getJSONArray(stop.berlin?"departures":"stopTimes");
    }

    static Instant departureTime(JSONObject event, boolean vbb) {
        JSONObject place = vbb ? event : event.optJSONObject("place");
        if (place == null) return null;
        boolean cancelled = event.optBoolean("cancelled") || event.optBoolean("tripCancelled") || place.optBoolean("cancelled");
        String live = Transit.value(place, vbb ? "when" : "departure");
        String planned = Transit.value(place, vbb ? "plannedWhen" : "scheduledDeparture");
        try { return Instant.parse((cancelled || live.isEmpty()) && !planned.isEmpty() ? planned : live); }
        catch (DateTimeException error) { return null; }
    }

    static List<String> departureRows(JSONArray list, boolean berlin, boolean upcomingOnly) throws JSONException {
        List<String> rows=new ArrayList<>();
        for(int i=0;i<list.length();i++){
            JSONObject e=list.getJSONObject(i);
            Instant scheduled = departureTime(e, berlin);
            if (!upcomingOnly || scheduled != null && !scheduled.isBefore(Instant.now()))
                rows.add(departureRow(e, berlin));
        }
        return rows;
    }
    static String departureRow(JSONObject event, boolean berlin) throws JSONException {
        JSONObject place = berlin ? event : event.getJSONObject("place");
        boolean cancelled = event.optBoolean("cancelled") || event.optBoolean("tripCancelled")
                || place.optBoolean("cancelled");
        String live = Transit.value(place, berlin ? "when" : "departure");
        String planned = Transit.value(place, berlin ? "plannedWhen" : "scheduledDeparture");
        String at = (cancelled || live.isEmpty()) && !planned.isEmpty() ? planned : live;
        String line = berlin ? event.getJSONObject("line").optString("name") : event.optString("displayName");
        String direction = event.optString(berlin ? "direction" : "headsign");
        StringBuilder row = new StringBuilder(time(at)).append("   ").append(line).append("   ").append(direction);
        if (cancelled) row.append("\nCancelled");
        String platform = Transit.value(place, berlin ? "platform" : "track");
        String plannedPlatform = Transit.value(place, "plannedPlatform");
        if (!platform.isEmpty() && !plannedPlatform.isEmpty() && !platform.equals(plannedPlatform)) {
            row.append("\nPlatform changed from ").append(plannedPlatform).append(" to ").append(platform);
        } else if (!platform.isEmpty() || !plannedPlatform.isEmpty()) {
            row.append("\nPlatform ").append(platform.isEmpty() ? plannedPlatform : platform);
        }
        Transit.ServiceInfo info = new Transit.ServiceInfo();
        info.include(event);
        String notes = info.display(!cancelled);
        if (!notes.isEmpty()) row.append("\n").append(notes);
        return row.toString();
    }

    static List<String> tripStops(JSONObject trip, boolean europe) {
        List<String> rows = new ArrayList<>();
        JSONArray entries = new JSONArray();
        if (europe) {
            JSONArray legs = trip.optJSONArray("legs");
            for (int i = 0; legs != null && i < legs.length(); i++) {
                JSONObject leg = legs.optJSONObject(i);
                if (leg == null) continue;
                if (i == 0) entries.put(leg.optJSONObject("from"));
                JSONArray stops = leg.optJSONArray("intermediateStops");
                for (int j = 0; stops != null && j < stops.length(); j++) entries.put(stops.optJSONObject(j));
                entries.put(leg.optJSONObject("to"));
            }
        } else {
            JSONArray stops = trip.optJSONArray("stopovers");
            if (stops != null) entries = stops;
        }
        for (int i = 0; i < entries.length(); i++) {
            JSONObject entry = entries.optJSONObject(i);
            if (entry == null) continue;
            JSONObject stop = europe ? entry : entry.optJSONObject("stop");
            if (stop == null) continue;
            String name = Transit.value(stop, "name");
            if (name.isEmpty()) continue;
            String at = Transit.value(entry, "departure");
            if (at.isEmpty()) at = Transit.value(entry, "arrival");
            if (at.isEmpty()) at = Transit.value(entry, europe ? "scheduledDeparture" : "plannedDeparture");
            String platform = Transit.value(entry, europe ? "track" : "departurePlatform");
            if (platform.isEmpty()) platform = Transit.value(entry, "arrivalPlatform");
            rows.add(time(at) + "  " + name + (platform.isEmpty() ? "" : " · Platform " + platform)
                    + (entry.optBoolean("cancelled") ? " · Cancelled" : ""));
        }
        return rows;
    }

    static Journey direct(Geo from, Geo to, boolean driving) throws Exception {
        String mode = driving ? "CAR" : "WALK";
        String url = Transit.EU + "plan?fromPlace=" + from.pair() + "&toPlace=" + to.pair()
                + "&directModes=" + mode + "&transitModes=";
        return directJourney((JSONObject) Transit.fetch(url), mode);
    }

    static Journey directJourney(JSONObject result, String mode) throws Exception {
        JSONArray direct = result.getJSONArray("direct");
        for (int i = 0; i < direct.length(); i++) {
            JSONObject leg = direct.getJSONObject(i).getJSONArray("legs").getJSONObject(0);
            if (!mode.equals(leg.optString("mode"))) continue;
            Geo.Path path = Geo.decode(leg.getJSONObject("legGeometry").getString("points"), 1e6);
            long minutes = Math.max(1, Math.round(leg.optDouble("duration") / 60));
            StringBuilder description = new StringBuilder(minutes + " min · " + Math.round(leg.optDouble("distance")) + " m");
            JSONArray steps = leg.optJSONArray("steps");
            for (int j = 0; steps != null && j < steps.length(); j++) {
                JSONObject step = steps.getJSONObject(j);
                long distance = Math.round(step.optDouble("distance", 0));
                if (distance == 0) continue;
                String direction = step.optString("relativeDirection", "CONTINUE").toLowerCase(Locale.ROOT).replace('_', ' ');
                String street = Transit.value(step, "streetName");
                description.append("\n").append(Character.toUpperCase(direction.charAt(0))).append(direction.substring(1));
                if (!street.isEmpty()) description.append(" · ").append(street);
                description.append(" · ").append(distance).append(" m");
            }
            return new Journey(description.toString(), Arrays.asList(path.points));
        }
        throw new java.io.IOException("No route for this travel mode");
    }

    static boolean avoidsLiftOutages(JSONArray legs, Set<String> outages) throws JSONException {
        boolean transit = false;
        for (int i = 0; i < legs.length(); i++) {
            JSONObject leg = legs.getJSONObject(i);
            if (leg.optBoolean("walking") || leg.optJSONObject("line") == null) continue;
            transit = true;
            String from = leg.getJSONObject("origin").optString("id");
            String to = leg.getJSONObject("destination").optString("id");
            if (!LiftOutages.supports(from) || !LiftOutages.supports(to) || outages.contains(from) || outages.contains(to))
                return false;
        }
        return transit;
    }

    static List<Journey> routes(Geo from,Geo to,boolean stepFree) throws Exception {
        boolean berlin=from.berlin() && to.berlin();
        if (stepFree && !berlin) return Collections.emptyList();
        Set<String> outages = stepFree ? LiftOutages.all().keySet() : Collections.emptySet();
        String berlinProvider = berlin ? (stepFree ? Transit.VBB : Transit.BVG) : null;
        String url=berlin?berlinProvider+"journeys?from.latitude="+from.lat()+"&from.longitude="+from.lon()+
                "&from.address=Start&to.latitude="+to.lat()+"&to.longitude="+to.lon()+
                "&to.address=Destination&results=4&polylines=true&remarks=false&language=en":
                Transit.EU+"plan?fromPlace="+from.pair()+"&toPlace="+to.pair();
        if (stepFree) url += "&accessibility=complete";
        JSONObject result;
        try {
            result = (JSONObject) Transit.fetch(url);
        } catch (Exception failure) {
            if (!Transit.BVG.equals(berlinProvider) || Thread.currentThread().isInterrupted()) throw failure;
            berlinProvider = Transit.VBB;
            result = (JSONObject) Transit.fetch(Transit.VBB + url.substring(Transit.BVG.length()));
        }
        JSONArray journeys = result.getJSONArray(berlin ? "journeys" : "itineraries");
        List<Journey> results=new ArrayList<>();
        for(int i=0;i<Math.min(6,journeys.length());i++){
            JSONArray legs=journeys.getJSONObject(i).getJSONArray("legs");
            if(legs.length()==0 || stepFree && !avoidsLiftOutages(legs, outages))continue;
            StringBuilder description=new StringBuilder(time(legs.getJSONObject(0).optString(berlin?"departure":"startTime")))
                    .append(" – ").append(time(legs.getJSONObject(legs.length()-1).optString(berlin?"arrival":"endTime")));
            List<Geo> path=new ArrayList<>();path.add(from);
            boolean usable=true;
            for(int j=0;j<legs.length();j++){
                JSONObject l=legs.getJSONObject(j);
                if(l.optBoolean("cancelled")){usable=false;break;}
                Geo.Path geometry=null;
                String label,stop;
                Geo end=null;
                if(berlin) {
                    JSONObject line=l.optJSONObject("line"),dest=l.getJSONObject("destination");
                    label=line==null?"Walk":line.optString("name");
                    stop=dest.isNull("name")?"Destination":dest.getString("name");
                    geometry=Transit.geometry(l.optJSONObject("polyline"));
                    JSONObject loc=dest.optJSONObject("location");
                    if(loc!=null)end=Geo.at(loc.getDouble("latitude"),loc.getDouble("longitude"));
                } else {
                    label=l.optString("displayName",l.optString("mode"));
                    JSONObject dest=l.getJSONObject("to");
                    stop=dest.optString("name");end=Transit.place(dest);
                    JSONObject shape=l.optJSONObject("legGeometry");
                    if(shape!=null)try{geometry=Geo.decode(shape.optString("points"),1e6);}catch(IllegalArgumentException ignored){}
                }
                description.append("\n").append(label).append(" → ").append(stop);
                if(geometry!=null)Collections.addAll(path,geometry.points);
                else if(end!=null)path.add(end);
            }
            path.add(to);
            if(usable)results.add(new Journey(description.toString(), path, rideLegs(legs, berlinProvider)));
        }
        return results;
    }
}
