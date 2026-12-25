package app.routivio;


import org.json.*;
import java.net.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.*;

final class Transit {
    static final String UA="Routivio-Android/0.4.0 (https://github.com/chandrasekar-r/Routivio)";
    static final String EU="https://api.transitous.org/api/v6/";
    static final String BVG="https://v6.bvg.transport.rest/";
    static final String VBB="https://v6.vbb.transport.rest/";
    static final String[] MODES={"Bus","Tram","Metro","Rail","Ferry"};
    static final class ServiceInfo {
        String occupancy;
        final Set<String> notices = new LinkedHashSet<>();

        void include(JSONObject data) {
            String reported = data.optString("occupancy", "").toLowerCase(Locale.ROOT);
            if (occupancy == null && (reported.equals("low") || reported.equals("medium") || reported.equals("high"))) {
                occupancy = reported;
            }
            JSONArray remarks = data.optJSONArray("remarks");
            if (remarks == null) return;
            for (int i = 0; i < remarks.length(); i++) {
                JSONObject remark = remarks.optJSONObject(i);
                if (remark == null) continue;
                String code = remark.optString("code", "");
                if (code.startsWith("text.occup.")) {
                    if (occupancy == null) {
                        switch (code) {
                            case "text.occup.loc.max.11": occupancy = "low"; break;
                            case "text.occup.loc.max.12": occupancy = "medium"; break;
                            case "text.occup.loc.max.13": occupancy = "high"; break;
                        }
                    }
                    continue;
                }
                if (code.startsWith("OPERATOR") || Arrays.asList("local-fare-zone", "foreign-id",
                        "stop-dhid", "stop-website", "transit-authority").contains(remark.optString("type"))) continue;
                String body = value(remark, "text");
                if (body.isEmpty()) body = value(remark, "summary");
                if (!body.isEmpty()) notices.add(body);
            }
        }

        String display(boolean showOccupancy) {
            List<String> rows = new ArrayList<>();
            if (showOccupancy && occupancy != null) rows.add(
                    occupancy.substring(0, 1).toUpperCase(Locale.ROOT) + occupancy.substring(1) + " occupancy expected");
            rows.addAll(notices);
            return String.join("\n", rows);
        }
    }

    static String value(JSONObject data, String key) {
        return data.isNull(key) ? "" : data.optString(key, "").trim();
    }

    static final class Ride {
        final String id,line,detail;
        final int mode;
        final Geo fix;
        final Geo.Path path;
        final long start,end;
        final ServiceInfo service = new ServiceInfo();
        Ride(String id,String line,String detail,int mode,Geo fix,Geo.Path path,long start,long end) {
            this.id=id;this.line=line;this.detail=detail;this.mode=mode;this.fix=fix;
            this.path=path;this.start=start;this.end=end;
        }
    }
    static final class Batch {
        final String label;
        final List<Ride> rides=new ArrayList<>();
        Batch(String label) { this.label=label; }
    }
    static int mode(String value) {
        switch(value.toUpperCase(Locale.ROOT)) {
            case "BUS": case "COACH": case "TROLLEYBUS":return 0;
            case "TRAM": case "LIGHT_RAIL": case "FUNICULAR": case "CABLE_CAR": case "AERIAL_LIFT":return 1;
            case "SUBWAY": case "METRO": return 2;
            case "SUBURBAN_RAIL": case "REGIONAL_FAST_RAIL":
            case "REGIONAL": case "EXPRESS": case "SUBURBAN": case "REGIONAL_RAIL":
            case "LONG_DISTANCE": case "HIGHSPEED_RAIL": case "RAIL": case "NIGHT_RAIL":return 3;
            case "FERRY": case "SHIP":return 4;
            default:return -1;
        }
    }
    static String encode(String text) throws UnsupportedEncodingException {
        return URLEncoder.encode(text,"UTF-8").replace("+","%20");
    }
    static Object fetch(String url) throws Exception {
        return fetch(url, 6000, 10000);
    }

    static Object fetch(String url, int connectTimeout, int readTimeout) throws Exception {
        HttpURLConnection c=(HttpURLConnection)new URL(url).openConnection();
        c.setRequestProperty("User-Agent",UA);
        c.setRequestProperty("Accept","application/json");
        c.setConnectTimeout(connectTimeout); c.setReadTimeout(readTimeout); c.setUseCaches(false);
        try(InputStream input=c.getInputStream(); ByteArrayOutputStream data=new ByteArrayOutputStream()) {
            byte[] buf=new byte[16384];
            int n;
            while((n=input.read(buf))!=-1) {
                if(Thread.currentThread().isInterrupted() || data.size()+n>12000000) throw new IOException("Cancelled or too large");
                data.write(buf,0,n);
            }
            return new JSONTokener(data.toString(StandardCharsets.UTF_8.name())).nextValue();
        } finally { c.disconnect(); }
    }

    private long retryAt;
    Batch load(Geo nw,Geo se) throws Exception {
        if(!nw.toward(se,0.5).berlin()) return europe(nw,se);
        boolean backup=System.currentTimeMillis()<retryAt;
        try {
            return berlin(nw,se,backup?VBB:BVG);
        } catch(Exception e) {
            if(Thread.currentThread().isInterrupted()) throw e;
            Batch result=berlin(nw,se,backup?BVG:VBB);
            retryAt=backup?0:System.currentTimeMillis()+90000;
            return result;
        }
    }
    private Batch berlin(Geo nw,Geo se,String base) throws Exception {
        Object raw=fetch(base+"radar?north="+nw.lat()+"&west="+nw.lon()+"&south="+se.lat()+"&east="+se.lon()
                +"&results=160&duration=30&frames=0&polylines=false&language=en&pretty=false");
        return parseBerlin(raw,base,nw,se);
    }
    static Batch parseBerlin(Object raw,String base,Geo nw,Geo se) throws Exception {
        Batch batch=new Batch(base.equals(BVG)?"Live BVG":"Live VBB");
        if(raw instanceof JSONArray && ((JSONArray)raw).length()==0) return batch;
        JSONObject obj=(JSONObject)raw;
        long age=System.currentTimeMillis()/1000-obj.optLong("realtimeDataUpdatedAt",System.currentTimeMillis()/1000);
        if(age>300 || age< -60) throw new IOException("Stale feed");
        JSONArray list=obj.getJSONArray("movements");
        int decoded=0;
        for(int i=0;i<list.length();i++) {
            JSONObject m=list.optJSONObject(i);
            if(m==null) continue;
            JSONObject l=m.optJSONObject("line"), loc=m.optJSONObject("location");
            if(l==null || loc==null || loc.isNull("latitude") || loc.isNull("longitude") || m.isNull("tripId")) continue;
            Geo fix=Geo.at(loc.getDouble("latitude"),loc.getDouble("longitude"));
            decoded++;
            int type=mode(l.optString("product"));
            if(type<0 || fix.x<nw.x || fix.x>se.x || fix.y<nw.y || fix.y>se.y) continue;
            String detail=m.optString("direction","");
            JSONArray stops=m.optJSONArray("nextStopovers");
            if(stops!=null && stops.optJSONObject(0)!=null) {
                JSONObject next=stops.optJSONObject(0).optJSONObject("stop");
                if(next!=null) detail+="\nNext · "+next.optString("name","");
            }
            Ride ride = new Ride(base+m.getString("tripId"),l.optString("name",MODES[type]),detail,
                    type,fix,geometry(m.optJSONObject("polyline")),0,0);
            ride.service.include(m);
            if (stops != null && stops.optJSONObject(0) != null) ride.service.include(stops.optJSONObject(0));
            batch.rides.add(ride);
        }
        if(decoded==0 && list.length()>0) throw new IOException("Missing positions");
        return batch;
    }
    static Geo.Path geometry(JSONObject poly) {
        JSONArray features=poly==null?null:poly.optJSONArray("features");
        if(features==null) return null;
        List<Geo> points=new ArrayList<>();
        for(int i=0;i<features.length();i++) {
            JSONObject f=features.optJSONObject(i);
            JSONObject g=f==null?null:f.optJSONObject("geometry");
            if(g!=null) coordinates(g.optJSONArray("coordinates"),points,0);
        }
        return points.size()<2?null:new Geo.Path(points.toArray(new Geo[0]));
    }
    private static void coordinates(JSONArray a,List<Geo> result,int depth) {
        if(a==null || depth>2) return;
        if(a.opt(0) instanceof Number && a.opt(1) instanceof Number)
            result.add(Geo.at(a.optDouble(1),a.optDouble(0)));
        else for(int i=0;i<a.length();i++) coordinates(a.optJSONArray(i),result,depth+1);
    }
    private Batch europe(Geo nw,Geo se) throws Exception {
        Instant now=Instant.now().truncatedTo(java.time.temporal.ChronoUnit.SECONDS), end=Instant.ofEpochSecond(((now.getEpochSecond()+150)/60)*60);
        JSONArray list=(JSONArray)fetch(EU+"map/trips?min="+se.lat()+","+nw.lon()+"&max="+nw.lat()+","+se.lon()
                +"&zoom=16&precision=5&startTime="+encode(now.toString())+"&endTime="+encode(end.toString()));
        return parseEurope(list,now);
    }
    static Batch parseEurope(JSONArray list,Instant now) throws Exception {
        Batch batch=new Batch("Estimated");
        for(int i=0;i<list.length();i++) {
            JSONObject s=list.getJSONObject(i);
            int type=mode(s.optString("mode"));
            if(type<0) continue;
            long a=Instant.parse(s.getString("departure")).toEpochMilli();
            long b=Instant.parse(s.getString("arrival")).toEpochMilli();
            if(b<=a || b<now.toEpochMilli()) continue;
            Geo.Path path;
            try { path=Geo.decode(s.optString("polyline",""),100000); }
            catch(IllegalArgumentException ex) { path=new Geo.Path(place(s.getJSONObject("from")),place(s.getJSONObject("to"))); }
            JSONArray trips=s.getJSONArray("trips");
            for(int j=0;j<trips.length();j++) {
                JSONObject t=trips.getJSONObject(j);
                batch.rides.add(new Ride(t.getString("tripId"),t.optString("displayName",MODES[type]),
                        "Next · "+s.getJSONObject("to").getString("name"),type,null,path,a,b));
            }
        }
        return batch;
    }
    static JSONObject tripService(Ride ride) throws Exception {
        if (ride.fix == null) {
            String id = ride.id.startsWith("eu:") ? ride.id.substring(3) : ride.id;
            return (JSONObject) fetch(EU + "trip?tripId=" + encode(id));
        }
        String base = ride.id.startsWith(BVG) ? BVG : VBB;
        if (!ride.id.startsWith(base)) return null;
        String id = encode(ride.id.substring(base.length()));
        JSONObject response = (JSONObject) fetch(base + "trips/" + id +
                "?stopovers=true&polyline=false&remarks=true&language=en");
        return response.getJSONObject("trip");
    }
    static Geo.Path tripShape(Ride ride) throws Exception {
        String base=ride.id.startsWith(BVG)?BVG:VBB;
        if(!ride.id.startsWith(base))return null;
        String id=encode(ride.id.substring(base.length()));
        JSONObject response=(JSONObject)fetch(base+"trips/"+id+"?stopovers=false&polyline=true&remarks=false&pretty=false");
        return geometry(response.getJSONObject("trip").optJSONObject("polyline"));
    }
    static Geo place(JSONObject p) throws JSONException { return Geo.at(p.getDouble("lat"),p.getDouble("lon")); }
}
