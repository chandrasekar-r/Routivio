package app.routivio;
import org.json.JSONObject;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.location.*;
import android.net.Uri;
import android.net.http.HttpResponseCache;
import android.os.*;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import java.io.File;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Consumer;

public final class MainActivity extends Activity implements LocationListener {
    static final int NAVY=0xff071123, PANEL=0xff15243b, LIME=0xffc2fa32;
    final Handler ui=new Handler(Looper.getMainLooper());
    final ExecutorService work=Executors.newFixedThreadPool(3);
    final ExecutorService radar=Executors.newSingleThreadExecutor();
    final Transit api=new Transit();
    private SavedTransit savedTransit;
    private TextView nextRideBanner;
    private Boards.Journey activeJourney;
    private final Runnable journeyClock = new Runnable() {
        @Override public void run() {
            updateNextRide();
            if (activeJourney != null) ui.postDelayed(this, 1000);
        }
    };
    LocationManager gps;
    TransitMap map;
    TextView title,status,weather;
    private Geo gpsStopsAnchor;
    private long gpsStopsRequestedAt;
    private Future<?> gpsStopsRequest;
    private int gpsStopsGeneration;

    private void loadGpsStops(Geo fix) {
        if (!active || !fix.validTransitPoint()) return;
        long now = SystemClock.elapsedRealtime();
        if (gpsStopsAnchor != null && gpsStopsAnchor.meters(fix) < 300
                && now - gpsStopsRequestedAt < 120000) return;
        if (gpsStopsAnchor != null && gpsStopsAnchor.meters(fix) >= 300) map.showGpsStops(Collections.emptyList());
        gpsStopsAnchor = fix;
        gpsStopsRequestedAt = now;
        int request = ++gpsStopsGeneration;
        if (gpsStopsRequest != null) gpsStopsRequest.cancel(true);
        gpsStopsRequest = work.submit(() -> {
            try {
                List<Boards.Stop> stops = new ArrayList<>(Boards.stops(fix, getAssets()::open));
                stops.sort(Comparator.comparingDouble(stop -> fix.meters(stop.place)));
                List<Boards.Stop> nearest = stops.subList(0, Math.min(12, stops.size()));
                ui.post(() -> {
                    if (active && request == gpsStopsGeneration) map.showGpsStops(nearest);
                });
                int lookedUp = 0;
                for (Boards.Stop stop : nearest) {
                    if (Thread.currentThread().isInterrupted() || lookedUp == 4) break;
                    if (!stop.berlin || !stop.servesBus || fix.meters(stop.place) > 650) continue;
                    lookedUp++;
                    try {
                        List<Geo> points = Boards.busBoardingPoints(stop.id);
                        if (points.size() > 1) ui.post(() -> {
                            if (active && request == gpsStopsGeneration) map.showBoardingPoints(stop, points);
                        });
                    } catch (Exception unavailable) {
                        // Keep the stop marker if VBB cannot return its boarding points.
                    }
                }
            } catch (Exception failure) {
                ui.post(() -> {
                    if (active && request == gpsStopsGeneration) gpsStopsRequestedAt -= 90000;
                });
            }
        });
    }

    boolean followGPS=true;
    private boolean active;
    private final Map<String,Long> shapeRetry=new HashMap<>();
    private int shapeRequests;
    private void loadShape(Transit.Ride ride){
        if(ride.fix==null || ride.path!=null || map.shapes.get(ride.id)!=null || shapeRequests>=2)return;
        long now=SystemClock.elapsedRealtime();
        if(shapeRetry.getOrDefault(ride.id,0L)>now)return;
        shapeRetry.entrySet().removeIf(entry->entry.getValue()<now);
        shapeRetry.put(ride.id,now+60000);
        shapeRequests++;
        work.execute(()->{
            try {
                Geo.Path path=Transit.tripShape(ride);
                if(path!=null)ui.post(()->{map.shapes.put(ride.id,path);if(ride.id.equals(map.followId))map.route=path;map.invalidate();});
            } catch(Exception ignored) {
                // A missing shape should never block the next position report.
            } finally {ui.post(()->shapeRequests--);}
        });
    }
    private String source="Connecting";
    private int shown, generation, areaGeneration;
    private Geo lastArea;
    private Future<?> pending;
    private final Runnable refresh=this::refresh;
    private final Runnable local=this::local;
    private long lastEuropeanLoad;
    private Geo lastEuropeanCenter;
    private double lastEuropeanZoom;

    private static final int SEARCH_LOCAL_LIMIT=4, SEARCH_GEOCODER_LIMIT=8;
    private static final long SEARCH_DEBOUNCE_MS=250, SEARCH_CACHE_TTL_MS=10*60*1000L;
    private final SearchCache<String,List<SearchResult>> searchCache=new SearchCache<>(48,SEARCH_CACHE_TTL_MS);
    private SearchIndex searchIndex;
    private SearchUi searchUi;

    private int dp(int n){return Math.round(getResources().getDisplayMetrics().density*n);}
    private LinearLayout row(){LinearLayout r=new LinearLayout(this);r.setGravity(Gravity.CENTER_VERTICAL);return r;}
    private TextView label(String name,int size,int color){
        TextView v=new TextView(this);v.setText(name);v.setTextSize(size);v.setTextColor(color);
        v.setTypeface(Typeface.DEFAULT_BOLD);v.setSingleLine();v.setEllipsize(android.text.TextUtils.TruncateAt.END);
        return v;
    }
    private TextView button(String text,int bg,Runnable onClick){
        TextView v=label(text,15,bg==LIME?NAVY:Color.WHITE);
        GradientDrawable shape=new GradientDrawable();shape.setColor(bg);shape.setCornerRadius(dp(16));
        v.setBackground(shape);v.setGravity(Gravity.CENTER);v.setPadding(dp(9),0,dp(9),0);
        v.setMinHeight(dp(48));v.setFocusable(true);v.setOnClickListener(t->onClick.run());
        return v;
    }
    private void cell(LinearLayout parent,View child,float weight){
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,-2,weight);
        lp.setMargins(dp(3),dp(3),dp(3),dp(3));parent.addView(child,lp);
    }
    private void toast(String message){Toast.makeText(this,message,Toast.LENGTH_SHORT).show();}
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        savedTransit = new SavedTransit(this);
        try {
            if(HttpResponseCache.getInstalled()==null)
                HttpResponseCache.install(new File(getCacheDir(),"tiles"),64L*1024*1024);
        } catch(Exception ignored){}
        gps=(LocationManager)getSystemService(LOCATION_SERVICE);
        LinearLayout root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setBackgroundColor(NAVY);
        LinearLayout top=row();top.setPadding(dp(14),dp(9),dp(12),dp(9));
        ImageView mark=new ImageView(this);mark.setImageResource(R.drawable.routivio);top.addView(mark,dp(45),dp(45));
        LinearLayout info=new LinearLayout(this);info.setOrientation(LinearLayout.VERTICAL);info.setPadding(dp(9),0,0,0);
        title=label("Routivio",20,Color.WHITE);status=label("Connecting",12,LIME);
        info.addView(title);info.addView(status);info.setOnClickListener(v->viewport());cell(top,info,1);
        weather=button("···",PANEL,this::local);weather.setContentDescription("Weather at map center");top.addView(weather);
        root.addView(top,-1,-2);
        FrameLayout surface=new FrameLayout(this);
        map=new TransitMap(this);
        if(state!=null){
            map.center=new Geo(state.getDouble("x"),state.getDouble("y"));map.zoom=state.getDouble("z");
            followGPS=state.getBoolean("gps");map.mask=state.getInt("mask");
        }
        map.tilted=getPreferences(0).getBoolean("tilted",true);
        if(state!=null)map.bearing=state.getDouble("bearing");
        map.animate=getPreferences(0).getBoolean("animate",true);
        surface.addView(map,-1,-1);
        LinearLayout controls=new LinearLayout(this);controls.setOrientation(LinearLayout.VERTICAL);
        TextView tilt=button(map.tilted?"2D":"3D",PANEL,()->{});
        tilt.setOnClickListener(v->{
            map.tilted=!map.tilted;
            map.bearing=0;
            getPreferences(0).edit().putBoolean("tilted",map.tilted).apply();
            tilt.setText(map.tilted?"2D":"3D");
            map.invalidate();viewport();
        });
        controls.addView(tilt,dp(52),dp(48));
        controls.addView(button("+",PANEL,()->map.zoomBy(1)),dp(48),dp(48));
        controls.addView(button("−",PANEL,()->map.zoomBy(-1)),dp(48),dp(48));
        controls.addView(button("GPS",LIME,this::locate),dp(52),dp(52));
        FrameLayout.LayoutParams tools=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.END);
        tools.setMargins(0,0,dp(12),dp(55));surface.addView(controls,tools);
        TextView credits=label("© OpenStreetMap contributors · Transitous sources\nOpenFreeMap · © OpenMapTiles",10,Color.WHITE);
        credits.setSingleLine(false);credits.setMaxLines(2);
        credits.setBackgroundColor(0xe6071123);credits.setPadding(dp(9),dp(7),dp(9),dp(7));
        credits.setOnClickListener(v->about());
        surface.addView(credits,new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.START));
        root.addView(surface,new LinearLayout.LayoutParams(-1,0,1));
        LinearLayout bottom=new LinearLayout(this);bottom.setOrientation(LinearLayout.VERTICAL);
        bottom.setPadding(dp(9),dp(7),dp(9),dp(10));
        LinearLayout search=row();cell(search,button("Where to?",LIME,this::search),3);
        cell(search,button("Nearby",PANEL,this::nearby),1.6f);bottom.addView(search);
        LinearLayout tabs=row();
        cell(tabs,button("Lines",PANEL,this::lines),1);cell(tabs,button("Modes",PANEL,this::modes),1);
        cell(tabs,button("Settings",PANEL,this::settings),1.25f);bottom.addView(tabs);
        nextRideBanner = new TextView(this);
        nextRideBanner.setPadding(dp(12), dp(6), dp(12), dp(6));
        nextRideBanner.setTextColor(LIME);
        nextRideBanner.setVisibility(View.GONE);
        nextRideBanner.setOnClickListener(v -> {
            if (!map.centerOnNextRide()) toast("Matching vehicle is outside the live view");
        });
        bottom.addView(nextRideBanner, 0);
        root.addView(bottom,-1,-2);setContentView(root);
        if(state==null && !hasLocation())requestPermissions(new String[]{Manifest.permission.ACCESS_COARSE_LOCATION,Manifest.permission.ACCESS_FINE_LOCATION},1);
        if (state == null) openWidgetStop(getIntent());
    }
    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        openWidgetStop(intent);
    }
    private void openWidgetStop(Intent intent) {
        String id = intent.getStringExtra(DepartureWidget.STOP);
        if (id == null) return;
        for (Boards.Stop stop : savedTransit.stops()) {
            if (stop.id.equals(id)) { showBoard(stop); return; }
        }
    }
    @Override protected void onSaveInstanceState(Bundle b) {
        super.onSaveInstanceState(b);b.putDouble("x",map.center.x);b.putDouble("y",map.center.y);
        b.putDouble("bearing",map.bearing);b.putDouble("z",map.zoom);b.putBoolean("gps",followGPS);b.putInt("mask",map.mask);
    }
    @Override protected void onStart(){super.onStart();active=true;subscribe();viewport();ui.post(journeyClock);}
    @Override protected void onStop(){
        ui.removeCallbacks(journeyClock);
        ++gpsStopsGeneration;
        if (gpsStopsRequest != null) gpsStopsRequest.cancel(true);
        gpsStopsRequestedAt = -120000;
        active=false;generation++;areaGeneration++;lastArea=null;
        ui.removeCallbacks(refresh);ui.removeCallbacks(local);
        if(pending!=null)pending.cancel(true);
        if(searchUi!=null)searchUi.dismiss();
        gps.removeUpdates(this);super.onStop();
    }
    @Override protected void onDestroy(){if(searchUi!=null)searchUi.dismiss();map.shutdown();work.shutdownNow();radar.shutdownNow();super.onDestroy();}
    private boolean hasLocation(){return checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)==PackageManager.PERMISSION_GRANTED;}
    private void subscribe(){
        if(!active || !hasLocation())return;
        Location latest=null;
        for(String provider:new String[]{LocationManager.NETWORK_PROVIDER,LocationManager.GPS_PROVIDER}) {
            try {
                if(!gps.isProviderEnabled(provider))continue;
                gps.requestLocationUpdates(provider,4000,10,this);
                Location l=gps.getLastKnownLocation(provider);
                if(l!=null && (latest==null || l.getTime()>latest.getTime()))latest=l;
            } catch(SecurityException|IllegalArgumentException ignored){}
        }
        if(latest!=null && System.currentTimeMillis()-latest.getTime()<300000)onLocationChanged(latest);
    }
    private void locate(){
        followGPS=true;map.followId=null;
        if(!hasLocation())requestPermissions(new String[]{Manifest.permission.ACCESS_COARSE_LOCATION,Manifest.permission.ACCESS_FINE_LOCATION},1);
        else if(map.gps!=null){map.go(map.gps);followGPS=true;loadGpsStops(map.gps);}
        else {subscribe();toast("Waiting for location");}
    }
    @Override public void onRequestPermissionsResult(int code,String[] permissions,int[] results){
        super.onRequestPermissionsResult(code,permissions,results);
        if(hasLocation())subscribe();else toast("Browse the map without GPS");
    }
    @Override public void onLocationChanged(Location location){
        if(!active)return;
        map.gps=Geo.at(location.getLatitude(),location.getLongitude());
        if (followGPS) {
            loadGpsStops(map.gps);
            if (map.center.meters(map.gps) > 15) { map.center=map.gps; viewport(); }
        }
        map.invalidate();
    }
    @Override public void onStatusChanged(String provider,int s,Bundle b){}
    @Override public void onProviderEnabled(String provider){}
    @Override public void onProviderDisabled(String provider){}

    void count(int n){shown=n;status.setText(getString(R.string.status,source,n));}
    void followViewport(){
        if(!active || map.followId==null)return;
        // A tracking camera must not cancel an in-flight radar request.
        if(lastArea==null || lastArea.meters(map.center)>900)local();
        if(source.equals("Estimated") && lastEuropeanCenter!=null &&
                lastEuropeanCenter.meters(map.center)>300 && SystemClock.elapsedRealtime()-lastEuropeanLoad>15000
                && (pending==null || pending.isDone()))viewport();
    }
    void viewport(){
        if(!active || map.getHeight()==0)return;
        generation++;
        ui.removeCallbacks(refresh);
        if(pending!=null)pending.cancel(true);
        if(lastArea==null || lastArea.meters(map.center)>900) {
            areaGeneration++;
            ui.removeCallbacks(local);
            ui.postDelayed(local,750);
        }
        if(!map.center.validTransitPoint() || map.zoom<13 || map.corner(1).lat()<map.corner(-1).lat()-.12){
            map.clear();source=map.center.validTransitPoint()?"Zoom in for transit":"Outside map bounds";count(0);return;
        }
        if(!map.center.berlin() && lastEuropeanCenter!=null && map.zoom==lastEuropeanZoom
                && lastEuropeanCenter.meters(map.center)<40 && SystemClock.elapsedRealtime()-lastEuropeanLoad<75000
                && source.equals("Estimated")){
            ui.postDelayed(refresh,75000-(SystemClock.elapsedRealtime()-lastEuropeanLoad));return;
        }
        source="Updating";count(shown);ui.postDelayed(refresh,600);
    }
    private void refresh(){
        if(!active)return;
        final int request=generation;
        Geo nw=map.corner(-1),se=map.corner(1);
        pending=radar.submit(()->{
            try {
                Transit.Batch updates=api.load(nw,se);
                ui.post(()->{
                    if(!active || generation!=request)return;
                    source=updates.label;
                    map.accept(updates);count(shown);
                    for(Transit.Ride ride:updates.rides)if(ride.id.equals(map.followId))loadShape(ride);
                    for(Transit.Ride ride:updates.rides)if(ride.mode==0)loadShape(ride);
                    boolean eu=source.equals("Estimated");
                    if(eu){lastEuropeanCenter=map.center;lastEuropeanLoad=SystemClock.elapsedRealtime();lastEuropeanZoom=map.zoom;}
                    ui.postDelayed(refresh,eu?75000:5000);
                });
            }catch(Exception e){
                ui.post(()->{
                    if(!active || generation!=request)return;
                    source=shown==0?"Offline · retrying":"Last known";count(shown);
                    ui.postDelayed(refresh,12000);
                });
            }
        });
    }
    private void local(){
        Geo q=map.center;
        int key=++areaGeneration;
        lastArea=q;weather.setText("···");title.setText(q.berlin()?"Berlin":"Routivio");
        work.execute(()->{
            try{
                List<Address> matches=new Geocoder(this).getFromLocation(q.lat(),q.lon(),1);
                if(matches==null || matches.isEmpty())return;
                Address a=matches.get(0);
                String name=a.getLocality()!=null?a.getLocality():a.getAdminArea();
                if(name!=null)ui.post(()->{if(key==areaGeneration)title.setText(name);});
            }catch(Exception ignored){}
        });
        work.execute(()->{
            try{
                String url=String.format(Locale.ROOT,"https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f&current=temperature_2m",q.lat(),q.lon());
                long t=Math.round(((JSONObject)Transit.fetch(url)).getJSONObject("current").getDouble("temperature_2m"));
                ui.post(()->{if(key==areaGeneration)weather.setText(getString(R.string.degrees,t));});
            }catch(Exception ignored){}
        });
    }
    private void settings(){
        String[] options={map.animate?"Pause animation":"Animate vehicles","Clear route and filters","About & sources"};
        choose("Map settings",Arrays.asList(options),i->{
            if(i==0){map.animate=!map.animate;getPreferences(0).edit().putBoolean("animate",map.animate).apply();}
            if(i==1){map.mask=31;map.lineFilter=null;map.route=null;map.followId=null;}
            if(i==2)about();
            map.invalidate();
        });
    }
    private void about(){
        String[] urls={"https://www.openstreetmap.org/copyright","https://transitous.org/sources/","https://v6.bvg.transport.rest/",
                "https://v6.vbb.transport.rest/","https://open-meteo.com/","https://github.com/chandrasekar-r/Routivio",
                "https://openfreemap.org/","https://www.openmaptiles.org/"};
        choose("Routivio · Data and credits",Arrays.asList("© OpenStreetMap contributors","Transitous sources","BVG via transport.rest",
                "VBB via transport.rest","Weather by Open-Meteo","Source and privacy","OpenFreeMap","© OpenMapTiles"),i->{
            try{startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(urls[i])));}
            catch(ActivityNotFoundException e){toast(urls[i]);}
        });
    }
    private void shareTransit(String kind, String id) {
        Uri url = Uri.parse("https://routivio.rclabs.in/").buildUpon()
                .appendQueryParameter("view", kind).appendQueryParameter("id", id).build();
        Intent share = new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url.toString());
        startActivity(Intent.createChooser(share, "Share transit link"));
    }

    void showVehicle(Transit.Ride r){
        String base = r.detail + "\n" + source;
        String notes = r.service.display(true);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(r.line+" · "+Transit.MODES[r.mode])
                .setMessage(notes.isEmpty() ? base : base + "\n\n" + notes)
                .setPositiveButton("Follow",(d,i)->{map.follow(r);loadShape(r);})
                .setNeutralButton("Only this line",(d,i)->{map.lineFilter=r.line;map.invalidate();})
                .setNegativeButton("Share", (d, i) -> {
                    String id = r.id.startsWith(Transit.BVG) ? "bvg:" + r.id.substring(Transit.BVG.length()) :
                            r.id.startsWith(Transit.VBB) ? r.id.substring(Transit.VBB.length()) :
                            r.fix == null && !r.id.startsWith("eu:") ? "eu:" + r.id : r.id;
                    shareTransit(r.fix == null ? "trip" : "vehicle", id);
                }).show();
        if (r.fix != null && !r.id.startsWith(Transit.BVG) && !r.id.startsWith(Transit.VBB)) return;
        work.execute(() -> {
            try {
                org.json.JSONObject trip = Transit.tripService(r);
                if (trip == null) return;
                Transit.ServiceInfo info = new Transit.ServiceInfo();
                info.include(trip);
                if (info.occupancy == null) info.occupancy = r.service.occupancy;
                info.notices.addAll(r.service.notices);
                boolean cancelled = trip.optBoolean("cancelled");
                String detail = info.display(!cancelled);
                List<String> stops = Boards.tripStops(trip, r.fix == null);
                String stopList = stops.isEmpty() ? "" : "\n\nTrip stops\n" + String.join("\n", stops);
                ui.post(() -> {
                    if (!dialog.isShowing()) return;
                    dialog.setMessage(base + (cancelled ? "\nTrip cancelled" : "")
                            + (detail.isEmpty() ? "" : "\n\n" + detail) + stopList);
                    if (cancelled) dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(false);
                });
            } catch (Exception ignored) {
                // Keep the radar details visible when trip data is unavailable.
            }
        });
    }
    private void lines(){
        Map<String, Set<String>> noticesByLine = new TreeMap<>();
        for (Transit.Ride ride : map.current()) {
            noticesByLine.computeIfAbsent(ride.line, key -> new LinkedHashSet<>()).addAll(ride.service.notices);
        }
        Set<String> saved = savedTransit.lines();
        List<String> names = new ArrayList<>(new TreeSet<>(saved));
        for (String line : noticesByLine.keySet()) if (!saved.contains(line)) names.add(line);
        List<String> labels = new ArrayList<>();
        labels.add("All lines");
        for (String name : names) {
            Set<String> notices = noticesByLine.getOrDefault(name, Collections.emptySet());
            String label = (saved.contains(name) ? "★ " : "") + name;
            labels.add(notices.isEmpty() ? label : label + "\n" + String.join("\n", notices));
        }
        choose("Visible lines", labels, i -> {
            if (i == 0) { showLine(null); return; }
            String name = names.get(i - 1);
            new AlertDialog.Builder(this).setTitle(name)
                    .setPositiveButton("Show line", (d, j) -> showLine(name))
                    .setNeutralButton(saved.contains(name) ? "Remove saved line" : "Save line",
                            (d, j) -> { savedTransit.toggleLine(name); lines(); })
                    .setNegativeButton("Close", null).show();
        });
    }

    private void showLine(String line) {
        map.lineFilter = line;
        map.followId = null;
        map.invalidate();
    }

    private void modes(){
        boolean[] state=new boolean[Transit.MODES.length];
        for(int i=0;i<state.length;i++)state[i]=(map.mask & (1<<i))!=0;
        new AlertDialog.Builder(this).setTitle("Transport modes").setMultiChoiceItems(Transit.MODES,state,
                (d,i,on)->{map.mask=on?map.mask|(1<<i):map.mask&~(1<<i);map.invalidate();})
                .setPositiveButton("Done",null).show();
    }
    private void choose(String name,List<String> items,Consumer<Integer> pick){
        if(items.isEmpty()){toast("No results for this area");return;}
        new AlertDialog.Builder(this).setTitle(name).setItems(items.toArray(new String[0]),(d,i)->pick.accept(i))
                .setNegativeButton("Close",null).show();
    }
    private <T> void load(String title,Callable<T> read,Consumer<T> show){
        AlertDialog loading=new AlertDialog.Builder(this).setMessage(title).setNegativeButton("Cancel",null).show();
        work.execute(()->{
            try {
                T result=read.call();
                ui.post(()->{if(active && loading.isShowing()){loading.dismiss();show.accept(result);}});
            }catch(Exception e){
                ui.post(()->{if(active && loading.isShowing()){loading.dismiss();toast("Could not load results. Try again.");}});
            }
        });
    }
    private void search(){
        if(searchUi!=null)searchUi.dismiss();
        searchUi=new SearchUi();
        searchUi.show();
    }
    private SearchIndex placeIndex(){
        if(searchIndex!=null)return searchIndex;
        SearchIndex index=new SearchIndex();
        for(String file:new String[]{"places.tsv","Stops/links.tsv"}){
            try(java.io.BufferedReader reader=new java.io.BufferedReader(
                    new java.io.InputStreamReader(getAssets().open(file),java.nio.charset.StandardCharsets.UTF_8))){
                String row;
                while((row=reader.readLine())!=null)index.add(row);
            }catch(java.io.IOException ignored){}
        }
        searchIndex=index;
        return index;
    }
    /** Bounds for Geocoder viewport bias; null when the current view is not a useful region. */
    private double[] searchBounds(){
        if(map.getWidth()<=0 || map.getHeight()<=0 || !map.center.validTransitPoint())return null;
        Geo nw=map.corner(-1),se=map.corner(1);
        double llLat=se.lat(),llLon=nw.lon(),urLat=nw.lat(),urLon=se.lon();
        if(!(urLat>llLat) || !(urLon>llLon))return null;
        if(urLat-llLat>90 || urLon-llLon>180)return null;
        return new double[]{llLat,llLon,urLat,urLon};
    }
    private void explore(){
        SearchIndex index=placeIndex();
        List<String> names=index.groups();
        if(names.isEmpty()){toast("City list unavailable");return;}
        choose("Explore cities · coverage varies",names,i->{
            String group=names.get(i);
            List<SearchIndex.Place> places=new ArrayList<>(index.group(group));
            places.sort(Comparator.comparing(row->row.region));
            List<String> labels=new ArrayList<>();
            for(SearchIndex.Place place:places)labels.add(place.label());
            choose(group,labels,j->map.go(Geo.at(places.get(j).lat,places.get(j).lon)));
        });
    }
    private static final class SearchRow {
        static final int HEADER=0, RESULT=1, NOTE=2, LOADING=3;
        final int kind;
        final String text;
        final SearchResult result;
        private SearchRow(int kind,String text,SearchResult result){this.kind=kind;this.text=text;this.result=result;}
        static SearchRow header(String text){return new SearchRow(HEADER,text,null);}
        static SearchRow note(String text){return new SearchRow(NOTE,text,null);}
        static SearchRow result(SearchResult result){return new SearchRow(RESULT,null,result);}
        static SearchRow loading(){return new SearchRow(LOADING,null,null);}
    }
    private final class SearchAdapter extends BaseAdapter {
        final List<SearchRow> rows=new ArrayList<>();
        @Override public int getCount(){return rows.size();}
        @Override public Object getItem(int position){return rows.get(position);}
        @Override public long getItemId(int position){return position;}
        @Override public int getViewTypeCount(){return 4;}
        @Override public int getItemViewType(int position){return rows.get(position).kind;}
        @Override public boolean areAllItemsEnabled(){return false;}
        @Override public boolean isEnabled(int position){return rows.get(position).kind==SearchRow.RESULT;}
        @Override public View getView(int position,View convertView,ViewGroup parent){
            SearchRow row=rows.get(position);
            if(row.kind==SearchRow.HEADER){
                TextView header=label(row.text.toUpperCase(Locale.ROOT),11,LIME);
                header.setLetterSpacing(.08f);
                header.setPadding(dp(14),dp(12),dp(14),dp(4));
                return header;
            }
            if(row.kind==SearchRow.RESULT){
                LinearLayout box=new LinearLayout(MainActivity.this);
                box.setOrientation(LinearLayout.VERTICAL);
                box.setPadding(dp(14),dp(9),dp(14),dp(9));
                box.addView(label(row.result.name,16,Color.WHITE));
                if(row.result.detail!=null && !row.result.detail.isEmpty()){
                    TextView detail=label(row.result.detail,12,0xff9aaec5);
                    detail.setTypeface(Typeface.DEFAULT);
                    box.addView(detail);
                }
                return box;
            }
            if(row.kind==SearchRow.LOADING){
                LinearLayout box=row();
                box.setPadding(dp(14),dp(8),dp(14),dp(8));
                ProgressBar spinner=new ProgressBar(MainActivity.this,null,android.R.attr.progressBarStyleSmall);
                spinner.setIndeterminateTintList(ColorStateList.valueOf(LIME));
                LinearLayout.LayoutParams size=new LinearLayout.LayoutParams(dp(18),dp(18));
                size.setMargins(0,0,dp(10),0);
                box.addView(spinner,size);
                TextView note=label("Searching nearby…",13,0xff9aaec5);
                note.setTypeface(Typeface.DEFAULT);
                box.addView(note);
                return box;
            }
            TextView note=label(row.text,13,0xff9aaec5);
            note.setTypeface(Typeface.DEFAULT);
            note.setSingleLine(false);
            note.setMaxLines(2);
            note.setPadding(dp(14),dp(10),dp(14),dp(10));
            return note;
        }
    }
    /** As-you-type search dialog: local city rows first, debounced Geocoder rows after. */
    private final class SearchUi {
        final Dialog dialog;
        final EditText input;
        final ListView list;
        final SearchAdapter adapter=new SearchAdapter();
        final Map<String,Long> inFlight=new HashMap<>();
        long queryGeneration;
        String query="", key="";
        Runnable debounce;
        List<SearchResult> locals=Collections.emptyList();
        List<SearchResult> remote;
        boolean pending, failed, closed;

        SearchUi(){
            dialog=new Dialog(MainActivity.this);
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
            FrameLayout wrapper=new FrameLayout(MainActivity.this);
            wrapper.setPadding(dp(10),dp(10),dp(10),dp(10));
            LinearLayout panel=new LinearLayout(MainActivity.this);
            panel.setOrientation(LinearLayout.VERTICAL);
            GradientDrawable panelBg=new GradientDrawable();
            panelBg.setColor(PANEL);
            panelBg.setCornerRadius(dp(18));
            panelBg.setStroke(dp(1),0xff2b405c);
            panel.setBackground(panelBg);
            panel.setPadding(dp(8),dp(8),dp(8),dp(6));

            input=new EditText(MainActivity.this);
            input.setSingleLine(true);
            input.setHint("Address, station or city");
            input.setHintTextColor(0xff8ea1ba);
            input.setTextColor(Color.WHITE);
            input.setTextSize(17);
            input.setPadding(dp(14),dp(12),dp(14),dp(12));
            GradientDrawable field=new GradientDrawable();
            field.setColor(NAVY);
            field.setCornerRadius(dp(14));
            input.setBackground(field);
            input.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
            input.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
            panel.addView(input,new LinearLayout.LayoutParams(-1,-2));

            list=new ListView(MainActivity.this);
            list.setDivider(null);
            list.setDividerHeight(0);
            list.setAdapter(adapter);
            list.setItemsCanFocus(false);
            panel.addView(list,new LinearLayout.LayoutParams(-1,dp(56)));
            list.setOnItemClickListener((parent,view,position,id)->{
                SearchRow row=adapter.rows.get(position);
                if(row.kind!=SearchRow.RESULT || row.result==null)return;
                SearchResult result=row.result;
                dialog.dismiss();
                destination(result.name,Geo.at(result.lat,result.lon));
            });

            LinearLayout footer=row();
            cell(footer,button("Explore cities",LIME,()->{dialog.dismiss();explore();}),1.7f);
            cell(footer,button("Close",PANEL,dialog::dismiss),1f);
            panel.addView(footer,new LinearLayout.LayoutParams(-1,-2));

            wrapper.addView(panel,new FrameLayout.LayoutParams(-1,-2));
            dialog.setContentView(wrapper,new ViewGroup.LayoutParams(-1,-2));
            dialog.setCanceledOnTouchOutside(true);
            dialog.setOnDismissListener(d->onDismissed());
            Window window=dialog.getWindow();
            if(window!=null){
                window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
                window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE
                        |WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
                int width=Math.min(getResources().getDisplayMetrics().widthPixels-dp(16),dp(560));
                window.setLayout(width,WindowManager.LayoutParams.WRAP_CONTENT);
                window.setGravity(Gravity.TOP|Gravity.CENTER_HORIZONTAL);
            }

            input.addTextChangedListener(new TextWatcher(){
                @Override public void beforeTextChanged(CharSequence s,int start,int count,int after){}
                @Override public void onTextChanged(CharSequence s,int start,int before,int count){}
                @Override public void afterTextChanged(Editable s){onQueryChanged(s.toString());}
            });
            input.setOnEditorActionListener((v,action,event)->{
                if(action==EditorInfo.IME_ACTION_SEARCH && debounce!=null){
                    Runnable run=debounce;
                    debounce=null;
                    ui.removeCallbacks(run);
                    run.run();
                    return true;
                }
                return action==EditorInfo.IME_ACTION_SEARCH;
            });
            rebuild();
        }

        void show(){
            dialog.show();
            input.requestFocus();
            input.postDelayed(()->{
                if(closed)return;
                InputMethodManager keyboard=(InputMethodManager)getSystemService(INPUT_METHOD_SERVICE);
                if(keyboard!=null)keyboard.showSoftInput(input,0);
            },120);
        }

        void dismiss(){
            if(dialog.isShowing())dialog.dismiss();
            else onDismissed();
        }

        void onDismissed(){
            if(closed)return;
            closed=true;
            queryGeneration++;
            if(debounce!=null){ui.removeCallbacks(debounce);debounce=null;}
            if(searchUi==this)searchUi=null;
        }

        void onQueryChanged(String raw){
            if(closed)return;
            long token=++queryGeneration;
            if(debounce!=null){ui.removeCallbacks(debounce);debounce=null;}
            query=raw==null?"":raw.trim();
            String normalized=SearchIndex.normalize(query);
            locals=normalized.isEmpty()?Collections.emptyList()
                    :placeIndex().search(query,SEARCH_LOCAL_LIMIT,map.center.validTransitPoint()?map.center:null);
            remote=null;pending=false;failed=false;
            if(normalized.length()<2){key="";rebuild();return;}
            key=SearchCache.key(query,map.center.lat(),map.center.lon());
            List<SearchResult> cached=searchCache.get(key);
            if(cached!=null){remote=cached;rebuild();return;}
            pending=true;
            rebuild();
            final String text=query, cacheKey=key;
            debounce=()->beginGeocode(token,text,cacheKey);
            ui.postDelayed(debounce,SEARCH_DEBOUNCE_MS);
        }

        void beginGeocode(long token,String text,String cacheKey){
            if(closed || token!=queryGeneration)return;
            debounce=null;
            List<SearchResult> cached=searchCache.get(cacheKey);
            if(cached!=null){pending=false;remote=cached;rebuild();return;}
            if(inFlight.containsKey(cacheKey)){inFlight.put(cacheKey,token);return;}
            inFlight.put(cacheKey,token);
            final double[] bounds=searchBounds();
            work.execute(()->{
                List<SearchResult> results=null;
                try{
                    Geocoder geocoder=new Geocoder(MainActivity.this);
                    List<Address> found=bounds!=null
                            ?geocoder.getFromLocationName(text,SEARCH_GEOCODER_LIMIT,bounds[0],bounds[1],bounds[2],bounds[3])
                            :geocoder.getFromLocationName(text,SEARCH_GEOCODER_LIMIT);
                    results=addressResults(found);
                }catch(Exception ignored){}
                final List<SearchResult> delivered=results;
                ui.post(()->finishGeocode(cacheKey,delivered));
            });
        }

        void finishGeocode(String cacheKey,List<SearchResult> results){
            Long wanted=inFlight.remove(cacheKey);
            if(results!=null)searchCache.put(cacheKey,results);
            if(closed || !dialog.isShowing())return;
            // Generation + key guard: a slow answer for an older query is cached but never shown.
            if(wanted==null || wanted.longValue()!=queryGeneration || !cacheKey.equals(key))return;
            pending=false;
            failed=results==null;
            remote=results;
            rebuild();
        }

        List<SearchResult> addressResults(List<Address> found){
            List<SearchResult> results=new ArrayList<>();
            if(found==null)return results;
            for(Address address:found){
                if(address==null)continue;
                String name=address.getAddressLine(0);
                if(name==null || name.trim().isEmpty())name=address.getFeatureName();
                if(name==null || name.trim().isEmpty())name=address.getLocality();
                if(name==null || name.trim().isEmpty())continue;
                name=name.trim();
                String detail=address.getLocality();
                if(detail==null || detail.trim().isEmpty())detail=address.getAdminArea();
                if(detail==null || detail.trim().isEmpty() || name.contains(detail.trim()))detail=address.getCountryName();
                if(detail!=null && (detail.trim().isEmpty() || name.contains(detail.trim())))detail=null;
                if(detail!=null)detail=detail.trim();
                results.add(new SearchResult(name,detail,address.getLatitude(),address.getLongitude()));
            }
            return results;
        }

        void rebuild(){
            if(closed)return;
            List<SearchRow> next=new ArrayList<>();
            if(SearchIndex.normalize(query).isEmpty()){
                next.add(SearchRow.note("Search a city or address"));
            }else{
                if(!locals.isEmpty()){
                    next.add(SearchRow.header("Cities"));
                    for(SearchResult result:locals)next.add(SearchRow.result(result));
                }
                if(SearchIndex.normalize(query).length()<2){
                    next.add(SearchRow.note(next.isEmpty()?"Keep typing to search addresses":"Keep typing for address results"));
                }else if(pending){
                    next.add(SearchRow.header("Places"));
                    next.add(SearchRow.loading());
                }else if(failed){
                    next.add(SearchRow.note("Address search unavailable. Check your connection and try again."));
                }else if(remote!=null && !remote.isEmpty()){
                    next.add(SearchRow.header("Places"));
                    for(SearchResult result:remote)next.add(SearchRow.result(result));
                }else if(remote!=null){
                    next.add(SearchRow.note(locals.isEmpty()?"No matches for “"+query+"”":"No matching addresses"));
                }
            }
            adapter.rows.clear();
            adapter.rows.addAll(next);
            adapter.notifyDataSetChanged();
            resizeList();
        }

        void resizeList(){
            int height=0;
            for(SearchRow row:adapter.rows){
                if(row.kind==SearchRow.HEADER)height+=dp(32);
                else if(row.kind==SearchRow.RESULT)height+=dp(54);
                else if(row.kind==SearchRow.LOADING)height+=dp(44);
                else height+=dp(56);
            }
            int max=Math.min(dp(330),getResources().getDisplayMetrics().heightPixels/2);
            height=Math.max(dp(56),Math.min(max,height+dp(2)));
            ViewGroup.LayoutParams params=list.getLayoutParams();
            if(params.height!=height){params.height=height;list.setLayoutParams(params);}
        }
    }
    private void destination(String name,Geo q){
        new AlertDialog.Builder(this).setTitle(name).setMessage("Show this place or plan a trip from the map center.")
                .setPositiveButton("Show map",(d,i)->map.go(q)).setNeutralButton("Directions",(d,i)->chooseDirections(q))
                .setNegativeButton("Close",null).show();
    }
    private void nearby(){
        List<Boards.Stop> saved = savedTransit.stops();
        if (saved.isEmpty()) { nearbyStops(); return; }
        List<String> names = new ArrayList<>();
        names.add("Find stops near map center");
        for (Boards.Stop stop : saved) names.add(stop.name);
        choose("Saved stops", names, i -> {
            if (i == 0) nearbyStops();
            else openStop(saved.get(i - 1));
        });
    }

    private void nearbyStops() {
        Geo center = map.center;
        if(!center.validTransitPoint()){toast("Choose a valid map area");return;}
        load("Finding nearby stops…", () -> Boards.stops(center, getAssets()::open), stops -> {
            List<String> names = new ArrayList<>();
            for (Boards.Stop stop : stops) names.add(stop.name + "  ·  " + stop.distance + " m");
            choose("Near map center", names, i -> openStop(stops.get(i)));
        });
    }

    void openStop(Boards.Stop s) {
                if(s.mapped!=null){
                    boolean gt=s.id.startsWith("local:freqGT"),ec=s.id.startsWith("local:freqEC"),airport=s.id.startsWith("local:air");
                    String credit=gt?"AhíViene · Municipalidad de Guatemala (DMU / DIGM)":ec?"Morlaco · Cuenca en Datos · noncommercial":
                            airport?"OurAirports":"OpenFreeMap · © OpenMapTiles · © OpenStreetMap contributors";
                    boolean operator=s.id.startsWith("osm:MT:") || s.id.startsWith("osm:SM:") || s.id.startsWith("osm:KZ:");
                    String url=s.id.startsWith("osm:MT:")?"https://www.publictransport.com.mt/routes-timetables-view-all-routes/":
                            s.id.startsWith("osm:SM:")?"https://www.aass.sm/site/home/trasporti/servizio-autobus/servizio-autobus-di-linea-e-scolastico/orari.html":
                            s.id.startsWith("osm:KZ:")?"https://cts.gov.kz/ru/":
                            gt?"https://ahiviene.vercel.app/datos":ec?"https://github.com/NezuSas/morlaco#licencia-de-los-datos":
                            airport?"https://ourairports.com/data/":"https://www.openstreetmap.org/copyright";
                    String detail=gt||ec?"Today's estimated service intervals · local time":"Mapped location";
                    new AlertDialog.Builder(this).setTitle(s.name)
                            .setMessage(detail+"\n"+s.mapped+"\n\nExact departures and live positions unavailable.\n"+credit)
                            .setPositiveButton("Show on map",(d,j)->map.showStop(s.place))
                            .setNeutralButton(operator?"Operator":"Source",(d,j)->{
                                try{startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(url)));}
                                catch(ActivityNotFoundException e){toast(url);}
                            })
                            .setNegativeButton("Close",null).show();
                    return;
                }
        showBoard(s);
    }

    private void showBoard(Boards.Stop stop) {
        boolean saved = savedTransit.hasStop(stop.id);
        LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setPadding(dp(20), 0, dp(20), dp(12));
        TextView departures = new TextView(this);
        departures.setText(R.string.board_loading);
        content.addView(departures);
        TextView lifts = new TextView(this);
        if (LiftOutages.supports(stop.id)) {
            lifts.setText(R.string.lift_loading);
            lifts.setPadding(0, dp(12), 0, 0);
            content.addView(lifts);
            TextView credit = new TextView(this);
            credit.setText(R.string.lift_credit);
            credit.setOnClickListener(v -> startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("https://brokenlifts.org/"))));
            content.addView(credit);
        }
        ScrollView scroll = new ScrollView(this);
        scroll.addView(content);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(stop.name).setView(scroll)
                .setPositiveButton("Show stop", (d, j) -> map.showStop(stop.place))
                .setNeutralButton(saved ? "Remove saved stop" : "Save stop", (d, j) -> {
                    savedTransit.toggleStop(stop);
                    DepartureWidget.refresh(this);
                    showBoard(stop);
                })
                .setNegativeButton("Close", null).show();
        Button share = new Button(this);
        share.setText(R.string.share_stop);
        share.setOnClickListener(v -> shareTransit("stop", stop.berlin ? stop.id : "eu:" + stop.id));
        content.addView(share, 0);
        if (saved) {
            Button widget = new Button(this);
            widget.setText(R.string.choose_widget_stop);
            widget.setOnClickListener(v -> {
                savedTransit.useForWidget(stop);
                DepartureWidget.refresh(this);
                toast("Widget stop set to " + stop.name);
            });
            content.addView(widget, 0);
        }
        work.execute(() -> {
            String message;
            try {
                org.json.JSONArray data = Boards.departureData(stop);
                savedTransit.cache(stop.id, data);
                List<String> rows = Boards.departureRows(data, stop.berlin, false);
                message = rows.isEmpty() ? "No upcoming departures" : String.join("\n\n", rows);
            } catch (Exception offline) {
                try {
                    org.json.JSONArray cached = savedTransit.cached(stop.id);
                    List<String> rows = cached == null ? Collections.emptyList() : Boards.departureRows(cached, stop.berlin, true);
                    message = rows.isEmpty() ? "Departures unavailable" :
                            "Last updated " + java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT)
                                    .format(new Date(savedTransit.cachedAt(stop.id))) + "\n\n" + String.join("\n\n", rows);
                } catch (Exception invalidCache) { message = "Departures unavailable"; }
            }
            String boardText = message;
            ui.post(() -> { if (dialog.isShowing()) departures.setText(boardText); });
        });
        if (LiftOutages.supports(stop.id)) work.execute(() -> {
            String message;
            try {
                List<String> outages = LiftOutages.forStop(stop.id);
                message = outages.isEmpty() ? "No lift outages reported for this stop" :
                        "Lift outages\n" + String.join("\n", outages);
            } catch (Exception failure) { message = "Lift status unavailable"; }
            String liftText = message;
            ui.post(() -> { if (dialog.isShowing()) lifts.setText(liftText); });
        });
    }

    private void chooseDirections(Geo to) {
        boolean berlin = map.center.berlin() && to.berlin();
        List<String> modes = new ArrayList<>(Arrays.asList("Transit", "Walk", "Drive"));
        if (berlin) modes.add("Step-free transit · avoid reported lift outages");
        choose("Directions from map center", modes, i -> {
            if (i == 0 || i == 3) { routes(to, i == 3); return; }
            Geo from = map.center;
            boolean driving = i == 2;
            load("Finding directions…", () -> Boards.direct(from, to, driving), journey ->
                    new AlertDialog.Builder(this).setTitle(driving ? "Driving directions" : "Walking directions")
                            .setMessage(journey.description)
                            .setPositiveButton("Show route", (dialog, button) -> showJourney(from, to, journey))
                            .setNegativeButton("Close", null).show());
        });
    }

    void clearNextRide() {
        activeJourney = null;
        ui.removeCallbacks(journeyClock);
        updateNextRide();
    }

    private void updateNextRide() {
        if (nextRideBanner == null) return;
        java.time.Instant now = java.time.Instant.now();
        Boards.RideLeg ride = activeJourney == null ? null : activeJourney.nextRide(now);
        map.setNextRide(ride == null ? null : ride.vehicleID);
        nextRideBanner.setVisibility(ride == null ? View.GONE : View.VISIBLE);
        if (ride == null) return;
        long remaining = Math.max(0, java.time.Duration.between(now, ride.departure).getSeconds());
        boolean matched = map.hasNextRide();
        String heading = getString(R.string.next_ride, ride.line, ride.station, (remaining + 59) / 60);
        String transfer = ride.transferMinutes == null ? "" : getString(R.string.transfer_window, ride.transferMinutes);
        String vehicle = getString(matched ? R.string.show_next_vehicle : R.string.awaiting_next_vehicle);
        nextRideBanner.setText(getString(R.string.next_ride_summary, heading, transfer, vehicle));
        nextRideBanner.setEnabled(matched);
    }

    private void showJourney(Geo from, Geo to, Boards.Journey journey) {
        map.go(from.toward(to, .5));
        map.route = journey.path;
        double ratio = Math.max(Math.abs(from.x - to.x) / map.getWidth(), Math.abs(from.y - to.y) / map.getHeight());
        map.zoom = Math.min(17, Math.max(5, Math.log(.72 / (256 * map.density * Math.max(1e-10, ratio))) / Math.log(2)));
        map.changed();
        activeJourney = journey.rides.isEmpty() ? null : journey;
        ui.removeCallbacks(journeyClock);
        ui.post(journeyClock);
    }

    private void routes(Geo to, boolean stepFree){
        Geo from=map.center;
        if(!from.validTransitPoint()||!to.validTransitPoint()){toast("Choose valid places");return;}
        load("Finding transit routes…",()->Boards.routes(from,to,stepFree),results->{
            List<String> descriptions=new ArrayList<>();
            for(Boards.Journey j:results)descriptions.add(j.description);
            choose(stepFree ? "Step-free routes · reported lift outages excluded" : "Transit from map center",descriptions,i->{
                showJourney(from, to, results.get(i));
            });
        });
    }
}
