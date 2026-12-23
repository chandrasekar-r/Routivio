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
    Geo center=Geo.at(52.521,13.412), gps;
    double zoom=15;
    int mask=31;
    boolean animate=true;
    String lineFilter;
    String followId;
    Geo.Path route;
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
    private float x(Geo q) { return (float)((q.x-center.x)*scale()+getWidth()/2.0); }
    private float y(Geo q) { return (float)((q.y-center.y)*scale()+getHeight()/2.0); }
    Geo corner(int sign) {
        return new Geo(center.x+sign*getWidth()/2/scale(),center.y+sign*getHeight()/2/scale());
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
                if(!pinch.isInProgress()) {
                    center=new Geo(Math.max(0,Math.min(1,center.x+dx/scale())),
                            Math.max(0,Math.min(1,center.y+dy/scale())));
                    changed();
                }
                return true;
            }
            @Override public boolean onDoubleTap(MotionEvent e){zoomBy(1);return true;}
            @Override public boolean onSingleTapConfirmed(MotionEvent e) {
                Actor nearest=null;
                double best=30*density;
                for(Actor v:visible) {
                    double d=Math.hypot(x(v.position)-e.getX(),y(v.position)-e.getY());
                    if(d<best){nearest=v;best=d;}
                }
                if(nearest!=null) host.showVehicle(nearest.ride);
                performClick();
                return true;
            }
        });
        pinch=new ScaleGestureDetector(context,new ScaleGestureDetector.SimpleOnScaleGestureListener(){
            @Override public boolean onScale(ScaleGestureDetector d){
                zoomBy(Math.log(d.getScaleFactor())/Math.log(2));
                return true;
            }
        });
    }
    @Override public boolean performClick(){super.performClick();return true;}
    // onSingleTapConfirmed calls performClick after ruling out a double tap.
    @android.annotation.SuppressLint("ClickableViewAccessibility")
    @Override public boolean onTouchEvent(MotionEvent e) {
        pinch.onTouchEvent(e);gestures.onTouchEvent(e);return true;
    }
    @Override protected void onSizeChanged(int w,int h,int oldW,int oldH) {
        if(w>0 && h>0) post(host::viewport);
    }
    void zoomBy(double amount){zoom=Math.max(5,Math.min(19,zoom+amount));changed();}
    void go(Geo point) { center=point;zoom=15;lineFilter=null;route=null;changed(); }
    void changed() {
        followId=null;
        host.followGPS=false;
        invalidate();
        host.viewport();
    }
    void shutdown(){tiles.shutdownNow();}
    void clear(){actors.clear();segments.clear();visible.clear();invalidate();}

    // Each fix starts at the model's current rendered position. Interpolate
    // along the shape when both endpoints match, otherwise use a short chord.
    static final class Actor {
        Transit.Ride ride;
        Geo position,origin;
        Geo.Path path;
        double a,b,heading,speed,ratio,cadence=5;
        long began;
        boolean moving;
        Actor(Transit.Ride r,long now){ride=r;position=r.fix;began=now;}
        void accept(Transit.Ride r,long now,boolean animate,Geo.Path cached) {
            Geo oldFix=ride.fix;
            ride=r;
            if(oldFix.distance(r.fix)<1e-10)return;
            double seconds=(now-began)/1000.0;
            if(seconds>=2) cadence=Math.max(5,Math.min(15,Math.max(seconds,cadence*0.8+seconds*0.2)));
            began=now;
            origin=position;
            double gap=origin.meters(r.fix);
            if(!animate || gap>900 || gap<0.45){position=r.fix;moving=false;speed=0;return;}
            path=r.path!=null?r.path:cached;
            if(path!=null){
                a=path.nearest(origin);b=path.nearest(r.fix);
                if(path.point(a).meters(origin)>35 || path.point(b).meters(r.fix)>35 ||
                        Math.abs(b-a)*path.length>origin.distance(r.fix)*3) path=null;
            }
            if(path==null){path=new Geo.Path(origin,r.fix);a=0;b=1;}
            ratio=speed*(cadence+7.5)/gap;
            moving=true;
        }
        void sample(long now,long wall,boolean animate) {
            if(ride.fix==null){
                double t=(wall-ride.start)/(double)(ride.end-ride.start);
                if(!animate) t=Math.floor((wall-ride.start)/5000.0)*5000/(ride.end-ride.start);
                position=ride.path.point(t);
                face(ride.path.point(t-.01),ride.path.point(t+.01),true);
                return;
            }
            if(!moving)return;
            double dt=(now-began)/1000.0;
            if(!animate || dt>=cadence+7.5){moving=false;position=ride.fix;speed=0;return;}
            double t=Geo.progress(dt,cadence,ratio);
            double f=a+(b-a)*t;
            Geo q=path.point(f);
            double bias=Math.pow(Math.max(0,1-dt/2),2);
            Geo start=path.point(a);
            Geo finish=path.point(b);
            double exitBias=Math.pow(Math.max(0,1-(cadence+7.5-dt)/2),2);
            position=new Geo(q.x+(origin.x-start.x)*bias+(ride.fix.x-finish.x)*exitBias,
                    q.y+(origin.y-start.y)*bias+(ride.fix.y-finish.y)*exitBias);
            speed=origin.meters(ride.fix)*(Geo.progress(dt+.01,cadence,ratio)-t)*100;
            double step=Math.copySign(Math.min(.02,0.00000025/Math.max(1e-10,path.length)),b-a);
            face(path.point(f-step),path.point(f+step),false);
        }
        void face(Geo from,Geo to,boolean instant) {
            if(from.distance(to)<1e-12)return;
            double delta=Math.atan2(to.x-from.x,from.y-to.y)-heading;
            heading+=Math.atan2(Math.sin(delta),Math.cos(delta))*(instant?1:.18);
        }
    }
    void accept(Transit.Batch batch) {
        long now=SystemClock.elapsedRealtime();
        Set<String> keep=new HashSet<>();
        nextSegmentUpdate=0;
        segments.clear();
        for(Transit.Ride r:batch.rides) {
            if(r.fix==null){segments.add(r);continue;}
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
        nextSegmentUpdate=wall+250;
        Set<String> keep=new HashSet<>();
        for(Transit.Ride r:segments) if(wall>=r.start && wall<r.end && keep.add(r.id)) {
            Actor old=actors.get(r.id);
            if(old==null || old.ride!=r)actors.put(r.id,new Actor(r,wall));
        }
        actors.keySet().retainAll(keep);
        if(followId!=null && !keep.contains(followId)) followId=null;
    }
    private long nextSegmentUpdate;
    private long lastFollow;
    @Override protected void onDraw(Canvas c) {
        long now=SystemClock.elapsedRealtime(),wall=System.currentTimeMillis();
        updateSegments(wall);
        visible.clear();
        Actor tracking=actors.get(followId);
        if(tracking!=null && (mask & (1<<tracking.ride.mode))!=0) {
            tracking.sample(now,wall,animate);
            center=tracking.position;
            if(now-lastFollow>5000){lastFollow=now;post(host::followViewport);}
        }
        boolean moving=false;
        for(Actor v:actors.values()) {
            Transit.Ride r=v.ride;
            if((mask & (1<<r.mode))==0 || (lineFilter!=null && !lineFilter.equals(r.line)))continue;
            if(v!=tracking)v.sample(now,wall,animate);
            if(v.moving || r.fix==null) moving=true;
            float px=x(v.position),py=y(v.position);
            if(px>=0 && py>=0 && px<=getWidth() && py<=getHeight())visible.add(v);
        }
        drawTiles(c);
        if(route!=null) line(c,route,0xffc2fa32);
        if(gps!=null){
            p.setColor(Color.WHITE);c.drawCircle(x(gps),y(gps),9*density,p);
            p.setColor(0xff3495ff);c.drawCircle(x(gps),y(gps),6*density,p);
        }
        if(shown!=visible.size()){shown=visible.size();post(()->host.count(shown));}
        int labelCount=0;
        for(Actor v:visible) {
            float px=x(v.position),py=y(v.position);
            c.save();c.translate(px,py);c.scale(density,density);
            c.rotate((float)Math.toDegrees(v.heading));
            int color=COLORS[v.ride.mode];
            p.setColor(0x80000000);c.drawRoundRect(-6,-11,9,16,3,3,p);
            p.setColor(v.ride.mode==0?0xffffca18:color);c.drawRoundRect(-7,-14,7,14,2,2,p);
            p.setColor(0xff142035);c.drawRect(-6,-12,6,-8,p);
            for(int i=-6;i<=9;i+=5){c.drawRect(-6,i,-4,i+3,p);c.drawRect(4,i,6,i+3,p);}
            p.setColor(0xffeef3ff);c.drawRoundRect(-3,-6,3,11,1,1,p);
            c.restore();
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
    private final Path trace=new Path();
    private void line(Canvas c,Geo.Path path,int color){
        trace.rewind();
        for(int i=0;i<path.points.length;i++){
            Geo q=path.points[i];
            if(i==0)trace.moveTo(x(q),y(q));else trace.lineTo(x(q),y(q));
        }
        p.setColor(color);p.setStyle(Paint.Style.STROKE);p.setStrokeWidth(3*density);
        c.drawPath(trace,p);p.setStyle(Paint.Style.FILL);
    }
    private void drawTiles(Canvas c){
        int z=(int)zoom,n=1<<z;
        double size=scale()/n, left=center.x*n-getWidth()/2/size,top=center.y*n-getHeight()/2/size;
        for(int i=Math.max(0,(int)left);i<n && (i-left)*size<getWidth();i++)
            for(int j=Math.max(0,(int)top);j<n && (j-top)*size<getHeight();j++){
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
