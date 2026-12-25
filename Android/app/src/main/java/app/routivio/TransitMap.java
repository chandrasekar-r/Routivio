package app.routivio;

import android.content.Context;
import android.graphics.*;
import android.view.*;
import android.util.LruCache;
import android.os.SystemClock;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import java.io.InputStream;

final class TransitMap extends View {
    private static final int[] COLORS={0xffad6af7,0xffff5560,0xff3d94fa,0xff22bb79,0xff31dbe9};
    final LruCache<String,Geo.Path> shapes=new LruCache<>(64);
    final MainActivity host;
    final float density;
    Geo center=Geo.at(52.521,13.412), gps, selectedStop;
    double zoom=16.25,bearing;
    boolean tilted=true;
    private double twist;
    private final Scene scene=new Scene();
    private final Matrix transform=new Matrix();
    private Camera3D camera;
    private double lastBearing;
    private boolean lastTilt,lastFollowing;
    private Camera3D view(){
        double pixels=scale();
        boolean following=followId!=null;
        if(camera==null || camera.center!=center || lastBearing!=bearing || lastTilt!=tilted || lastFollowing!=following ||
                camera.scale!=pixels || camera.cx*2!=getWidth() || camera.cy*2!=getHeight()){
            camera=new Camera3D(center,pixels,getWidth(),getHeight(),tilted?Math.toRadians(following?59:48):0,bearing);
            lastBearing=bearing;lastTilt=tilted;lastFollowing=following;
        }
        return camera;
    }
    private final LruCache<String,Buildings> cityTiles=new LruCache<>(10);
    private final ExecutorService cityWorker=Executors.newSingleThreadExecutor();
    private String template;
    int mask=31;
    boolean animate=true;
    String lineFilter;
    String followId;
    Geo.Path route;
    private static final class StopMarker {
        final Boards.Stop stop;
        final Geo point;
        final boolean boardingPoint;

        StopMarker(Boards.Stop stop, Geo point, boolean boardingPoint) {
            this.stop = stop;
            this.point = point;
            this.boardingPoint = boardingPoint;
        }
    }

    private final List<StopMarker> gpsStops = new ArrayList<>();

    void showGpsStops(List<Boards.Stop> stops) {
        gpsStops.clear();
        for (Boards.Stop stop : stops) gpsStops.add(new StopMarker(stop, stop.place, false));
        invalidate();
    }

    void showBoardingPoints(Boards.Stop stop, List<Geo> points) {
        if (!gpsStops.removeIf(marker -> marker.stop.id.equals(stop.id))) return;
        for (Geo point : points) gpsStops.add(new StopMarker(stop, point, true));
        invalidate();
    }
    private String nextRideID;
    private final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
    private final Paint base=new Paint(Paint.FILTER_BITMAP_FLAG);
    private final RectF rect=new RectF();
    private final LruCache<String,Bitmap> images=new LruCache<>(64);
    private final Set<String> loading=new HashSet<>();
    private final Map<String,Long> failures=new HashMap<>();
    private final ThreadPoolExecutor tiles=(ThreadPoolExecutor)Executors.newFixedThreadPool(3);
    private final GestureDetector gestures;
    private final ScaleGestureDetector pinch;
    private final Map<String,Actor> actors=new LinkedHashMap<>();
    private final List<Actor> visible=new ArrayList<>();
    private final List<Transit.Ride> segments=new ArrayList<>();
    private final RectF[] labels=new RectF[160];
    private int shown;
    private double scale() { return 256*density*Math.pow(2,zoom); }
    private float x(Geo q){return camera.x(q);}
    private float y(Geo q){return camera.y(q);}
    Geo corner(int sign){return sign<0?view().min:view().max;}
    private void anchor(Geo before,float x,float y){
        Geo after=view().unproject(x,y);
        center=new Geo(Math.max(0,Math.min(1,center.x+before.x-after.x)),
                Math.max(0,Math.min(1,center.y+before.y-after.y)));
        changed();
    }
    public TransitMap(Context context) {
        super(context);
        host=(MainActivity)context;
        for(int i=0;i<labels.length;i++) labels[i]=new RectF();
        density=getResources().getDisplayMetrics().density;
        setBackgroundColor(0xff17263d);
        base.setColorFilter(new ColorMatrixColorFilter(new float[]{
                -.47f,0,0,0,143, 0,-.52f,0,0,169, 0,0,-.48f,0,182, 0,0,0,1,0}));
        gestures=new GestureDetector(context,new GestureDetector.SimpleOnGestureListener(){
            @Override public boolean onDown(MotionEvent e){return true;}
            @Override public boolean onScroll(MotionEvent a,MotionEvent b,float dx,float dy){
                if(!pinch.isInProgress() && b.getPointerCount()==1)
                    anchor(view().unproject(b.getX()+dx,b.getY()+dy),b.getX(),b.getY());
                return true;
            }
            @Override public boolean onDoubleTap(MotionEvent e){zoomBy(1);return true;}
            @Override public boolean onSingleTapConfirmed(MotionEvent e) {
                view();
                Actor nearest=null;
                double best=30*density;
                for(Actor v:visible) {
                    double d=Math.hypot(x(v.position)-e.getX(),y(v.position)-e.getY());
                    if(v.rail!=null)d=Math.min(d,v.rail.hitDistance(camera,e.getX(),e.getY()));
                    if(d<best){nearest=v;best=d;}
                }
                Boards.Stop stop = null;
                double tapDistance = Math.min(13*density, best);
                for (StopMarker candidate : gpsStops) {
                    if (!stopInView(candidate.point)) continue;
                    double distance = Math.hypot(x(candidate.point)-e.getX(), y(candidate.point)-e.getY());
                    if (distance < tapDistance) { stop = candidate.stop; tapDistance = distance; }
                }
                if (stop != null) host.openStop(stop);
                else if (nearest != null) host.showVehicle(nearest.ride);
                performClick();
                return true;
            }
        });
        pinch=new ScaleGestureDetector(context,new ScaleGestureDetector.SimpleOnScaleGestureListener(){
            @Override public boolean onScale(ScaleGestureDetector d){
                float x=d.getFocusX(),y=d.getFocusY();
                Geo before=view().unproject(x,y);
                zoom=Math.max(5,Math.min(19,zoom+Math.log(d.getScaleFactor())/Math.log(2)));
                if(followId==null)anchor(before,x,y);
                else {invalidate();host.viewport();}
                return true;
            }
        });
    }
    @Override public boolean performClick(){super.performClick();return true;}
    // onSingleTapConfirmed calls performClick after ruling out a double tap.
    @android.annotation.SuppressLint("ClickableViewAccessibility")
    @Override public boolean onTouchEvent(MotionEvent e) {
        if(e.getPointerCount()==2 && followId==null){
            double angle=Math.atan2(e.getY(1)-e.getY(),e.getX(1)-e.getX());
            if(e.getActionMasked()==MotionEvent.ACTION_MOVE){
                float x=(e.getX()+e.getX(1))/2,y=(e.getY()+e.getY(1))/2;
                Geo before=view().unproject(x,y);
                bearing-=angle-twist;
                anchor(before,x,y);
            }
            twist=angle;
        }
        pinch.onTouchEvent(e);gestures.onTouchEvent(e);return true;
    }
    @Override protected void onSizeChanged(int w,int h,int oldW,int oldH) {
        if(w>0 && h>0) post(host::viewport);
    }
    void zoomBy(double amount){
        zoom=Math.max(5,Math.min(19,zoom+amount));
        if(followId==null)changed();
        else {invalidate();host.viewport();}
    }
    void follow(Transit.Ride ride){
        Actor actor=actors.get(ride.id);
        if(actor==null)return;
        host.followGPS=false;
        followId=ride.id;
        route=ride.path!=null?ride.path:shapes.get(ride.id);
        if(tilted && actor.oriented)bearing=actor.heading;
        if(actor.rail!=null)zoom=Math.max(zoom,17.75);
        invalidate();
    }
    void setNextRide(String id) {
        if (java.util.Objects.equals(nextRideID, id)) return;
        nextRideID = id;
        invalidate();
    }

    boolean hasNextRide() { return actors.containsKey(nextRideID); }

    boolean centerOnNextRide() {
        Actor next = actors.get(nextRideID);
        if (next == null || next.position == null) return false;
        center = next.position;
        changed();
        return true;
    }

    void showStop(Geo point){go(point);selectedStop=point;}
    void go(Geo point) { host.clearNextRide(); selectedStop=null;center=point;zoom=16.25;bearing=0;lineFilter=null;route=null;changed(); }
    void changed() {
        followId=null;
        host.followGPS=false;
        invalidate();
        host.viewport();
    }
    void shutdown(){tiles.shutdownNow();cityWorker.shutdownNow();}
    void clear(){actors.clear();segments.clear();visible.clear();invalidate();}

    // Each fix starts at the model's current rendered position. Interpolate
    // along the shape when both endpoints match, otherwise use a short chord.
    void accept(Transit.Batch batch) {
        long now=SystemClock.uptimeMillis();
        Set<String> keep=new HashSet<>();
        nextSegmentUpdate=0;
        segments.clear();
        for(Transit.Ride r:batch.rides) {
            if(r.fix==null){segments.add(r);keep.add(r.id);continue;}
            keep.add(r.id);
            Actor v=actors.get(r.id);
            if(v==null)actors.put(r.id,new Actor(r,now));
            else v.accept(r,now,animate,shapes.get(r.id));
        }
        actors.keySet().retainAll(keep);
        if(!segments.isEmpty())updateSegments(System.currentTimeMillis());
        if(followId!=null && !keep.contains(followId)) followId=null;
        invalidate();
    }
    List<Transit.Ride> current(){
        List<Transit.Ride> result=new ArrayList<>();
        for(Actor v:visible)result.add(v.ride);
        return result;
    }
    private void updateSegments(long wall){
        if(segments.isEmpty())return;
        if(wall<nextSegmentUpdate)return;
        nextSegmentUpdate=Long.MAX_VALUE;
        long now=SystemClock.uptimeMillis();
        Set<String> keep=new HashSet<>();
        for(Transit.Ride r:segments){
            if(wall<r.start){nextSegmentUpdate=Math.min(nextSegmentUpdate,r.start);continue;}
            if(wall>=r.end || !keep.add(r.id))continue;
            nextSegmentUpdate=Math.min(nextSegmentUpdate,r.end);
            Actor old=actors.get(r.id);
            if(old==null)actors.put(r.id,new Actor(r,now));
            else old.segment(r,now,wall);
            if(r.id.equals(followId))route=r.path;
        }
        // A scheduled dwell can separate two segments of the same journey.
        // Keep its last model at the stop until the departure.
        for(Transit.Ride r:segments){
            if(wall<r.start && actors.containsKey(r.id))keep.add(r.id);
        }
        actors.keySet().retainAll(keep);
        if(followId!=null && !keep.contains(followId)) followId=null;
    }
    private long nextSegmentUpdate;
    private long lastFollow,lastDraw;
    @Override protected void onDraw(Canvas c) {
        // Use the display timestamp so variable work before draw does not change speed.
        long now=getDrawingTime(),wall=System.currentTimeMillis()-(SystemClock.uptimeMillis()-now);
        updateSegments(wall);
        visible.clear();
        double dt=Math.min(.05,Math.max(0,now-lastDraw)*.001);
        lastDraw=now;
        boolean moving=false;
        Actor tracking=actors.get(followId);
        if(tracking!=null && (mask & (1<<tracking.ride.mode))!=0) {
            tracking.sample(now,wall,animate);
            double diff=tracking.heading-bearing;
            double turn=tilted && tracking.oriented?Math.atan2(Math.sin(diff),Math.cos(diff)):0;
            // Put the camera on the interpolated ground contact point.
            // Only bearing needs additional damping.
            center=tracking.position;
            if(animate && Math.abs(turn)>.003){
                bearing+=turn*-Math.expm1(-4*dt);
                moving=true;
            }
            if(now-lastFollow>5000){lastFollow=now;post(host::followViewport);}
        }
        view();
        for(Actor v:actors.values()) {
            Transit.Ride r=v.ride;
            boolean next = r.id.equals(nextRideID);
            if (!next && ((mask & (1<<r.mode))==0 || (lineFilter!=null && !lineFilter.equals(r.line)))) continue;
            if(v!=tracking)v.sample(now,wall,animate);
            if(v.moving || v.recovering || (r.fix==null && wall<r.end)) moving=true;
            float px=x(v.position),py=y(v.position);
            if(px>=0 && py>=0 && px<=getWidth() && py<=getHeight()){
                if(v.rail!=null)v.layoutRail(camera,density,shapes.get(r.id));
                visible.add(v);
            }
        }
        drawTiles(c);
        if(!scene.cached(camera)){scene.clear();if(tilted && zoom>=15.75)loadCity();}
        scene.city(c,camera,tracking!=null);
        if(route!=null) line(c,route,0xffc2fa32);
        for (StopMarker marker : gpsStops) {
            if (!stopInView(marker.point)) continue;
            float sx = x(marker.point), sy = y(marker.point);
            p.setColor(0xff08152b);
            c.drawCircle(sx, sy, (marker.boardingPoint ? 7 : 9)*density, p);
            p.setColor(0xffc2fa32);
            c.drawCircle(sx, sy, (marker.boardingPoint ? 5 : 6)*density, p);
            p.setColor(0xff08152b);
            c.drawCircle(sx, sy, 2.5f*density, p);
        }
        if(selectedStop!=null){
            float sx=x(selectedStop),sy=y(selectedStop);
            p.setColor(0xff08152b);c.drawCircle(sx,sy,11*density,p);
            p.setColor(0xffc2fa32);c.drawCircle(sx,sy,8*density,p);
            p.setColor(0xff08152b);c.drawCircle(sx,sy,4*density,p);
        }
        if(gps!=null){
            p.setColor(Color.WHITE);c.drawCircle(x(gps),y(gps),9*density,p);
            p.setColor(0xff3495ff);c.drawCircle(x(gps),y(gps),6*density,p);
        }
        if(shown!=visible.size()){shown=visible.size();post(()->host.count(shown));}
        visible.sort(depthOrder);
        if(tracking!=null && visible.remove(tracking))visible.add(tracking);
        for(Actor v:visible){
            int color=COLORS[v.ride.mode];
            if (v.ride.id.equals(nextRideID)) {
                p.setStyle(Paint.Style.STROKE);
                p.setStrokeWidth(3*density);
                p.setColor(0xffc2fa32);
                c.drawOval(x(v.position)-16*density, y(v.position)-10*density,
                        x(v.position)+16*density, y(v.position)+10*density, p);
                p.setStyle(Paint.Style.FILL);
            }
            if(v.rail!=null)scene.train(c,v.rail,color);
            else scene.vehicle(c,v.position,v.heading,v.ride.mode,color,density,v==tracking);
        }
        int labelCount=0;
        for(Actor v:visible) {
            float px=x(v.position),py=y(v.position);
            int color=COLORS[v.ride.mode];
            py-=density*(v==tracking?33:16);
            p.setTextSize(11*density);p.setTextAlign(Paint.Align.CENTER);p.setFakeBoldText(true);
            float w=p.measureText(v.ride.line)/2+7*density;
            rect.set(px-w,py-39*density,px+w,py-19*density);
            boolean busy=false;
            for(int i=0;i<labelCount;i++)if(RectF.intersects(labels[i],rect)){busy=true;break;}
            if(busy || labelCount==labels.length)continue;
            labels[labelCount++].set(rect);
            p.setColor(color);c.drawRoundRect(rect,7*density,7*density,p);
            rect.inset(1.5f*density,1.5f*density);
            p.setColor(0xff071123);c.drawRoundRect(rect,6*density,6*density,p);
            p.setColor(Color.WHITE);c.drawText(v.ride.line,px,py-25*density,p);
        }
        if(moving && animate)postInvalidateOnAnimation();
        else if(!segments.isEmpty())postInvalidateDelayed(1000);
    }
    private boolean stopInView(Geo point) {
        float px = x(point), py = y(point);
        return px >= 0 && py >= 0 && px <= getWidth() && py <= getHeight();
    }

    private final Comparator<Actor> depthOrder=Comparator.comparingDouble(v->camera.depth(v.position));
    private final Path trace=new Path();
    private void line(Canvas c,Geo.Path path,int color){
        c.save();c.concat(transform);
        trace.rewind();
        for(int i=0;i<path.points.length;i++){
            Geo q=path.points[i];
            float dx=(float)((q.x-center.x)*camera.scale),dy=(float)((q.y-center.y)*camera.scale);
            if(i==0)trace.moveTo(dx,dy);else trace.lineTo(dx,dy);
        }
        p.setColor(color);p.setStyle(Paint.Style.STROKE);p.setStrokeWidth(3*density);
        c.drawPath(trace,p);c.restore();p.setStyle(Paint.Style.FILL);
    }
    private void drawTiles(Canvas c){
        int z=(int)zoom;
        // Bound tile count on tablets and rotated, pitched viewports.
        while(z>1 && (2+(camera.max.x-camera.min.x)*(1<<z))*
                (2+(camera.max.y-camera.min.y)*(1<<z))>64)z--;
        int n=1<<z;
        transform.setValues(camera.ground);
        c.save();c.concat(transform);
        double size=camera.scale/n,left=center.x*n,top=center.y*n;
        for(int i=Math.max(0,(int)(camera.min.x*n));i<n && i<=camera.max.x*n;i++)
            for(int j=Math.max(0,(int)(camera.min.y*n));j<n && j<=camera.max.y*n;j++){
                String key=z+"/"+i+"/"+j;
                Bitmap tile=images.get(key);
                if(tile==null) {
                    if(!tiles.isShutdown() && loading.size()<12 && !loading.contains(key)
                            && failures.getOrDefault(key,0L)<SystemClock.elapsedRealtime()) loadTile(key);
                    continue;
                }
                float px=(float)((i-left)*size),py=(float)((j-top)*size);
                rect.set(px,py,px+(float)size+.5f,py+(float)size+.5f);
                c.drawBitmap(tile,null,rect,base);
            }
        c.restore();
    }
    private void loadCity(){
        int n=16384;
        for(int i=Math.max(0,(int)(camera.min.x*n));i<n && i<=camera.max.x*n;i++)
            for(int j=Math.max(0,(int)(camera.min.y*n));j<n && j<=camera.max.y*n;j++){
                String key="city/"+i+"/"+j;
                Buildings b=cityTiles.get(key);
                if(b!=null)scene.add(b);
                else if(!cityWorker.isShutdown() && !loading.contains(key)
                        && failures.getOrDefault(key,0L)<SystemClock.elapsedRealtime())requestCity(key,i,j);
            }
    }
    private void requestCity(String key,int x,int y){
        loading.add(key);
        cityWorker.execute(()->{
            Buildings result=null;
            try{
                if(template==null){
                    org.json.JSONObject info=(org.json.JSONObject)Transit.fetch("https://tiles.openfreemap.org/planet");
                    template=info.getJSONArray("tiles").getString(0);
                }
                if(!template.startsWith("https://tiles.openfreemap.org/"))throw new java.io.IOException();
                String url=template.replace("{z}","14").replace("{x}",String.valueOf(x)).replace("{y}",String.valueOf(y));
                HttpURLConnection conn=(HttpURLConnection)new URL(url).openConnection();
                conn.setRequestProperty("User-Agent",Transit.UA);
                conn.setConnectTimeout(6000);conn.setReadTimeout(10000);
                try(InputStream in=conn.getInputStream();java.io.ByteArrayOutputStream out=new java.io.ByteArrayOutputStream()){
                    byte[] buf=new byte[16384];
                    int len;
                    while((len=in.read(buf))!=-1){
                        if(out.size()+len>4000000)throw new java.io.IOException();
                        out.write(buf,0,len);
                    }
                    result=new Buildings(out.toByteArray(),x,y);
                }finally{conn.disconnect();}
            }catch(Exception ignored){template=null;}
            Buildings tile=result;
            post(()->{
                loading.remove(key);
                if(tile!=null){cityTiles.put(key,tile);failures.remove(key);}
                else {failures.put(key,SystemClock.elapsedRealtime()+60000);postDelayed(()->{scene.dirty();invalidate();},61000);}
                scene.dirty();invalidate();
            });
        });
    }
    private void loadTile(String key){
        loading.add(key);
        tiles.execute(()->{
            Bitmap bitmap=null;
            try {
                HttpURLConnection c=(HttpURLConnection)new URL("https://tile.openstreetmap.org/"+key+".png").openConnection();
                c.setRequestProperty("User-Agent",Transit.UA);
                c.setReadTimeout(10000);c.setConnectTimeout(6000);
                try(InputStream input=c.getInputStream()){bitmap=BitmapFactory.decodeStream(input);}
                finally{c.disconnect();}
            } catch(Exception ignored){}
            Bitmap result=bitmap;
            post(()->{
                loading.remove(key);
                if(result!=null) {images.put(key,result);failures.remove(key);}
                else {failures.put(key,SystemClock.elapsedRealtime()+30000);postInvalidateDelayed(31000);}
                invalidate();
            });
        });
    }
}
