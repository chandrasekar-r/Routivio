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
        Stop(String name,String id,Geo place,long distance,boolean berlin){
            this(name,id,place,distance,berlin,null);
        }
        Stop(String name,String id,Geo place,long distance,boolean berlin,String mapped){
            this.mapped=mapped;
            this.name=name;this.id=id;this.place=place;this.distance=distance;this.berlin=berlin;
        }
    }
    static final class Journey {
        final String description;
        final Geo.Path path;
        Journey(String description,List<Geo> points){
            this.description=description;
            this.path=new Geo.Path(points.toArray(new Geo[0]));
        }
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
    private static List<Stop> scheduledStops(Geo center) throws Exception {
        boolean berlin=center.berlin();
        double lat=center.lat(),lon=center.lon(),dx=.018/Math.cos(Math.toRadians(lat));
        String url=berlin?Transit.VBB+"locations/nearby?latitude="+lat+"&longitude="+lon+"&results=25&distance=2000&stops=true&poi=false&language=en":
                Transit.EU+"map/stops?min="+(lat-.018)+","+(lon-dx)+"&max="+(lat+.018)+","+(lon+dx)+"&grouped=true";
        JSONArray data=(JSONArray)Transit.fetch(url);
        List<Stop> result=new ArrayList<>();
        for(int i=0;i<data.length();i++){
            JSONObject item=data.getJSONObject(i);
            String key=berlin?"id":"stopId";
            if(item.isNull(key) || (berlin && item.isNull("location")))continue;
            JSONObject l=item.optJSONObject("location");
            Geo g=berlin?Geo.at(l.getDouble("latitude"),l.getDouble("longitude")):Transit.place(item);
            long d=Math.round(g.meters(center));
            if(d<=2000)result.add(new Stop(item.getString("name"),item.getString(key),g,d,berlin));
        }
        result.sort(Comparator.comparingLong(a->a.distance));
        return result.subList(0,Math.min(result.size(),30));
    }
    private static String time(String text) {
        try{return DateTimeFormatter.ofPattern("HH:mm").format(Instant.parse(text).atZone(ZoneId.systemDefault()));}
        catch(DateTimeException e){return "—";}
    }
    static List<String> departures(Stop stop) throws Exception {
        if(stop.mapped!=null)return Collections.emptyList();
        String id=Uri.encode(stop.id);
        String url=stop.berlin?Transit.VBB+"stops/"+id+"/departures?duration=60&results=25&remarks=true&language=en":
                Transit.EU+"stoptimes?n=25&stopId="+id;
        JSONArray list=((JSONObject)Transit.fetch(url)).getJSONArray(stop.berlin?"departures":"stopTimes");
        List<String> rows=new ArrayList<>();
        for(int i=0;i<list.length();i++){
            JSONObject e=list.getJSONObject(i);
            rows.add(departureRow(e, stop.berlin));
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

    static List<Journey> routes(Geo from,Geo to) throws Exception {
        boolean berlin=from.berlin() && to.berlin();
        String url=berlin?Transit.VBB+"journeys?from.latitude="+from.lat()+"&from.longitude="+from.lon()+
                "&from.address=Start&to.latitude="+to.lat()+"&to.longitude="+to.lon()+
                "&to.address=Destination&results=4&polylines=true&remarks=false&language=en":
                Transit.EU+"plan?fromPlace="+from.pair()+"&toPlace="+to.pair();
        JSONArray journeys=((JSONObject)Transit.fetch(url)).getJSONArray(berlin?"journeys":"itineraries");
        List<Journey> results=new ArrayList<>();
        for(int i=0;i<Math.min(6,journeys.length());i++){
            JSONArray legs=journeys.getJSONObject(i).getJSONArray("legs");
            if(legs.length()==0)continue;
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
            if(usable)results.add(new Journey(description.toString(),path));
        }
        return results;
    }
}
