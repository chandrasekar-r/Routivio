package app.routivio;
import org.json.JSONObject;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.location.*;
import android.net.Uri;
import android.net.http.HttpResponseCache;
import android.os.*;
import android.view.*;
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
    LocationManager gps;
    TransitMap map;
    TextView title,status,weather;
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
                if(path!=null)ui.post(()->{map.shapes.put(ride.id,path);if(ride.id.equals(map.followId))map.route=path;});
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
        root.addView(bottom,-1,-2);setContentView(root);
        if(state==null && !hasLocation())requestPermissions(new String[]{Manifest.permission.ACCESS_COARSE_LOCATION,Manifest.permission.ACCESS_FINE_LOCATION},1);
    }
    @Override protected void onSaveInstanceState(Bundle b) {
        super.onSaveInstanceState(b);b.putDouble("x",map.center.x);b.putDouble("y",map.center.y);
        b.putDouble("bearing",map.bearing);b.putDouble("z",map.zoom);b.putBoolean("gps",followGPS);b.putInt("mask",map.mask);
    }
    @Override protected void onStart(){super.onStart();active=true;subscribe();viewport();}
    @Override protected void onStop(){
        active=false;generation++;areaGeneration++;lastArea=null;
        ui.removeCallbacks(refresh);ui.removeCallbacks(local);
        if(pending!=null)pending.cancel(true);
        gps.removeUpdates(this);super.onStop();
    }
    @Override protected void onDestroy(){map.shutdown();work.shutdownNow();radar.shutdownNow();super.onDestroy();}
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
        else if(map.gps!=null){map.go(map.gps);followGPS=true;}
        else {subscribe();toast("Waiting for location");}
    }
    @Override public void onRequestPermissionsResult(int code,String[] permissions,int[] results){
        super.onRequestPermissionsResult(code,permissions,results);
        if(hasLocation())subscribe();else toast("Browse the map without GPS");
    }
    @Override public void onLocationChanged(Location location){
        if(!active)return;
        map.gps=Geo.at(location.getLatitude(),location.getLongitude());
        if(followGPS && map.center.meters(map.gps)>15){map.center=map.gps;viewport();}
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
        if(!map.center.europe() || map.zoom<13 || map.corner(1).lat()<map.corner(-1).lat()-.12){
            map.clear();source=map.center.europe()?"Zoom in for transit":"Outside Europe";count(0);return;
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
    void showVehicle(Transit.Ride r){
        new AlertDialog.Builder(this).setTitle(r.line+" · "+Transit.MODES[r.mode]).setMessage(r.detail+"\n"+source)
                .setPositiveButton("Follow",(d,i)->{followGPS=false;map.followId=r.id;map.route=r.path!=null?r.path:map.shapes.get(r.id);loadShape(r);map.invalidate();})
                .setNeutralButton("Only this line",(d,i)->{map.lineFilter=r.line;map.invalidate();})
                .setNegativeButton("Close",null).show();
    }
    private void lines(){
        SortedSet<String> names=new TreeSet<>();
        for(Transit.Ride r:map.current())names.add(r.line);
        List<String> options=new ArrayList<>(names);options.add(0,"All lines");
        choose("Visible lines",options,i->{map.lineFilter=i==0?null:options.get(i);map.followId=null;map.invalidate();});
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
        EditText text=new EditText(this);text.setSingleLine();text.setHint("Address, station or city");
        new AlertDialog.Builder(this).setTitle("Where to?").setView(text)
                .setPositiveButton("Find",(d,i)->{
                    String query=text.getText().toString().trim();
                    if(query.isEmpty())return;
                    load("Finding places…",()->new Geocoder(this).getFromLocationName(query,8),list->{
                        List<String> labels=new ArrayList<>();
                        if(list!=null)for(Address a:list)labels.add(a.getAddressLine(0));
                        choose("Places",labels,j->{Address place=list.get(j);destination(labels.get(j),Geo.at(place.getLatitude(),place.getLongitude()));});
                    });
                }).setNeutralButton("Explore cities",(d,i)->{
                    Geo[] cities={Geo.at(52.521,13.412),Geo.at(48.14,11.56),Geo.at(53.551,9.994),Geo.at(50.942,6.958),
                            Geo.at(48.206,16.349),Geo.at(48.858,2.348),Geo.at(50.084,14.427),Geo.at(51.507,-.125)};
                    choose("Explore Europe",Arrays.asList("Berlin","Munich","Hamburg","Cologne","Vienna","Paris","Prague","London"),j->map.go(cities[j]));
                }).setNegativeButton("Close",null).show();
    }
    private void destination(String name,Geo q){
        new AlertDialog.Builder(this).setTitle(name).setMessage("Show this place or plan a trip from the map center.")
                .setPositiveButton("Show map",(d,i)->map.go(q)).setNeutralButton("Transit routes",(d,i)->routes(q))
                .setNegativeButton("Close",null).show();
    }
    private void nearby(){
        Geo center=map.center;
        if(!center.europe()){toast("Move the map to Europe");return;}
        load("Finding nearby stops…",()->Boards.stops(center),stops->{
            List<String> names=new ArrayList<>();
            for(Boards.Stop s:stops)names.add(s.name+"  ·  "+s.distance+" m");
            choose("Near map center",names,i->{
                Boards.Stop s=stops.get(i);
                load("Loading departures…",()->Boards.departures(s),board->{
                    if(board.isEmpty())toast("No upcoming departures");
                    else new AlertDialog.Builder(this).setTitle(s.name).setItems(board.toArray(new String[0]),null)
                            .setPositiveButton("Show stop",(d,j)->map.go(s.place)).show();
                });
            });
        });
    }
    private void routes(Geo to){
        Geo from=map.center;
        if(!from.europe()||!to.europe()){toast("Choose places in Europe");return;}
        load("Finding transit routes…",()->Boards.routes(from,to),results->{
            List<String> descriptions=new ArrayList<>();
            for(Boards.Journey j:results)descriptions.add(j.description);
            choose("Transit from map center",descriptions,i->{
                Boards.Journey j=results.get(i);
                map.go(from.toward(to,.5));map.route=j.path;
                double ratio=Math.max(Math.abs(from.x-to.x)/map.getWidth(),Math.abs(from.y-to.y)/map.getHeight());
                map.zoom=Math.min(17,Math.max(5,Math.log(.72/(256*map.density*Math.max(1e-10,ratio)))/Math.log(2)));
                map.changed();
            });
        });
    }
}
